// Reminders that come without opening the app (Android).
//
// Reminders are alarms handed to Android ahead of time (NotificationService),
// so they come with the app closed - as long as Android lets them: exact
// reminders allowed, the app not held back to save battery, and on some
// phones its autostart on. Only the next few of each series are set at a
// time, so a background job (WorkManager) plans them again twice a day:
// later ones are added as time moves on, and lost ones (a force stop, a
// phone maker's cleaner) come back, without the app being opened.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'main.dart';

const _taskName = 'plan_reminders';
const _uniqueName = 'personal_finance.plan_reminders';

/// Where Android's background job starts (its own isolate, no screen).
@pragma('vm:entry-point')
void backgroundDispatcher() {
  Workmanager().executeTask((task, input) async {
    try {
      await planRemindersInBackground();
    } catch (_) {
      // Next time; the reminders already set stay.
    }
    return true;
  });
}

/// What the background job does: the reminders planned again from the
/// saved data, in the app's language and calendar.
Future<void> planRemindersInBackground() async {
  WidgetsFlutterBinding.ensureInitialized();
  // (What the app saved since this isolate last looked.)
  await (await SharedPreferences.getInstance()).reload();
  currentLanguage.value = await Store.loadLanguage();
  currentCalendarSystem.value = await Store.loadCalendarSystem();
  await Entitlements.load();
  await NotificationService.instance.init(background: true);
  await NotificationService.instance.replan(full: true);
}

/// Asks Android to run [planRemindersInBackground] about twice a day
/// (kept across restarts of the phone; Android may move it a little to
/// save battery).
Future<void> startBackgroundReminders() async {
  if (!Platform.isAndroid) return;
  await Workmanager().initialize(backgroundDispatcher);
  await Workmanager().registerPeriodicTask(
    _uniqueName,
    _taskName,
    frequency: const Duration(hours: 12),
    initialDelay: const Duration(hours: 1),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
  );
}

/// What decides whether reminders come with the app closed.
typedef ReminderReadiness = ({bool notifications, bool exact, bool battery});

Future<ReminderReadiness> reminderReadiness() async => (
      notifications: await NotificationService.instance.notificationsAllowed(),
      exact: await NotificationService.instance.exactAllowed(),
      battery: !await AppChannel.batteryRestricted(),
    );

const _offeredKey = 'background_reminders_offered';

/// Once: when reminders are in use but Android holds the app back to save
/// battery, offers to let it run in the background. [onlyWithReminders]:
/// only if some reminder is turned on.
Future<void> offerBackgroundReminders(BuildContext context, {bool onlyWithReminders = false}) async {
  if (!NotificationService.onAndroid) return;
  final sp = await SharedPreferences.getInstance();
  if (sp.getBool(_offeredKey) ?? false) return;
  if (onlyWithReminders) {
    final tx = await Store.loadConfirmedTransactions();
    if (!tx.any((t) => t.notifyEnabled && t.isRecurring)) return;
  }
  if (!await AppChannel.batteryRestricted()) return;
  await sp.setBool(_offeredKey, true);
  if (!context.mounted) return;
  final lift = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.notifications_active_outlined),
      title: Text(loc('یادآوری‌ها حتی وقتی برنامه بسته است')),
      content: Text(
        loc('برای اینکه یادآوری‌ها سر وقت برسند، حتی اگر برنامه چند روز باز نشود، محدودیت باتری را برای این برنامه بردارید. بعداً هم در «تنظیمات › اعلان‌ها و یادآوری‌ها» می‌توانید.'),
        style: const TextStyle(height: 1.7),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(loc('بعداً'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(loc('برداشتن محدودیت'))),
      ],
    ),
  );
  if (lift == true) await AppChannel.liftBatteryRestriction();
}

/// What a phone maker calls its own background limit, when it has one.
String? autostartHint(String manufacturer) {
  final m = manufacturer.toLowerCase();
  if (RegExp('xiaomi|redmi|poco').hasMatch(m)) {
    return loc('در گوشی‌های شیائومی: در تنظیمات برنامه «Autostart / اجرای خودکار» را روشن کنید و در «Battery saver» گزینه‌ی «No restrictions» را بزنید.');
  }
  if (RegExp('huawei|honor').hasMatch(m)) {
    return loc('در گوشی‌های هوآوی و آنر: در «Battery › App launch» این برنامه را «Manage manually» کنید و هر سه گزینه را روشن کنید.');
  }
  if (RegExp('oppo|realme|oneplus').hasMatch(m)) {
    return loc('در گوشی‌های اوپو، ریلمی و وان‌پلاس: در تنظیمات باتری برنامه «Allow background activity» و «Auto launch» را روشن کنید.');
  }
  if (m.contains('vivo')) {
    return loc('در گوشی‌های ویوو: در «Battery › Background power consumption» به این برنامه اجازه دهید و «Auto-start» را روشن کنید.');
  }
  if (m.contains('samsung')) {
    return loc('در گوشی‌های سامسونگ: در «Battery › Background usage limits» این برنامه را از «Sleeping apps» بیرون بیاورید.');
  }
  return null;
}

/// Settings › Notifications and reminders: whether reminders can come with
/// the app closed, how to make them, and a test notification.
class ReminderSettingsScreen extends StatefulWidget {
  const ReminderSettingsScreen({super.key});
  @override
  State<ReminderSettingsScreen> createState() => _ReminderSettingsScreenState();
}

class _ReminderSettingsScreenState extends State<ReminderSettingsScreen> with WidgetsBindingObserver {
  ReminderReadiness? ready;
  String maker = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from Android's settings: what changed there.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final r = await reminderReadiness();
    final m = await AppChannel.manufacturer();
    // Exact reminders just allowed: those already set become exact too.
    if (ready != null && r.exact && !ready!.exact) unawaited(NotificationService.instance.replan(full: true));
    if (!mounted) return;
    setState(() {
      ready = r;
      maker = m;
    });
  }

  Future<void> _test() async {
    final ok = await NotificationService.instance.sendTest();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? loc('برنامه را ببندید؛ تا یک دقیقه‌ی دیگر یک اعلان آزمایشی می‌آید.')
          : loc('اعلان آزمایشی فرستاده نشد. اجازه‌ی اعلان را بررسی کنید.')),
      duration: const Duration(seconds: 6),
    ));
  }

  Widget _item({
    required bool ok,
    required String title,
    required String okText,
    required String problem,
    required String action,
    required Future<void> Function() onFix,
  }) {
    final colors = ChartColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(ok ? Icons.check_circle : Icons.error_outline, color: ok ? colors.good : colors.warning),
                const SizedBox(width: 10),
                Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600))),
              ],
            ),
            const SizedBox(height: 6),
            Text(ok ? okText : problem, style: TextStyle(fontSize: 13, height: 1.6, color: scheme.onSurfaceVariant)),
            if (!ok) ...[
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton.tonal(onPressed: onFix, child: Text(action)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = ready;
    final scheme = Theme.of(context).colorScheme;
    final hint = autostartHint(maker);
    return Scaffold(
      appBar: AppBar(title: Text(loc('اعلان‌ها و یادآوری‌ها'))),
      body: r == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  loc('یادآوری‌های اقساط، مهلت مرجوعی و پیام‌های برنامه پیشاپیش به اندروید سپرده می‌شوند و حتی وقتی برنامه بسته است سر وقت می‌آیند؛ برنامه هم روزی دو بار در پس‌زمینه آن‌ها را به‌روز می‌کند. به شرطی که این‌ها درست باشد:'),
                  style: TextStyle(height: 1.7, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                _item(
                  ok: r.notifications,
                  title: loc('اجازه‌ی نمایش اعلان'),
                  okText: loc('برنامه اجازه‌ی نمایش اعلان دارد.'),
                  problem: loc('اندروید نمایش اعلان‌های این برنامه را بسته است.'),
                  action: loc('اجازه دادن'),
                  onFix: () async {
                    await NotificationService.instance.requestPermission();
                    // Refused before: only Android's page can turn it on.
                    if (!await NotificationService.instance.notificationsAllowed()) await AppChannel.openAppSettings();
                    await _refresh();
                  },
                ),
                _item(
                  ok: r.exact,
                  title: loc('یادآوری در زمان دقیق'),
                  okText: loc('یادآوری‌ها درست در زمان خودشان می‌آیند.'),
                  problem: loc('اندروید ممکن است یادآوری‌ها را ساعت‌ها عقب بیندازد، یا تا باز کردن برنامه نگه دارد. «هشدارها و یادآوری‌ها» را برای این برنامه روشن کنید.'),
                  action: loc('اجازه دادن'),
                  onFix: () async {
                    await NotificationService.instance.askExact();
                    await _refresh();
                  },
                ),
                _item(
                  ok: r.battery,
                  title: loc('بدون محدودیت باتری'),
                  okText: loc('اندروید برنامه را در پس‌زمینه محدود نمی‌کند.'),
                  problem: loc('اندروید برای صرفه‌جویی باتری برنامه را در پس‌زمینه محدود می‌کند و یادآوری‌ها ممکن است دیر برسند.'),
                  action: loc('برداشتن محدودیت'),
                  onFix: () async {
                    await AppChannel.liftBatteryRestriction();
                    await _refresh();
                  },
                ),
                if (hint != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.phone_android, color: scheme.primary),
                              const SizedBox(width: 10),
                              Expanded(child: Text(loc('تنظیم مخصوص این گوشی'), style: const TextStyle(fontWeight: FontWeight.w600))),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(hint, style: TextStyle(fontSize: 13, height: 1.6, color: scheme.onSurfaceVariant)),
                          const SizedBox(height: 8),
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: OutlinedButton(onPressed: AppChannel.openAppSettings, child: Text(loc('تنظیمات برنامه در اندروید'))),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  icon: const Icon(Icons.notifications_outlined),
                  label: Text(loc('فرستادن اعلان آزمایشی')),
                  onPressed: r.notifications ? _test : null,
                ),
                const SizedBox(height: 8),
                Text(
                  loc('اعلان آزمایشی یک دقیقه بعد می‌آید؛ برنامه را ببندید و ببینید با برنامه‌ی بسته هم می‌رسد.'),
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
    );
  }
}
