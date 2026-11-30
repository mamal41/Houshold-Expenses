// The report's period - any month, quarter, year or range of days, without a
// button per period - and its chart of six months' income and expenses,
// whose buttons work like the Upcoming payments chart's.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

DateTime day(int inDays) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day + inDays);
}

/// "Azar 1405": the month [offset] months from this one.
String monthLabel(int offset) {
  final m = calendarMonthOf(DateTime.now(), offset);
  return '${m.name} ${m.yearText}';
}

Transaction t(String id, TxType type, double amount, DateTime date) =>
    Transaction(id: id, type: type, amount: amount, categoryId: type == TxType.income ? 'i_salary' : 'e_food', accountId: 'default', date: date);

Future<void> pumpFor(WidgetTester tester, [int steps = 8]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

Future<void> open(WidgetTester tester, Widget screen, {double width = 420}) async {
  tester.view.physicalSize = Size(width, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    // The app's own direction: right to left in Persian.
    builder: (context, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
    home: screen,
  ));
  await pumpFor(tester);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Store.forgetLoadedTransactions();
    currentLanguage.value = AppLanguage.fa;
    currentCalendarSystem.value = CalendarSystem.jalali;
    // Income and expenses in each of the last ten months.
    await Store.saveTransactions([
      for (var k = 0; k < 10; k++) ...[
        t('in$k', TxType.income, 1000.0 + k, calendarMonthOf(DateTime.now(), -k).start),
        t('out$k', TxType.expense, 500.0 + k, calendarMonthOf(DateTime.now(), -k).start),
      ],
      // And a weekly payment from today on (for the Upcoming payments chart).
      Transaction(
        id: 'gym',
        type: TxType.expense,
        amount: 10,
        categoryId: 'e_leisure',
        accountId: 'default',
        date: day(0),
        recurrence: RecurrenceFrequency.weekly,
        recurrenceWeekday: day(0).weekday,
      ),
    ]);
  });

  testWidgets('a month: the one before and after with the buttons, any other from the list', (tester) async {
    await open(tester, const ReportsScreen());
    expect(find.text(monthLabel(0)), findsOneWidget);
    // Nothing later than this month.
    expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_left).first).onPressed, isNull);
    await tester.tap(find.byTooltip(loc('ماه قبل')));
    await pumpFor(tester);
    expect(find.text(monthLabel(-1)), findsOneWidget);
    await tester.tap(find.byTooltip(loc('ماه قبل')));
    await pumpFor(tester);
    expect(find.text(monthLabel(-2)), findsOneWidget);
    // Back to this month in one tap.
    await tester.tap(find.text(loc('برو به این ماه')));
    await pumpFor(tester);
    expect(find.text(monthLabel(0)), findsOneWidget);
    // Any month from the list: five months ago.
    await tester.tap(find.text(monthLabel(0)));
    await pumpFor(tester);
    expect(find.text(loc('انتخاب ماه')), findsOneWidget);
    final target = calendarMonthOf(DateTime.now(), -5);
    if (target.yearText != calendarMonthOf(DateTime.now()).yearText) {
      await tester.tap(find.byTooltip(loc('سال قبل')).last);
      await pumpFor(tester);
    }
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(target.name)));
    await pumpFor(tester);
    expect(find.text(monthLabel(-5)), findsOneWidget);
    // Its own figures: that month's income.
    expect(find.text(formatMoney(1005, 'IRT')), findsWidgets);
  });

  testWidgets('a quarter is a season of the Jalali year, a year is the whole year', (tester) async {
    await open(tester, const ReportsScreen());
    await tester.tap(find.text(loc('فصل')));
    await pumpFor(tester);
    final monthNo = gregorianToJalali(DateTime.now().year, DateTime.now().month, DateTime.now().day)[1];
    final season = [loc('بهار'), loc('تابستان'), loc('پاییز'), loc('زمستان')][(monthNo - 1) ~/ 3];
    expect(find.textContaining(season), findsWidgets);
    await tester.tap(find.byTooltip(loc('فصل قبل')));
    await pumpFor(tester);
    final previous = [loc('بهار'), loc('تابستان'), loc('پاییز'), loc('زمستان')][((monthNo - 1) ~/ 3 + 3) % 4];
    expect(find.textContaining(previous), findsWidgets);
    await tester.tap(find.text(loc('سال')));
    await pumpFor(tester);
    expect(find.text(calendarMonthOf(DateTime.now()).yearText), findsWidgets);
  });

  testWidgets('a range of days of its own is picked with the date pickers', (tester) async {
    await open(tester, const ReportsScreen(), width: 800);
    await tester.tap(find.text(loc('دلخواه')));
    await pumpFor(tester);
    // The (Jalali) date picker came up for the first day.
    expect(find.byType(JalaliDatePickerDialog), findsOneWidget);
  });

  testWidgets('the months chart: its buttons and months run like the Upcoming payments chart', (tester) async {
    // Upcoming payments: on which side each button is, and which way the
    // months run.
    await open(tester, const UpcomingPaymentsScreen());
    final upLater = tester.getCenter(find.byTooltip(loc('یک ماه بعد'))).dx;
    final upEarlier = tester.getCenter(find.byTooltip(loc('یک ماه قبل'))).dx;
    final upFirst = tester.getCenter(find.text(calendarMonthOf(DateTime.now()).name).last).dx;
    final upSecond = tester.getCenter(find.text(calendarMonthOf(DateTime.now(), 1).name).last).dx;
    await tester.pumpWidget(const SizedBox());

    await open(tester, const ReportsScreen());
    final later = find.byTooltip(loc('یک ماه بعد'));
    final earlier = find.byTooltip(loc('یک ماه قبل'));
    expect(tester.getCenter(later).dx > tester.getCenter(earlier).dx, upLater > upEarlier);
    // The chart ends with this month; the month before is on the same side
    // as an earlier month in the Upcoming chart.
    double xOf(int offset) => tester.getCenter(find.text(calendarMonthOf(DateTime.now(), offset).name).last).dx;
    expect(xOf(-1) > xOf(0), upFirst > upSecond);
    // Nothing later than this month; an earlier month after a tap.
    expect(tester.widget<IconButton>(find.ancestor(of: find.byIcon(Icons.chevron_left), matching: find.byType(IconButton)).last).onPressed, isNull);
    expect(find.text(calendarMonthOf(DateTime.now(), -6).name), findsNothing);
    await tester.tap(earlier);
    await pumpFor(tester);
    expect(find.text(calendarMonthOf(DateTime.now(), -6).name), findsWidgets);
    await tester.tap(later);
    await pumpFor(tester);
    expect(find.text(calendarMonthOf(DateTime.now(), -6).name), findsNothing);
    // A month's report from its bars.
    await tester.tap(find.text(calendarMonthOf(DateTime.now(), -3).name).last);
    await pumpFor(tester);
    expect(find.text(monthLabel(-3)), findsOneWidget);
  });

  test('what is new: every release not seen yet', () {
    expect(releaseNotesSince(kReleaseNotesVersion), isEmpty);
    expect(releaseNotesSince(kReleaseNotesVersion - 1), hasLength(releaseNoteHistory().first.$2.length));
    expect(releaseNotesSince(0), hasLength(releaseNoteHistory().fold<int>(0, (n, r) => n + r.$2.length)));
  });
}
