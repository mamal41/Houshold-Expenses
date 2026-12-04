// The app menu in groups (folded on the phone, open on a computer), the
// pages that are two in one with tabs, the transactions a deleted category
// left behind (in Categories now), Home without a list of transactions, and
// the periods of All transactions.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> pumpFor(WidgetTester tester, [int steps = 8]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

Future<void> open(WidgetTester tester, Widget screen, {double width = 420}) async {
  tester.view.physicalSize = Size(width, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    builder: (context, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
    home: screen,
  ));
  await pumpFor(tester);
}

Transaction spend(String id, DateTime date, String merchant, {String category = 'e_food'}) =>
    Transaction(id: id, type: TxType.expense, amount: 100, categoryId: category, accountId: 'default', date: date, merchant: merchant);

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Store.forgetLoadedTransactions();
    currentLanguage.value = AppLanguage.fa;
    currentCalendarSystem.value = CalendarSystem.jalali;
    // The full version's menu (also when the tests run in the trial build).
    Entitlements.debugTrial = false;
  });

  tearDownAll(() => Entitlements.debugTrial = null);

  test('the menu: Home on top, four groups, Settings at the bottom; the merged pages are gone', () {
    final entries = appMenuEntries();
    final blocks = menuBlocks(entries);
    expect(blocks.map((b) => b.group), [null, ...MenuGroup.values, null]);
    expect(blocks.first.entries.map((m) => m.index), [0, if (!kBazaar) 25]);
    expect(blocks.last.entries.map((m) => m.index), [3]);
    List<int> group(MenuGroup g) => blocks.firstWhere((b) => b.group == g).entries.map((m) => m.index).toList();
    expect(group(MenuGroup.transactions), [12, 23, 21, 13, 19]);
    expect(group(MenuGroup.planning), [8, 14, 15, 20]);
    expect(group(MenuGroup.analysis), [7, 9, 17]);
    expect(group(MenuGroup.data), [2, 1, 6]);
    // Duplicates (in Drafts), the month calendar, zero-based budget, the
    // savings suggestion (tabs now) and the deleted category's transactions
    // (in Categories).
    for (final gone in [22, 10, 18, 16, 5]) {
      expect(entries.any((m) => m.index == gone), isFalse, reason: 'entry $gone');
    }
    expect(entries.firstWhere((m) => m.index == 8).builder(), isA<UpcomingHubScreen>());
    expect(entries.firstWhere((m) => m.index == 14).builder(), isA<BudgetHubScreen>());
    expect(entries.firstWhere((m) => m.index == 15).builder(), isA<SavingsHubScreen>());
  });

  testWidgets('the phone menu: groups folded, a tap opens one; the current page\'s group is open', (tester) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey<ScaffoldState>();
    await tester.pumpWidget(MaterialApp(home: Scaffold(key: key, drawer: const AppDrawer(currentIndex: 0), body: const SizedBox())));
    key.currentState!.openDrawer();
    await tester.pumpAndSettle();
    expect(find.text(tr('settings')), findsOneWidget);
    expect(find.byType(MenuGroupHeader), findsNWidgets(4));
    expect(find.text(tr('all_transactions')), findsNothing);
    expect(find.text(tr('full_reporting')), findsNothing);
    // Folded, a group says how many pages it has.
    expect(find.textContaining('${MenuGroup.analysis.label}  (${persianDigits('3')})'), findsOneWidget);
    await tester.tap(find.textContaining(MenuGroup.analysis.label));
    await tester.pumpAndSettle();
    expect(find.text(tr('full_reporting')), findsOneWidget);
    expect(find.text(tr('expense_forecast')), findsOneWidget);
    expect(find.text(tr('all_transactions')), findsNothing);
    // Folded again.
    await tester.tap(find.textContaining(MenuGroup.analysis.label));
    await tester.pumpAndSettle();
    expect(find.text(tr('full_reporting')), findsNothing);

    // Opened from Categories: its group is open, the page marked.
    final other = GlobalKey<ScaffoldState>();
    await tester.pumpWidget(MaterialApp(home: Scaffold(key: other, drawer: const AppDrawer(currentIndex: 1), body: const SizedBox())));
    other.currentState!.openDrawer();
    await tester.pumpAndSettle();
    expect(find.text(tr('accounts')), findsOneWidget);
    expect(tester.widget<ListTile>(find.widgetWithText(ListTile, loc('دسته‌بندی‌ها'))).selected, isTrue);
    expect(find.text(tr('all_transactions')), findsNothing);
  });

  testWidgets('a computer: the groups open, each folds; Ctrl+4 opens the month calendar tab', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    currentLanguage.value = AppLanguage.en;
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: rootNavigatorKey,
      builder: (context, child) => CallbackShortcuts(
        bindings: desktopShortcuts(),
        child: Focus(autofocus: true, child: DesktopFrame(child: child!)),
      ),
      home: Builder(builder: (context) => Scaffold(appBar: AppBar(), drawer: AppDrawer.of(context, 0))),
    ));
    await tester.pumpAndSettle();
    expect(find.text(tr('all_transactions')), findsOneWidget);
    expect(find.text(tr('full_reporting')), findsOneWidget);
    await tester.tap(find.textContaining(MenuGroup.analysis.label));
    await tester.pumpAndSettle();
    expect(find.text(tr('full_reporting')), findsNothing);
    expect(find.text(tr('all_transactions')), findsOneWidget);
    await tester.tap(find.textContaining(MenuGroup.analysis.label));
    await tester.pumpAndSettle();
    expect(find.text(tr('full_reporting')), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(UpcomingHubScreen), findsOneWidget);
    expect(find.byType(MonthCalendarScreen), findsOneWidget);
    expect(find.byType(UpcomingPaymentsScreen), findsNothing);
    expect(desktopMenuIndex.value, 8);
    // The list is the other tab.
    await tester.tap(find.text(loc('فهرست')));
    await tester.pumpAndSettle();
    expect(find.byType(UpcomingPaymentsScreen), findsOneWidget);
    expect(find.byType(MonthCalendarScreen), findsNothing);
    rootNavigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('two pages in one: the shared title, tabs, and each tab shows what the other just changed', (tester) async {
    await Store.saveBudgetGoals([const BudgetGoal(categoryId: 'e_food', monthlyAmount: 5000)]);
    await open(tester, const BudgetHubScreen());
    expect(find.text(loc('بودجه‌ی ماهانه')), findsOneWidget);
    expect(find.byType(BudgetGoalsScreen), findsOneWidget);
    expect(find.byType(ZeroBasedBudgetScreen), findsNothing);
    // Changed meanwhile (as a cap in the first tab would).
    await tester.runAsync(() => Store.saveBudgetGoals([const BudgetGoal(categoryId: 'e_food', monthlyAmount: 7000)]));
    await tester.tap(find.text(loc('تقسیم درآمد (صفر-پایه)')));
    await pumpFor(tester);
    expect(find.byType(ZeroBasedBudgetScreen), findsOneWidget);
    expect(find.byType(BudgetGoalsScreen), findsNothing);
    expect(find.text(loc('بودجه‌ی ماهانه')), findsOneWidget);
    expect(find.textContaining(persianDigits('7')), findsWidgets);

    await open(tester, const SavingsHubScreen(initialTab: 1));
    expect(find.text(loc('پس‌انداز')), findsOneWidget);
    expect(find.byType(SavingsSuggestionScreen), findsOneWidget);
    await tester.tap(find.text(loc('اهداف')));
    await pumpFor(tester);
    expect(find.byType(SavingsGoalsScreen), findsOneWidget);
  });

  testWidgets('Categories lists what a deleted category left behind, when there is any', (tester) async {
    await open(tester, const CategoryManagementScreen());
    expect(find.text(tr('affected_by_category_delete')), findsNothing);

    await Store.saveTransactions([
      spend('1700000000000101', DateTime.now(), 'A', category: '_uncategorized_'),
      spend('1700000000000102', DateTime.now(), 'B').copyWith(note: 'دسته‌بندی قبلی: کتاب'),
      spend('1700000000000103', DateTime.now(), 'C'),
    ]);
    await open(tester, CategoryManagementScreen(key: UniqueKey()));
    expect(find.text(tr('affected_by_category_delete')), findsOneWidget);
    expect(find.text(locf('{0} تراکنش', [persianDigits('2')])), findsOneWidget);
    await tester.tap(find.text(tr('affected_by_category_delete')));
    await pumpFor(tester);
    expect(find.byType(AffectedTransactionsScreen), findsOneWidget);
  });

  test('what a deleted category left behind, whatever the language the note was written in', () {
    final t = spend('1', DateTime.now(), 'x');
    expect(leftByDeletedCategory(t), isFalse);
    expect(leftByDeletedCategory(t.copyWith(categoryId: '_uncategorized_')), isTrue);
    for (final note in ['دسته‌بندی قبلی: کتاب', 'Previous category: Books', 'Vorherige Kategorie: Bücher', 'خرید (دسته‌بندی قبلی: کتاب)']) {
      expect(leftByDeletedCategory(t.copyWith(note: note)), isTrue, reason: note);
    }
  });

  testWidgets('Home has no list of transactions', (tester) async {
    await Store.saveTransactions([spend('1700000000000201', DateTime.now(), 'Bakery')]);
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    // The overview is there, the list isn't.
    expect(find.text(loc('موجودی کل')), findsOneWidget);
    expect(find.text(tr('transactions')), findsNothing);
    expect(find.text('Bakery'), findsNothing);
    expect(find.byType(ExpansionTile), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('All transactions: a period in one tap, or any month', (tester) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final lastMonth = calendarMonthOf(today, -1).start;
    final twoBack = calendarMonthOf(today, -2);
    await Store.saveTransactions([
      spend('1700000000000301', today, 'This month'),
      spend('1700000000000302', lastMonth, 'Last month'),
      spend('1700000000000303', twoBack.start, 'Two months back'),
      spend('1700000000000304', DateTime(today.year - 3, 1, 10), 'Long ago'),
    ]);
    await open(tester, const AllTransactionsScreen());
    final all = ['This month', 'Last month', 'Two months back', 'Long ago'];
    void shows(List<String> these) {
      for (final m in all) {
        expect(find.text(m), these.contains(m) ? findsOneWidget : findsNothing, reason: m);
      }
    }

    shows(all);
    await tester.tap(find.text(loc('این ماه')));
    await pumpFor(tester, 2);
    shows(['This month']);
    await tester.tap(find.text(loc('ماه قبل')));
    await pumpFor(tester, 2);
    shows(['Last month']);
    await tester.tap(find.text(loc('۳ ماه اخیر')));
    await pumpFor(tester, 2);
    shows(['This month', 'Last month', 'Two months back']);
    await tester.tap(find.text(loc('همه')));
    await pumpFor(tester, 2);
    shows(all);

    // Any month: from the year's months.
    await tester.tap(find.text(loc('ماه دلخواه')));
    await pumpFor(tester, 2);
    if (calendarMonthIndex(twoBack.start) ~/ 12 < calendarMonthIndex(today) ~/ 12) {
      await tester.tap(find.byTooltip(loc('سال قبل')));
      await pumpFor(tester, 2);
    }
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(twoBack.name)));
    await pumpFor(tester, 2);
    shows(['Two months back']);
    expect(find.text('${twoBack.name} ${twoBack.yearText}'), findsOneWidget);
  });
}
