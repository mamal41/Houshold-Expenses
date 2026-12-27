// Amounts in another currency than the main one count everywhere, at the rate
// of the latest transfer between the two on or before their day; lists show
// the main-currency equivalent; a transaction's details show the rate and the
// transfer it comes from, which opens when the rate is tapped.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> pumpFor(WidgetTester tester, [int steps = 10]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

DateTime day(int inDays) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day + inDays);
}

const eur = Account(id: 'eur', name: 'Euro', type: AccountType.bank, currency: 'EUR');
const irr = Account(id: 'irr', name: 'Rial', type: AccountType.bank, currency: 'IRR');

/// A transfer of [sent] from [from] to [to], [received] arriving.
List<Transaction> transfer(String base, Account from, Account to, double sent, double received, DateTime date) => [
      Transaction(id: '${base}_out', type: TxType.expense, amount: sent, categoryId: '_transfer_out_', accountId: from.id, date: date),
      Transaction(id: '${base}_in', type: TxType.income, amount: received, categoryId: '_transfer_in_', accountId: to.id, date: date),
    ];

Transaction spend(String id, Account a, double amount, DateTime date, {String merchant = ''}) =>
    Transaction(id: id, type: TxType.expense, amount: amount, categoryId: 'e_food', accountId: a.id, date: date, merchant: merchant);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Store.forgetLoadedTransactions();
    currentLanguage.value = AppLanguage.fa;
    currentCalendarSystem.value = CalendarSystem.jalali;
  });

  group('the rate of an amount', () {
    // 1 EUR = 1,200,000 IRR from 60 days ago, 1,500,000 from 20 days ago.
    final tx = [
      ...transfer('1700000000000001', eur, irr, 100, 120000000, day(-60)),
      ...transfer('1700000000000002', eur, irr, 50, 75000000, day(-20)),
    ];
    final rates = CurrencyRates.build(tx, const [eur, irr]);

    test('the latest transfer on or before the day, the same day included', () {
      expect(rates.rateFor('irr', day(-30))!.perMain, closeTo(1 / 1200000, 1e-15));
      expect(rates.rateFor('irr', day(-30))!.point!.transferId, '1700000000000001_in');
      expect(rates.rateFor('irr', day(-20))!.perMain, closeTo(1 / 1500000, 1e-15));
      expect(rates.rateFor('irr', day(-1))!.point!.transferId, '1700000000000002_in');
      expect(rates.amountToMain(3000000, 'irr', day(-1)), 2);
      expect(rates.rateFor('irr', day(-1))!.approximate, isFalse);
    });

    test('before the first transfer: its rate, approximately', () {
      final r = rates.rateFor('irr', day(-90))!;
      expect(r.approximate, isTrue);
      expect(r.point!.transferId, '1700000000000001_in');
      expect(rates.amountToMain(12000000, 'irr', day(-90)), 10);
    });

    test('the main currency is itself; Toman follows Rial; the other way counts too', () {
      expect(rates.amountToMain(7, 'eur', day(-1)), 7);
      const irt = Account(id: 'irt', name: 'Toman', type: AccountType.cash, currency: 'IRT');
      final withToman = CurrencyRates.build(tx, const [eur, irr, irt]);
      expect(withToman.amountToMain(150000, 'irt', day(-1)), 1, reason: '1 Toman = 10 Rial');
      // Rial back to Euro: 2,000,000 Rial for 1 Euro.
      final back = CurrencyRates.build([...tx, ...transfer('1700000000000003', irr, eur, 2000000, 1, day(-2))], const [eur, irr]);
      expect(back.amountToMain(2000000, 'irr', day(-1)), 1);
      expect(back.rateFor('irr', day(-1))!.point!.transferId, '1700000000000003_out');
    });

    test('no transfer: the day rate typed in, else not known', () {
      const usd = Account(id: 'usd', name: 'Dollar', type: AccountType.cash, currency: 'USD', exchangeRateToMain: 0.9);
      const gbp = Account(id: 'gbp', name: 'Pound', type: AccountType.cash, currency: 'GBP');
      final r = CurrencyRates.build(tx, const [eur, irr, usd, gbp]);
      expect(r.amountToMain(10, 'usd', day(-1)), 9);
      expect(r.rateFor('usd', day(-1))!.point, isNull);
      expect(r.rateFor('gbp', day(-1)), isNull);
      expect(r.unknownIn([spend('x', gbp, 5, day(-1)), spend('y', irr, 5, day(-1))]).map((a) => a.id), ['gbp']);
    });

    test('a transfer between two other currencies says nothing; a repeating one counts each time', () {
      const usd = Account(id: 'usd', name: 'Dollar', type: AccountType.cash, currency: 'USD');
      final r = CurrencyRates.build(transfer('1700000000000004', usd, irr, 10, 9000000, day(-5)), const [eur, irr, usd]);
      expect(r.rateFor('irr', day(-1)), isNull);
      final monthly = transfer('1700000000000005', eur, irr, 100, 150000000, day(-65))
          .map((t) => t.copyWith(recurrence: RecurrenceFrequency.monthly, recurrenceDay: dayOfMonthInCalendar(day(-65)), installments: 3))
          .toList();
      final later = CurrencyRates.build([...monthly, ...transfer('1700000000000006', eur, irr, 100, 120000000, day(-50))], const [eur, irr]);
      // The repeating transfer's next payment (about 35 days ago) comes after
      // the one-off of 50 days ago, so its rate is back.
      expect(later.rateFor('irr', day(-10))!.perMain, closeTo(1 / 1500000, 1e-15));
    });
  });

  group('on the screens', () {
    late Transaction rialSpend;
    setUp(() async {
      final month = calendarMonthOf(day(0)).start;
      final before = calendarMonthOf(day(0), -1).start;
      rialSpend = spend('1700000000000020', irr, 3000000, month, merchant: 'بازار');
      await Store.saveAccounts(const [eur, irr]);
      await Store.saveTransactions([
        ...transfer('1700000000000010', eur, irr, 50, 75000000, before),
        spend('1700000000000021', eur, 7, month, merchant: 'Lidl'),
        rialSpend,
      ]);
    });

    Future<void> open(WidgetTester tester, Widget screen) async {
      tester.view.physicalSize = const Size(420, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
        home: screen,
      ));
      await pumpFor(tester);
    }

    testWidgets('the report adds the Rial spending in Euro', (tester) async {
      await open(tester, const ReportsScreen());
      // 7 EUR + 3,000,000 IRR at 1,500,000 per Euro.
      expect(find.textContaining(formatMoney(9, 'EUR')), findsWidgets);
      expect(find.byType(UnknownRatesNotice), findsNothing);
    });

    testWidgets('a list shows the Rial amount and about how much it is in Euro', (tester) async {
      await open(tester, const AllTransactionsScreen());
      expect(find.textContaining(formatMoney(3000000, 'IRR')), findsOneWidget);
      expect(find.text('≈ ${ltr(formatMoney(2, 'EUR'))}'), findsOneWidget);
    });

    testWidgets('the details show the rate; tapping it opens the transfer, which shows both sides', (tester) async {
      await Store.loadTransactions();
      await open(tester, TransactionDetailScreen(t: rialSpend, categories: defaultCategories, accounts: const [eur, irr]));
      expect(find.text('≈ ${ltr(formatMoney(2, 'EUR'))}'), findsOneWidget);
      final from = locf('از انتقال {0}', [formatDate(calendarMonthOf(day(0), -1).start)]);
      expect(find.textContaining(from), findsOneWidget);
      await tester.tap(find.textContaining(from));
      await pumpFor(tester);
      // The transfer's Rial side, with its Euro side and its rate.
      expect(find.text(loc('مبلغ در حساب مقابل')), findsOneWidget);
      expect(find.text(ltr(formatMoney(50, 'EUR'))), findsOneWidget);
      expect(find.text(loc('نرخ این انتقال')), findsOneWidget);
    });

    testWidgets('net worth adds the Rial account at the latest rate', (tester) async {
      await open(tester, const NetWorthScreen());
      // Euro: -50 - 7; Rial: 75,000,000 - 3,000,000 = 72,000,000 = 48 EUR.
      expect(find.text(ltr(formatMoney(-9, 'EUR'))), findsOneWidget);
    });

    testWidgets('an account without any rate is left out, and the report says so', (tester) async {
      const gbp = Account(id: 'gbp', name: 'Pound', type: AccountType.cash, currency: 'GBP');
      await Store.saveAccounts(const [eur, irr, gbp]);
      final all = await Store.loadTransactions();
      await Store.saveTransactions([...all, spend('1700000000000030', gbp, 100, calendarMonthOf(day(0)).start)]);
      await open(tester, const ReportsScreen());
      expect(find.byType(UnknownRatesNotice), findsOneWidget);
      expect(find.textContaining(formatMoney(9, 'EUR')), findsWidgets);
    });
  });
}
