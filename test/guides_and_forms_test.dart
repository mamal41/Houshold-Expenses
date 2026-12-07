// A box with a required field left empty says so under the field and stays
// open (instead of closing without saving); recurring transactions in
// ongoing and finished tabs; the (i) guides of the pages with charts.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> pumpFor(WidgetTester tester, [int steps = 8]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

Future<void> open(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(420, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    builder: (context, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
    home: screen,
  ));
  await pumpFor(tester);
}

DateTime day(int inDays) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day + inDays);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Store.forgetLoadedTransactions();
    currentLanguage.value = AppLanguage.fa;
    currentCalendarSystem.value = CalendarSystem.jalali;
    Entitlements.debugTrial = false;
  });

  tearDownAll(() => Entitlements.debugTrial = null);

  testWidgets('a savings goal without an amount says so and stays open; with one it is saved', (tester) async {
    await open(tester, const SavingsGoalsScreen());
    await tester.tap(find.text(tr('new_goal')));
    await pumpFor(tester);
    await tester.enterText(find.byType(TextField).at(0), 'سفر');
    await tester.tap(find.text(tr('save')));
    await pumpFor(tester);
    expect(find.text(loc('مبلغ هدف را وارد کنید.')), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(await Store.loadSavingsGoals(), isEmpty);
    // Zero isn't an amount either.
    await tester.enterText(find.byType(TextField).at(1), '0');
    await tester.tap(find.text(tr('save')));
    await pumpFor(tester);
    expect(find.text(loc('مبلغ باید بیشتر از صفر باشد.')), findsOneWidget);
    // Typed in: the message goes, and saving works.
    await tester.enterText(find.byType(TextField).at(1), '۵۰۰۰۰۰');
    await pumpFor(tester, 2);
    expect(find.text(loc('مبلغ باید بیشتر از صفر باشد.')), findsNothing);
    await tester.tap(find.text(tr('save')));
    await pumpFor(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect((await Store.loadSavingsGoals()).single.name, 'سفر');
    expect(find.text('سفر'), findsOneWidget);
  });

  testWidgets('a goal without a name says so too', (tester) async {
    await open(tester, const SavingsGoalsScreen());
    await tester.tap(find.text(tr('new_goal')));
    await pumpFor(tester);
    await tester.enterText(find.byType(TextField).at(1), '۱۰۰۰');
    await tester.tap(find.text(tr('save')));
    await pumpFor(tester);
    expect(find.text(loc('نام هدف را بنویسید.')), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('a name box: empty says so and stays open', (tester) async {
    await open(tester, const ShoppingListsScreen());
    await tester.tap(find.text(loc('لیست جدید')));
    await pumpFor(tester);
    await tester.tap(find.text(tr('save')));
    await pumpFor(tester);
    expect(find.text(loc('نام لیست را بنویسید.')), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'خرید هفتگی');
    await tester.tap(find.text(tr('save')));
    await pumpFor(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect((await Store.loadShoppingLists()).single.name, 'خرید هفتگی');
  });

  testWidgets('a category limit without an amount says so', (tester) async {
    await open(tester, const BudgetGoalsScreen());
    await tester.tap(find.text(loc('هدف')).first);
    await pumpFor(tester);
    await tester.tap(find.text(tr('save')));
    await pumpFor(tester);
    expect(find.text(loc('مبلغ سقف را وارد کنید.')), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('recurring transactions: ongoing and finished, each in its tab', (tester) async {
    Transaction monthly(String id, String merchant, DateTime from, int installments) => Transaction(
          id: id,
          type: TxType.expense,
          amount: 100,
          categoryId: 'e_loans_car',
          accountId: 'default',
          date: from,
          merchant: merchant,
          recurrence: RecurrenceFrequency.monthly,
          recurrenceDay: from.day,
          installments: installments,
        );
    // Four monthly payments starting a year ago: all done.
    final done = monthly('1700000000000401', 'قسط تمام‌شده', day(-365), 4);
    final running = monthly('1700000000000402', 'قسط جاری', day(-10), 12);
    await Store.saveTransactions([done, running]);
    await open(tester, const RecurringTransactionsScreen());
    expect(find.text(locf('جاری ({0})', [persianDigits('1')])), findsOneWidget);
    expect(find.text(locf('پایان‌یافته ({0})', [persianDigits('1')])), findsOneWidget);
    expect(find.textContaining(loc('سررسید بعدی')), findsOneWidget);
    expect(find.textContaining(loc('آخرین پرداخت')), findsNothing);
    await tester.tap(find.text(locf('پایان‌یافته ({0})', [persianDigits('1')])));
    await pumpFor(tester);
    final last = computeRecurrenceOccurrences(done).last;
    expect(find.textContaining(locf('آخرین پرداخت: {0}', [formatDate(last)])), findsOneWidget);
    expect(find.textContaining(loc('سررسید بعدی')), findsNothing);
  });

  testWidgets('every page with charts has its guide', (tester) async {
    for (final (screen, title, part) in [
      (const BudgetGoalsScreen() as Widget, loc('سقف هر دسته'), loc('خط عمودی روی نوارها')),
      (const ZeroBasedBudgetScreen(), loc('تقسیم درآمد (صفر-پایه)'), loc('نوار تقسیم')),
      (const SavingsGoalsScreen(), tr('savings_goals'), loc('دایره‌ی هر هدف')),
      (const SavingsSuggestionScreen(), loc('پیشنهاد پس‌انداز'), loc('نرخ پس‌انداز')),
      (const ReportsScreen(), tr('full_reporting'), loc('هزینه‌ها به تفکیک')),
      (const UpcomingPaymentsScreen(), loc('پرداخت‌های پیش‌رو'), loc('بازه‌ی زمانی')),
      (const MonthCalendarScreen(), loc('تقویم ماه'), loc('خانه‌های تقویم')),
      (const ForecastScreen(), tr('expense_forecast'), loc('داده‌ی لازم')),
      (const NetWorthScreen(), loc('روند ارزش خالص دارایی'), loc('ارزش خالص دارایی چیست؟')),
    ]) {
      await open(tester, KeyedSubtree(key: UniqueKey(), child: screen));
      await tester.tap(find.byTooltip(loc('راهنمای این صفحه')));
      await pumpFor(tester);
      expect(find.text(locf('راهنمای «{0}»', [title])), findsOneWidget, reason: title);
      final inGuide = find.descendant(of: find.byType(BottomSheet), matching: find.text(part));
      await tester.scrollUntilVisible(inGuide, 200, scrollable: find.byType(Scrollable).last);
      expect(inGuide, findsOneWidget, reason: title);
      await tester.scrollUntilVisible(find.text(loc('متوجه شدم')), 300, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text(loc('متوجه شدم')));
      await pumpFor(tester);
      expect(find.text(locf('راهنمای «{0}»', [title])), findsNothing, reason: title);
    }
  });
}
