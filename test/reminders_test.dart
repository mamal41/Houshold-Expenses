// Reminders with the app closed (Android), against a stand-in for Android:
// the page that shows what could hold them back and fixes it, the test
// notification, the one-time offer to lift the battery restriction, and
// the way there from Settings.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Android's side: the pending reminders, what it allows, and what the app
/// asked of it.
final pending = <int, Map<dynamic, dynamic>>{};
final appCalls = <String>[];
var notificationsOn = true, exactOk = false, batteryRestricted = true;

final android = TargetPlatformVariant.only(TargetPlatform.android);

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

/// The button around [label] (whatever its kind).
ButtonStyleButton button(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('dexterous.com/flutter/local_notifications'), (call) async {
      final a = call.arguments;
      switch (call.method) {
        case 'initialize':
          return true;
        case 'areNotificationsEnabled':
          return notificationsOn;
        case 'canScheduleExactNotifications':
          return exactOk;
        case 'requestExactAlarmsPermission':
          // (Turned on in Android's page.)
          exactOk = true;
          return true;
        case 'pendingNotificationRequests':
          return [
            for (final e in pending.entries) {'id': e.key, 'title': e.value['title'], 'body': e.value['body'], 'payload': e.value['payload']},
          ];
        case 'zonedSchedule':
          pending[(a as Map)['id'] as int] = a;
        case 'cancel':
          pending.remove(a is Map ? a['id'] : a);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('personal_finance/app'), (call) async {
      appCalls.add(call.method);
      switch (call.method) {
        case 'batteryRestricted':
          return batteryRestricted;
        case 'liftBatteryRestriction':
          // (Allowed in Android's dialog.)
          batteryRestricted = false;
          return true;
        case 'manufacturer':
          return 'Xiaomi';
      }
      return true;
    });
    SharedPreferences.setMockInitialValues({});
    NotificationService.debugAndroid = true;
    NotificationService.autoReplan = false;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await NotificationService.instance.init(background: true);
    debugDefaultTargetPlatformOverride = null;
  });

  tearDownAll(() {
    Entitlements.debugTrial = null;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Store.forgetLoadedTransactions();
    currentLanguage.value = AppLanguage.fa;
    // The full version's rules (also when the tests run in the trial build).
    Entitlements.debugTrial = false;
    pending.clear();
    appCalls.clear();
    notificationsOn = true;
    exactOk = false;
    batteryRestricted = true;
  });

  testWidgets('what holds reminders back, each with its fix', (tester) async {
    await open(tester, const ReminderSettingsScreen());
    // Notifications allowed; exact reminders and the battery not yet.
    expect(find.text(loc('برنامه اجازه‌ی نمایش اعلان دارد.')), findsOneWidget);
    expect(find.textContaining(loc('«هشدارها و یادآوری‌ها» را برای این برنامه روشن کنید.')), findsOneWidget);
    expect(find.text(loc('اندروید برای صرفه‌جویی باتری برنامه را در پس‌زمینه محدود می‌کند و یادآوری‌ها ممکن است دیر برسند.')), findsOneWidget);
    // What this phone's maker adds (a Xiaomi here).
    expect(find.text(autostartHint('Xiaomi')!), findsOneWidget);
    // Exact reminders: Android's page; back in the app it shows.
    await tester.tap(find.text(loc('اجازه دادن')));
    await pumpFor(tester);
    expect(find.text(loc('یادآوری‌ها درست در زمان خودشان می‌آیند.')), findsOneWidget);
    // The battery restriction.
    await tester.tap(find.text(loc('برداشتن محدودیت')));
    await pumpFor(tester);
    expect(appCalls, contains('liftBatteryRestriction'));
    expect(find.text(loc('اندروید برنامه را در پس‌زمینه محدود نمی‌کند.')), findsOneWidget);
    expect(find.text(loc('اجازه دادن')), findsNothing);
  }, variant: android);

  testWidgets('a test notification, a minute later', (tester) async {
    await open(tester, const ReminderSettingsScreen());
    await tester.tap(find.text(loc('فرستادن اعلان آزمایشی')));
    await pumpFor(tester);
    expect(pending.keys, [NotificationService.testId]);
    expect(find.text(loc('برنامه را ببندید؛ تا یک دقیقه‌ی دیگر یک اعلان آزمایشی می‌آید.')), findsOneWidget);
  }, variant: android);

  testWidgets('notifications turned off: no test, and the way to turn them on', (tester) async {
    notificationsOn = false;
    await open(tester, const ReminderSettingsScreen());
    expect(find.text(loc('اندروید نمایش اعلان‌های این برنامه را بسته است.')), findsOneWidget);
    expect(button(tester, loc('فرستادن اعلان آزمایشی')).enabled, isFalse);
    // Refused once already: only Android's page for the app can turn them on.
    await tester.tap(find.text(loc('اجازه دادن')).first);
    await pumpFor(tester);
    expect(appCalls, contains('openAppSettings'));
  }, variant: android);

  testWidgets('the offer to lift the battery restriction: with reminders on, once', (tester) async {
    await open(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => offerBackgroundReminders(context, onlyWithReminders: true),
            child: const Text('start'),
          ),
        ),
      ),
    );
    // No reminder turned on: nothing to offer.
    await tester.tap(find.text('start'));
    await pumpFor(tester);
    expect(find.byType(AlertDialog), findsNothing);
    final now = DateTime.now();
    await tester.runAsync(() => Store.saveTransactions([
          Transaction(
            id: '1700000000000030',
            type: TxType.expense,
            amount: 100,
            categoryId: 'e_loans_car',
            accountId: 'default',
            date: now,
            recurrence: RecurrenceFrequency.monthly,
            recurrenceDay: now.day,
            notifyEnabled: true,
            notifyDaysBeforeEach: 1,
          ),
        ]));
    await tester.tap(find.text('start'));
    await pumpFor(tester);
    expect(find.text(loc('یادآوری‌ها حتی وقتی برنامه بسته است')), findsOneWidget);
    await tester.tap(find.text(loc('برداشتن محدودیت')));
    await pumpFor(tester);
    expect(appCalls, contains('liftBatteryRestriction'));
    expect(find.byType(AlertDialog), findsNothing);
    // Not again, even if the restriction comes back.
    batteryRestricted = true;
    await tester.tap(find.text('start'));
    await pumpFor(tester);
    expect(find.byType(AlertDialog), findsNothing);
  }, variant: android);

  testWidgets('Settings leads to the page', (tester) async {
    await open(tester, const SettingsScreen());
    await tester.tap(find.text(loc('اعلان‌ها و یادآوری‌ها')));
    await pumpFor(tester);
    expect(find.byType(ReminderSettingsScreen), findsOneWidget);
  }, variant: android);

  test('the setting for each phone maker that has one', () {
    for (final m in ['Xiaomi', 'Redmi', 'HUAWEI', 'HONOR', 'OPPO', 'realme', 'OnePlus', 'vivo', 'samsung']) {
      expect(autostartHint(m), isNotNull, reason: m);
    }
    expect(autostartHint('Google'), isNull);
  });
}
