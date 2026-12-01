// Reminders, against a stand-in for Android's notifications: what is planned
// for the saved transactions, that a change is followed right away (also
// one that came from the other device or a restored backup), that only what
// changed is handed to Android again, the trial version's short ones, and
// what makes them come with the app closed: exact when Android allows it,
// planned again by the background job, and the test notification.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Android's side: the pending reminders and what was asked of it.
final pending = <int, Map<dynamic, dynamic>>{};
final shown = <Map<dynamic, dynamic>>[];
var scheduled = 0, cancelled = 0;

/// What Android allows: exact reminders ("Alarms & reminders"); refused:
/// turned off after the app asked, so Android refuses an exact one.
var exactOk = false, exactRefused = false;

String modeOf(Map<dynamic, dynamic> a) => (a['platformSpecifics'] as Map)['scheduleMode'] as String;

DateTime day(int inDays, [int hour = 0]) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day + inDays, hour);
}

Transaction monthly(String id, {required DateTime from, int? installments, int? daysBefore = 1, bool lastTwo = false, String note = ''}) =>
    Transaction(
      id: id,
      type: TxType.expense,
      amount: 1250000,
      categoryId: 'e_loans_car',
      accountId: 'default',
      date: from,
      recurrence: RecurrenceFrequency.monthly,
      recurrenceDay: from.day,
      installments: installments,
      merchant: 'Bank',
      notifyEnabled: true,
      notifyDaysBeforeEach: daysBefore,
      notifyLastTwoEnabled: lastTwo,
      notifyMessage: note,
    );

/// When a pending reminder comes (local time).
DateTime whenOf(Map<dynamic, dynamic> a) => DateTime.parse(a['scheduledDateTime'] as String).toLocal();

Future<void> plan({bool full = false}) async => expect(await NotificationService.instance.replan(full: full), isTrue);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dexterous.com/flutter/local_notifications'),
      (call) async {
        final a = call.arguments;
        switch (call.method) {
          case 'initialize':
            return true;
          case 'pendingNotificationRequests':
            return [
              for (final e in pending.entries) {'id': e.key, 'title': e.value['title'], 'body': e.value['body'], 'payload': e.value['payload']},
            ];
          case 'canScheduleExactNotifications':
            return exactOk;
          case 'zonedSchedule':
            if (exactRefused && modeOf(a as Map) != 'inexactAllowWhileIdle') {
              throw PlatformException(code: 'exact_alarms_not_permitted');
            }
            scheduled++;
            pending[(a as Map)['id'] as int] = a;
          case 'cancel':
            cancelled++;
            pending.remove(a is Map ? a['id'] : a);
          case 'show':
            shown.add(a as Map);
        }
        return null;
      },
    );
    SharedPreferences.setMockInitialValues({});
    NotificationService.debugAndroid = true;
    NotificationService.autoReplan = false;
    await NotificationService.instance.init();
  });

  tearDownAll(() {
    debugDefaultTargetPlatformOverride = null;
    Entitlements.debugTrial = null;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Store.forgetLoadedTransactions();
    currentLanguage.value = AppLanguage.fa;
    // The full version's rules (also when the tests run in the trial build).
    Entitlements.debugTrial = false;
    pending.clear();
    shown.clear();
    scheduled = cancelled = 0;
    exactOk = exactRefused = false;
  });

  test('a day before each of the next five payments, at 9:00', () async {
    final loan = monthly('1700000000000001', from: day(3), installments: 12, note: 'قسط ماشین');
    await Store.saveTransactions([loan]);
    await plan();
    final mine = pending.values.where((a) => a['payload'] == loan.id).toList()..sort((a, b) => whenOf(a).compareTo(whenOf(b)));
    expect(mine, hasLength(5));
    final dues = computeRecurrenceOccurrences(loan);
    for (var i = 0; i < 5; i++) {
      final due = dues[i];
      expect(whenOf(mine[i]), DateTime(due.year, due.month, due.day - 1, 9));
      expect(mine[i]['body'], contains('قسط ماشین'));
    }
    // Their ids are the series' own (the old slot 2 + index could run into
    // another series' ids once a series had many payments).
    expect(mine.map((a) => a['id']).toSet(), {for (var s = 2; s < 7; s++) NotificationService.idFor(loan.id, s)});
  });

  test('a long-running series keeps to its own ids', () async {
    // Weekly for years: hundreds of payments behind it.
    final gym = Transaction(
      id: '1600000000000002',
      type: TxType.expense,
      amount: 10,
      categoryId: 'e_leisure',
      accountId: 'default',
      date: day(-2000),
      recurrence: RecurrenceFrequency.weekly,
      recurrenceWeekday: day(-2000).weekday,
      notifyEnabled: true,
      notifyDaysBeforeEach: 2,
    );
    await Store.saveTransactions([gym]);
    await plan();
    expect(pending.keys.toSet(), {for (var s = 2; s < 7; s++) NotificationService.idFor(gym.id, s)});
    expect(pending.values.every((a) => whenOf(a).isAfter(DateTime.now())), isTrue);
  });

  test('the last two payments, when asked for', () async {
    // (The last two payments at least five weeks ahead, whatever today is.)
    final loan = monthly('1700000000000003', from: day(-20), installments: 4, daysBefore: null, lastTwo: true);
    await Store.saveTransactions([loan]);
    await plan();
    final dues = computeRecurrenceOccurrences(loan);
    expect(pending.keys.toSet(), {NotificationService.idFor(loan.id, 0), NotificationService.idFor(loan.id, 1)});
    expect(whenOf(pending[NotificationService.idFor(loan.id, 1)]!), DateTime(dues.last.year, dues.last.month, dues.last.day - 1, 9));
  });

  test('only what changed is handed to Android again', () async {
    final a = monthly('1700000000000004', from: day(5), installments: 10);
    final b = monthly('1700000000000005', from: day(8), installments: 10);
    await Store.saveTransactions([a, b]);
    await plan();
    expect(scheduled, 10);
    // Nothing changed (another save, a sync without news): nothing to do.
    scheduled = cancelled = 0;
    await plan();
    expect((scheduled, cancelled), (0, 0));
    // One of them changed (say, from the computer): only its reminders.
    await Store.saveTransactions([a.copyWith(notifyMessage: 'یادت نره'), b]);
    await plan();
    expect((scheduled, cancelled), (5, 0));
    expect(pending.values.where((x) => x['payload'] == a.id).every((x) => '${x['body']}'.contains('یادت نره')), isTrue);
    // Deleted: its reminders are gone.
    scheduled = cancelled = 0;
    await Store.saveTransactions([b]);
    await plan();
    expect((scheduled, cancelled), (0, 5));
    expect(pending.values.every((x) => x['payload'] == b.id), isTrue);
    // At the app's start everything is handed over again (alarms can be lost).
    scheduled = 0;
    await plan(full: true);
    expect(scheduled, 5);
  });

  test('a restored backup has its reminders right away', () async {
    final loan = monthly('1700000000000006', from: day(2), installments: 3);
    final data = {
      'transactions': [loan.toJson()],
      'categories': defaultCategories.map((c) => c.toJson()).toList(),
      'accounts': [defaultAccount.toJson()],
    };
    await Store.restoreBackupData(data);
    await plan();
    expect(pending.values.where((x) => x['payload'] == loan.id), hasLength(3));
  });

  test('return deadlines: two days before, 9:00, and not again when the app opens', () async {
    final t = Transaction(
      id: '1700000000000007',
      type: TxType.expense,
      amount: 90,
      categoryId: 'e_clothing',
      accountId: 'default',
      date: day(-3),
      merchant: 'Shop',
      items: [ReceiptItemEntry(name: 'کفش', returnUntil: day(10))],
    );
    await Store.saveTransactions([t]);
    await plan();
    final r = pending.values.single;
    expect(whenOf(r), day(8, 9));
    expect(r['body'], contains('کفش'));
    await checkReturnDeadlines();
    expect(shown, isEmpty);
  });

  test('each kind of reminder has its own channel', () async {
    final loan = monthly('1700000000000008', from: day(4), installments: 2);
    await Store.saveTransactions([loan]);
    await plan();
    expect(pending.values.map((a) => (a['platformSpecifics'] as Map)['channelId']).toSet(), {'recurring_due'});
    await NotificationService.instance.showNow(1, 'x', 'y', channel: 'spending_alerts');
    expect((shown.single['platformSpecifics'] as Map)['channelId'], 'spending_alerts');
  });

  test('never more than Android allows', () {
    final plan = [
      for (var i = 0; i < 450; i++)
        PlannedReminder(id: i, when: day(i + 1), title: 't', body: 'b', channel: 'recurring_due'),
      PlannedReminder(id: 999999, when: day(900), title: 'n', body: 'n', channel: 'app_notices'),
    ];
    final kept = limitReminders(plan);
    expect(kept, hasLength(400));
    expect(kept.any((p) => p.channel == 'app_notices'), isTrue);
    expect(kept.where((p) => p.channel == 'recurring_due').map((p) => p.id).reduce((a, b) => a > b ? a : b), 398);
  });

  group('with the app closed', () {
    test('exact when Android allows it, and all set again when that changes', () async {
      final loan = monthly('1700000000000015', from: day(3), installments: 12);
      await Store.saveTransactions([loan]);
      await plan();
      expect(pending.values.map(modeOf).toSet(), {'inexactAllowWhileIdle'});
      // "Alarms & reminders" turned on: the next planning sets each one again.
      exactOk = true;
      scheduled = 0;
      await plan();
      expect(scheduled, 5);
      expect(pending.values.map(modeOf).toSet(), {'exactAllowWhileIdle'});
      scheduled = 0;
      await plan();
      expect(scheduled, 0);
    });

    test('an exact one Android refuses is set as close as it lets', () async {
      exactOk = exactRefused = true;
      final loan = monthly('1700000000000016', from: day(3), installments: 2);
      await Store.saveTransactions([loan]);
      await plan();
      expect(pending, hasLength(2));
      expect(pending.values.map(modeOf).toSet(), {'inexactAllowWhileIdle'});
    });

    test("the background job plans them from the saved data, in the app's language, lost ones too", () async {
      final loan = monthly('1700000000000017', from: day(3), installments: 12);
      await Store.saveTransactions([loan]);
      await Store.saveLanguage(AppLanguage.en);
      await planRemindersInBackground();
      expect(currentLanguage.value, AppLanguage.en);
      final mine = pending.values.where((a) => a['payload'] == loan.id).toList();
      expect(mine, hasLength(5));
      // (Its text in English: no Persian letters or digits.)
      expect('${mine.first['body']}', isNot(matches(RegExp('[\u0600-\u06FF]'))));
      // Android lost them (a phone maker's cleaner): back on the next run.
      pending.clear();
      await planRemindersInBackground();
      expect(pending.values.where((a) => a['payload'] == loan.id), hasLength(5));
    });

    test('a test notification a minute later, which planning leaves alone', () async {
      expect(await NotificationService.instance.sendTest(), isTrue);
      final t = pending[NotificationService.testId]!;
      expect(t['title'], 'اعلان آزمایشی');
      expect(whenOf(t).difference(DateTime.now()).inSeconds, inInclusiveRange(50, 61));
      await plan(full: true);
      expect(pending.keys, [NotificationService.testId]);
    });
  });

  group('the trial version', () {

    test('the first six months: reminders in full', () async {
      Entitlements.debugTrial = true;
      Entitlements.debugSet(start: day(-40));
      final loan = monthly('1700000000000009', from: day(3), installments: 3);
      await Store.saveTransactions([loan]);
      await plan();
      final mine = pending.values.where((a) => a['payload'] == loan.id).toList();
      expect(mine, hasLength(3));
      expect(mine.first['title'], isNot('یادآوری پرداخت'));
    });

    test('after six months: one short reminder a day, without names or amounts', () async {
      Entitlements.debugTrial = true;
      Entitlements.debugSet(start: day(-200));
      // Two series due on the same day, one more a week later.
      final a = monthly('1700000000000010', from: day(5), installments: 1, note: 'قسط ماشین');
      final b = monthly('1700000000000011', from: day(5), installments: 1, note: 'اجاره');
      final c = monthly('1700000000000012', from: day(12), installments: 1);
      await Store.saveTransactions([a, b, c]);
      await plan();
      expect(pending, hasLength(2));
      for (final r in pending.values) {
        expect(r['title'], 'یادآوری پرداخت');
        expect(r['payload'], ''); // a tap just opens the app
        expect('${r['body']}', isNot(contains('قسط ماشین')));
        expect('${r['body']}', isNot(contains('۱٬۲۵۰٬۰۰۰')));
        expect((r['platformSpecifics'] as Map)['channelId'], 'reminder_summary');
      }
      final first = pending[NotificationService.teaserIdFor(day(4))]!;
      expect(first['body'], contains('۲ پرداخت'));
      // Turned off: none at all.
      Entitlements.debugSet(start: day(-200), teasersOn: false);
      await plan();
      expect(pending, isEmpty);
    });

    test('reminders that come after the six months are short ones already', () async {
      Entitlements.debugTrial = true;
      // The six months end in three days.
      Entitlements.debugSet(start: day(3 - Entitlements.fullReminderDays));
      final loan = monthly('1700000000000013', from: day(2), installments: 3);
      await Store.saveTransactions([loan]);
      await plan();
      final byTitle = pending.values.map((a) => a['title']).toList();
      expect(byTitle.where((t) => t == 'یادآوری پرداخت'), hasLength(2));
      expect(byTitle.where((t) => t != 'یادآوری پرداخت'), hasLength(1));
    });

    test('a message a week before the six months end, and before the trial ends', () async {
      Entitlements.debugTrial = true;
      Entitlements.debugSet(start: day(-1));
      await plan();
      final notices = pending.entries.where((e) => e.key > NotificationService.noticeIdBase).map((e) => e.value).toList();
      expect(notices, hasLength(3));
      final whens = notices.map(whenOf).toList()..sort();
      final end = Entitlements.trialEnd, switchAt = Entitlements.fullRemindersEnd;
      expect(whens, [
        DateTime(end.year, end.month, end.day - 7, 10),
        DateTime(end.year, end.month, end.day - 1, 10),
        DateTime(switchAt.year, switchAt.month, switchAt.day - 7, 10),
      ]);
    });

    test('an alert right away is a short one too, and only one a day', () async {
      Entitlements.debugTrial = true;
      Entitlements.debugSet(start: day(-200));
      await NotificationService.instance.showNow(1, 'هزینه‌ی «خوراک» غیرعادی بالاست', '۲٬۰۰۰٬۰۰۰', channel: 'spending_alerts');
      await NotificationService.instance.showNow(2, 'x', 'y');
      expect(shown, hasLength(1));
      expect(shown.single['title'], 'یادآوری');
      expect('${shown.single['body']}', isNot(contains('۲٬۰۰۰٬۰۰۰')));
    });

    test('budget alerts stop with the trial', () async {
      final now = DateTime.now();
      await Store.saveBudgetGoals([const BudgetGoal(categoryId: 'e_food', monthlyAmount: 100)]);
      await Store.saveTransactions([
        Transaction(id: '1700000000000014', type: TxType.expense, amount: 300, categoryId: 'e_food', accountId: 'default', date: DateTime(now.year, now.month, now.day)),
      ]);
      Entitlements.debugTrial = true;
      Entitlements.debugSet(start: day(-31));
      await checkBudgetGoals();
      expect(shown, isEmpty);
      Entitlements.debugSet(start: day(-3));
      await checkBudgetGoals();
      expect(shown, hasLength(1));
    });
  });
}
