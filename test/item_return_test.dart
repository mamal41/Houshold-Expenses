// Taking a bought item back to the shop from a transaction's details: a
// refund comes back to the purchase's account as its own transaction (with
// the item's name), the item is marked returned in the purchase, and that
// can be undone; a returned item has no return deadline to remind of.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> pumpFor(WidgetTester tester, [int steps = 8]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

DateTime day(int inDays) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day + inDays);
}

final purchase = Transaction(
  id: '1700000000000901',
  type: TxType.expense,
  amount: 5450000,
  categoryId: 'e_clothing',
  accountId: 'default',
  date: day(-3),
  merchant: 'فروشگاه پوشاک',
  items: [
    ReceiptItemEntry(name: 'کاپشن زمستانی', quantity: 1, price: 4650000, returnUntil: day(4)),
    const ReceiptItemEntry(name: 'جوراب', quantity: 2, price: 800000),
  ],
);

/// Opens the details of [t] from a page that keeps what it hands back.
Future<List<Object?>> openDetails(WidgetTester tester, Transaction t) async {
  final results = <Object?>[];
  tester.view.physicalSize = const Size(420, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    builder: (context, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: ElevatedButton(
            onPressed: () async => results.add(await Navigator.push<Object>(
              context,
              MaterialPageRoute(builder: (_) => TransactionDetailScreen(t: t, categories: defaultCategories, accounts: const [defaultAccount])),
            )),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await pumpFor(tester);
  return results;
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Store.forgetLoadedTransactions();
    currentLanguage.value = AppLanguage.fa;
    currentCalendarSystem.value = CalendarSystem.jalali;
    await Store.saveTransactions([purchase]);
  });

  test('a returned item is stored with its day and refund; the others as before', () {
    const kept = ReceiptItemEntry(name: 'x', price: 10);
    expect(kept.toJson().containsKey('returnedOn'), isFalse);
    expect(kept.toJson().containsKey('refundId'), isFalse);
    final back = ReceiptItemEntry.fromJson(kept.returnedAs(on: DateTime(2026, 12, 17), refundId: 'refund_1').toJson());
    expect(back.returned, isTrue);
    expect(back.returnedOn, DateTime(2026, 12, 17));
    expect(back.refundId, 'refund_1');
    expect(back.returnedAs().returned, isFalse);
    expect(back.returnedAs().refundId, isNull);
  });

  test('no return-deadline reminder for an item already returned', () {
    final now = DateTime.now();
    expect(returnReminders([purchase], now), hasLength(1));
    final returned = purchase.copyWith(items: [purchase.items[0].returnedAs(on: day(0), refundId: 'r'), purchase.items[1]]);
    expect(returnReminders([returned], now), isEmpty);
  });

  testWidgets('returning an item: a refund to the same account, the item marked, and undo', (tester) async {
    final results = await openDetails(tester, purchase);
    expect(find.text(loc('مرجوع کردن')), findsNWidgets(2));

    await tester.tap(find.text(loc('مرجوع کردن')).first);
    await pumpFor(tester);
    expect(find.text(locf('مرجوع کردن «{0}»', ['کاپشن زمستانی'])), findsOneWidget);
    // Nothing typed: says so and stays.
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.text(loc('مرجوع کن')));
    await pumpFor(tester, 2);
    expect(find.text(loc('مبلغی را که پس می‌گیرید وارد کنید.')), findsOneWidget);
    // The item's price.
    await tester.enterText(find.byType(TextField), '4650000');
    await tester.pump();
    await tester.tap(find.text(loc('مرجوع کن')));
    await pumpFor(tester);

    final all = await Store.loadTransactions();
    final refund = all.singleWhere((t) => t.id != purchase.id);
    expect(refund.type, TxType.income);
    expect(refund.categoryId, 'i_refund');
    expect(refund.amount, 4650000);
    expect(refund.accountId, purchase.accountId);
    expect(refund.date, day(0));
    expect(refund.merchant, 'فروشگاه پوشاک');
    expect(refund.note, contains('کاپشن زمستانی'));
    final saved = all.singleWhere((t) => t.id == purchase.id);
    expect(saved.amount, purchase.amount, reason: 'the purchase itself stays as it was paid');
    expect(saved.items[0].returned, isTrue);
    expect(saved.items[0].refundId, refund.id);
    expect(saved.items[1].returned, isFalse);

    // Shown as returned, with undo; the other item can still be returned.
    expect(find.text(loc('لغو مرجوعی')), findsOneWidget);
    expect(find.text(loc('مرجوع کردن')), findsOneWidget);
    expect(find.text(loc('کالای مرجوع‌شده')), findsOneWidget);

    // Undo: the refund goes, the item counts as bought again.
    await tester.tap(find.text(loc('لغو مرجوعی')));
    await pumpFor(tester);
    await tester.tap(find.widgetWithText(FilledButton, loc('لغو مرجوعی')));
    await pumpFor(tester);
    final after = await Store.loadTransactions();
    expect(after.map((t) => t.id), [purchase.id]);
    expect(after.single.items.any((it) => it.returned), isFalse);

    // Back: the list gets the saved purchase, so it reloads.
    await tester.pageBack();
    await pumpFor(tester, 12);
    expect(results.single, isA<Transaction>());
    expect((results.single as Transaction).id, purchase.id);
  });

  testWidgets('no return button on an income', (tester) async {
    final income = Transaction(
      id: '1700000000000902',
      type: TxType.income,
      amount: 100,
      categoryId: 'i_misc',
      accountId: 'default',
      date: day(-1),
      items: const [ReceiptItemEntry(name: 'x', price: 100)],
    );
    await Store.saveTransactions([income]);
    await openDetails(tester, income);
    expect(find.text(loc('اقلام')), findsOneWidget);
    expect(find.text(loc('مرجوع کردن')), findsNothing);
  });
}
