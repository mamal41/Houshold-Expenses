// The trial version on Cafe Bazaar: everything open for 30 days, then the
// basics; a new install or a restored backup doesn't start it again, neither
// does setting the clock back; and all of the data moves to the full
// version.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

DateTime day(int inDays) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day + inDays);
}

String idAt(DateTime t, [String prefix = '']) => '$prefix${t.microsecondsSinceEpoch}';

Transaction tx(String id, {DateTime? date}) =>
    Transaction(id: id, type: TxType.expense, amount: 10, categoryId: 'e_food', accountId: 'default', date: date ?? day(0));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Store.forgetLoadedTransactions();
    currentLanguage.value = AppLanguage.fa;
    Entitlements.debugTrial = true;
  });
  tearDown(() => Entitlements.debugTrial = null);

  test('when records were made, from their ids', () {
    final a = DateTime(2026, 3, 1, 10), b = DateTime(2026, 9, 9, 18);
    final times = recordTimes([idAt(b), '${idAt(a, 'bank_')}_3', '${idAt(b)}_out', idAt(a, 'c_'), 'default', 'e_food', 'sl_12']);
    expect(times.oldest, a);
    expect(times.newest, b);
    expect(recordTimes(['default', 'i_salary']).oldest, isNull);
  });

  test('a new install: 30 days with everything open', () async {
    await Entitlements.load();
    expect(Entitlements.premium, isTrue);
    expect(Entitlements.daysLeft, Entitlements.trialDays);
    expect(Entitlements.fullReminders, isTrue);
  });

  test('the trial ends after 30 days', () async {
    SharedPreferences.setMockInitialValues({'trial_start': day(-29).toIso8601String()});
    await Entitlements.load();
    expect((Entitlements.premium, Entitlements.daysLeft), (true, 1));
    SharedPreferences.setMockInitialValues({'trial_start': day(-30).toIso8601String()});
    await Entitlements.load();
    expect((Entitlements.premium, Entitlements.daysLeft), (false, 0));
    // Reminders keep their details for six months.
    expect(Entitlements.fullReminders, isTrue);
  });

  test('a new install with old data: the trial began with the oldest record', () async {
    await Store.saveTransactions([tx(idAt(day(-45)), date: day(-45)), tx(idAt(day(-2)))]);
    await Entitlements.load();
    expect(Entitlements.start, day(-45));
    expect(Entitlements.premium, isFalse);
  });

  test('setting the clock back does not make the trial longer', () async {
    SharedPreferences.setMockInitialValues({
      'trial_start': day(-10).toIso8601String(),
      // The latest time seen was 25 days later than the phone says now.
      'trial_clock_seen': day(25).toIso8601String(),
    });
    await Entitlements.load();
    expect(Entitlements.premium, isFalse);
    // Neither do records made "later" than the clock says.
    SharedPreferences.setMockInitialValues({'trial_start': day(-10).toIso8601String()});
    await Store.saveTransactions([tx(idAt(day(-10))), tx(idAt(DateTime.now().add(const Duration(hours: 30))))]);
    await Entitlements.load();
    expect(Entitlements.now.isAfter(DateTime.now().add(const Duration(hours: 29))), isTrue);
  });

  test('a restored backup carries the trial start', () async {
    await Entitlements.load();
    expect(Entitlements.premium, isTrue);
    await Store.restoreBackupData({
      'exportedAt': day(-1).toIso8601String(),
      'trialStart': day(-60).toIso8601String(),
      'transactions': <Object>[],
      'categories': defaultCategories.map((c) => c.toJson()).toList(),
      'accounts': [defaultAccount.toJson()],
    });
    expect(Entitlements.start, day(-60));
    expect(Entitlements.premium, isFalse);
  });

  test('after the trial: five receipt reads a month', () async {
    SharedPreferences.setMockInitialValues({'trial_start': day(-40).toIso8601String()});
    await Entitlements.load();
    expect(await Entitlements.scansLeft(), 5);
    for (var i = 0; i < 5; i++) {
      await Entitlements.noteScan();
    }
    expect(await Entitlements.scansLeft(), 0);
    // During the trial (and in every other version): no limit.
    Entitlements.debugSet(start: day(-2));
    expect(await Entitlements.scansLeft(), isNull);
  });

  test('every other version: everything open, no trial', () async {
    Entitlements.debugTrial = false;
    SharedPreferences.setMockInitialValues({'trial_start': day(-400).toIso8601String()});
    await Entitlements.load();
    expect(Entitlements.premium, isTrue);
    expect(Entitlements.fullReminders, isTrue);
    expect(Entitlements.teaserFrom, isNull);
    expect(await Entitlements.scansLeft(), isNull);
    expect(appMenuEntries().any((m) => m.premium), isFalse);
    expect((await Store.exportBackupData()).containsKey('trialStart'), isFalse);
  });

  test('the menu: the full version\'s pages marked; once the trial is over they say so', () async {
    Entitlements.debugSet(start: day(-2));
    var entries = appMenuEntries();
    expect(entries.where((m) => m.premium).map((m) => m.index).toSet(), premiumMenuIndices);
    expect(entries.firstWhere((m) => m.index == 7).builder(), isA<ReportsScreen>());
    expect(entries.any((m) => m.index == 24), isTrue); // "Full version"
    Entitlements.debugSet(start: day(-31));
    entries = appMenuEntries();
    expect(entries.firstWhere((m) => m.index == 7).builder(), isA<PremiumScreen>());
    // The basics stay.
    for (final i in [0, 12, 23, 13, 20, 2, 1, 6, 3]) {
      expect(entries.firstWhere((m) => m.index == i).premium, isFalse, reason: 'menu entry $i');
    }
  });

  test('all of the data goes into a backup (and the move to the full version)', () async {
    Entitlements.debugSet(start: day(-5));
    await Store.saveTransactions([tx(idAt(day(-1)))]);
    await Store.saveBudgetGoals([const BudgetGoal(categoryId: 'e_food', monthlyAmount: 500)]);
    await Store.saveSavingsGoals([const SavingsGoal(id: 'sg_1', name: 'سفر', targetAmount: 1000)]);
    await Store.saveSavingsContributions([SavingsContribution(id: 'sc_1', goalId: 'sg_1', amount: 200, date: day(-1))]);
    await Store.saveShoppingLists([const ShoppingList(id: 'sl_1', name: 'هفتگی', items: [ShoppingListItem(id: 'sli_1', name: 'نان')])]);
    await Store.saveExchangeRates({'EUR': 60000});
    final data = await Store.exportBackupData();
    expect(data['trialStart'], isNotNull);
    // Into another phone (the full version).
    SharedPreferences.setMockInitialValues({});
    Store.forgetLoadedTransactions();
    Entitlements.debugTrial = false;
    await Store.restoreBackupData(data);
    expect(await Store.loadTransactions(), hasLength(1));
    expect((await Store.loadBudgetGoals()).single.monthlyAmount, 500);
    expect((await Store.loadSavingsGoals()).single.name, 'سفر');
    expect((await Store.loadSavingsContributions()).single.amount, 200);
    expect((await Store.loadShoppingLists()).single.items.single.name, 'نان');
    expect(await Store.loadExchangeRates(), {'EUR': 60000});
  });

  test('an older backup (without goals and lists) leaves them as they are', () async {
    await Store.saveBudgetGoals([const BudgetGoal(categoryId: 'e_food', monthlyAmount: 500)]);
    await Store.restoreBackupData({
      'transactions': [tx('1700000000000001').toJson()],
      'categories': defaultCategories.map((c) => c.toJson()).toList(),
      'accounts': [defaultAccount.toJson()],
    });
    expect(await Store.loadBudgetGoals(), hasLength(1));
  });

  group('screens', () {
    for (final lang in AppLanguage.values) {
      testWidgets('the full version page fits a phone (${lang.name})', (tester) async {
        currentLanguage.value = lang;
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        for (final start in [day(-3), day(-40)]) {
          Entitlements.debugSet(start: start);
          await tester.pumpWidget(const MaterialApp(home: PremiumScreen(feature: 'گزارش‌ها')));
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(find.text(loc('دریافت نسخه‌ی کامل از بازار')), findsOneWidget);
        }
      });
    }

    testWidgets('the menu shows the mark', (tester) async {
      Entitlements.debugSet(start: day(-3));
      tester.view.physicalSize = const Size(600, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final key = GlobalKey<ScaffoldState>();
      await tester.pumpWidget(MaterialApp(home: Scaffold(key: key, drawer: const AppDrawer(currentIndex: 0), body: const SizedBox())));
      key.currentState!.openDrawer();
      await tester.pumpAndSettle();
      // Its groups opened (they start folded).
      for (var i = 0; i < MenuGroup.values.length; i++) {
        await tester.tap(find.byType(MenuGroupHeader).at(i));
        await tester.pumpAndSettle();
      }
      expect(find.byType(PremiumBadge), findsNWidgets(premiumMenuIndices.length));
      expect(find.text('${loc('نسخه‌ی آزمایشی')} • ${locf('{0} روز مانده', [persianDigits('${Entitlements.daysLeft}')])}'), findsOneWidget);
    });

    testWidgets('a locked page says what the full version has', (tester) async {
      Entitlements.debugSet(start: day(-40));
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
        return Scaffold(body: Center(child: FilledButton(onPressed: () => requirePremium(context, 'خروجی اکسل'), child: const Text('go'))));
      })));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.textContaining('خروجی اکسل'), findsWidgets);
      await tester.tap(find.text(loc('درباره‌ی نسخه‌ی کامل')));
      await tester.pumpAndSettle();
      expect(find.byType(PremiumScreen), findsOneWidget);
      expect(find.text(loc('دوره‌ی آزمایشی تمام شده است')), findsOneWidget);
    });
  });
}
