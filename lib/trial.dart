// The free trial version on Cafe Bazaar: what it opens and for how long, its
// locks, the page about the full version and moving its data there - and the
// other side of that move in every other Android version (a backup handed
// over from another app).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'main.dart';

/// The free trial version on Cafe Bazaar (--dart-define=BAZAAR_TRIAL=true,
/// next to BAZAAR=true): a separate app. Everything is open for its first
/// 30 days; then the everyday basics stay free and the rest is in the full
/// version (the paid app on Bazaar), which can take this one's data along.
const kBazaarTrial = bool.fromEnvironment('BAZAAR_TRIAL');

/// The full version's package (its page on Bazaar).
const kFullVersionPackage = 'com.personalfinance.personal_finance.bazaar';

/// The app's name as shown inside it.
String get appTitle => Entitlements.isTrial ? loc('مدیریت مالی شخصی (نسخه‌ی آزمایشی)') : loc('مدیریت مالی شخصی');

/// What the trial version opens, and until when. In every other version
/// everything is open and none of this does anything.
class Entitlements {
  Entitlements._();

  /// Everything open from the first use.
  static const trialDays = 30;

  /// Reminders show their details (names, amounts) this long; after that a
  /// short daily reminder without them.
  static const fullReminderDays = 183;

  /// Receipts or payslips read per month once the trial is over.
  static const scanQuota = 5;

  /// Accounts (in the main currency) once the trial is over.
  static const freeAccounts = 2;

  /// Tests run the trial's rules (normally only the trial build does).
  @visibleForTesting
  static bool? debugTrial;

  static bool get isTrial => debugTrial ?? kBazaarTrial;

  static DateTime? _start;
  static DateTime? _seen;
  static bool _teasersOn = true;

  static const _startKey = 'trial_start';
  static const _seenKey = 'trial_clock_seen';
  static const _teasersKey = 'trial_teasers_on';
  static const _scansKey = 'trial_scans';

  /// The day the trial began.
  static DateTime get start => _start ?? DateUtils.dateOnly(DateTime.now());

  /// Now - but never earlier than the latest time already seen: setting the
  /// phone's clock back doesn't make the trial last longer.
  static DateTime get now {
    final n = DateTime.now();
    final s = _seen;
    return s != null && s.isAfter(n) ? s : n;
  }

  /// The first day without the trial.
  static DateTime get trialEnd => DateTime(start.year, start.month, start.day + trialDays);

  /// From this moment on, reminders are the short ones.
  static DateTime get fullRemindersEnd => DateTime(start.year, start.month, start.day + fullReminderDays);

  /// Everything open: every version but the trial, and the trial in its
  /// first 30 days.
  static bool get premium => !isTrial || now.isBefore(trialEnd);

  /// Reminders with their details.
  static bool get fullReminders => !isTrial || now.isBefore(fullRemindersEnd);

  /// From when on reminders are the short ones (null: never).
  static DateTime? get teaserFrom => isTrial ? fullRemindersEnd : null;

  /// The short reminders weren't turned off.
  static bool get teasersOn => _teasersOn;

  /// Days of the trial left, today counted (0 once it's over).
  static int get daysLeft {
    if (!isTrial) return 0;
    final hours = trialEnd.difference(DateUtils.dateOnly(now)).inHours;
    return hours <= 0 ? 0 : (hours / 24).round();
  }

  /// The trial version's state, at the app's start and after a restore: it
  /// began with the first use - or earlier, when older records are there (an
  /// id holds the moment it was made) or a restored backup says so. Neither
  /// a new install nor a restored backup starts it again.
  static Future<void> load() async {
    if (!isTrial) return;
    final sp = await SharedPreferences.getInstance();
    final made = recordTimes(await _allIds());
    final n = DateTime.now();
    var start = DateTime.tryParse(sp.getString(_startKey) ?? '');
    if (made.oldest != null && (start == null || made.oldest!.isBefore(start))) start = made.oldest;
    start = DateUtils.dateOnly(start ?? n);
    var seen = DateTime.tryParse(sp.getString(_seenKey) ?? '') ?? n;
    for (final t in [n, made.newest]) {
      if (t != null && t.isAfter(seen)) seen = t;
    }
    _start = start;
    _seen = seen;
    _teasersOn = sp.getBool(_teasersKey) ?? true;
    await sp.setString(_startKey, start.toIso8601String());
    await sp.setString(_seenKey, seen.toIso8601String());
  }

  /// What a backup carries of the trial (so restoring it doesn't start one
  /// again).
  static Map<String, dynamic> backupFields() => isTrial ? {'trialStart': start.toIso8601String()} : const {};

  /// After a backup was restored: its trial start and the moment it was made
  /// count too.
  static Future<void> noteRestored(Map<String, dynamic> data) async {
    if (!isTrial) return;
    final sp = await SharedPreferences.getInstance();
    final restoredStart = DateTime.tryParse('${data['trialStart'] ?? ''}');
    final current = DateTime.tryParse(sp.getString(_startKey) ?? '');
    if (restoredStart != null && (current == null || restoredStart.isBefore(current))) {
      await sp.setString(_startKey, restoredStart.toIso8601String());
    }
    final made = DateTime.tryParse('${data['exportedAt'] ?? ''}');
    final seen = DateTime.tryParse(sp.getString(_seenKey) ?? '');
    if (made != null && (seen == null || made.isAfter(seen))) await sp.setString(_seenKey, made.toIso8601String());
    await load();
  }

  static Future<void> setTeasersOn(bool on) async {
    _teasersOn = on;
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_teasersKey, on);
    NotificationService.instance.replanSoon();
  }

  /// Sets the trial's state directly (tests).
  @visibleForTesting
  static void debugSet({required DateTime start, DateTime? seen, bool teasersOn = true}) {
    _start = DateUtils.dateOnly(start);
    _seen = seen;
    _teasersOn = teasersOn;
  }

  static String _monthKey() {
    final m = calendarMonthOf(now).start;
    return '${m.year}-${m.month}-${m.day}';
  }

  /// Receipts or payslips that can still be read this month (null: no
  /// limit).
  static Future<int?> scansLeft() async {
    if (premium) return null;
    final sp = await SharedPreferences.getInstance();
    final parts = (sp.getString(_scansKey) ?? '').split('|');
    final used = parts.length == 2 && parts[0] == _monthKey() ? int.tryParse(parts[1]) ?? 0 : 0;
    return (scanQuota - used).clamp(0, scanQuota);
  }

  /// One more receipt or payslip read this month.
  static Future<void> noteScan() async {
    if (premium) return;
    final sp = await SharedPreferences.getInstance();
    final left = await scansLeft() ?? scanQuota;
    await sp.setString(_scansKey, '${_monthKey()}|${scanQuota - left + 1}');
  }

  /// The trial's own scheduled notices: a week and a day before it ends, and
  /// a week before reminders become the short ones.
  static List<PlannedReminder> notices(DateTime now) {
    if (!isTrial) return const [];
    final out = <PlannedReminder>[];
    void add(int n, DateTime day, String title, String body) {
      final when = DateTime(day.year, day.month, day.day, 10);
      if (!when.isAfter(now)) return;
      out.add(PlannedReminder(id: NotificationService.noticeIdBase + n, when: when, title: title, body: body, channel: 'app_notices'));
    }

    final end = trialEnd;
    add(1, DateTime(end.year, end.month, end.day - 7), loc('۷ روز تا پایان دوره‌ی آزمایشی'),
        loc('بعد از آن، ثبت تراکنش‌ها و امکانات اصلی رایگان می‌ماند؛ امکانات «ویژه» در نسخه‌ی کامل است.'));
    add(2, DateTime(end.year, end.month, end.day - 1), loc('فردا دوره‌ی آزمایشی تمام می‌شود'),
        loc('اطلاعات شما سر جایش می‌ماند. با نسخه‌ی کامل همه‌ی امکانات باز می‌ماند و اطلاعات با یک دکمه منتقل می‌شود.'));
    final switchDay = fullRemindersEnd;
    add(3, DateTime(switchDay.year, switchDay.month, switchDay.day - 7), loc('یادآوری‌ها از هفته‌ی آینده کوتاه می‌شوند'),
        loc('یادآوری پرداخت‌ها ادامه دارد، ولی نام و مبلغ دیگر در خود اعلان نمی‌آید (در نسخه‌ی کامل، کامل می‌ماند).'));
    return out;
  }

  static Future<List<String>> _allIds() async {
    final ids = <String>[];
    try {
      ids.addAll((await Store.loadTransactions()).map((t) => t.id));
      ids.addAll((await Store.loadCategories(raw: true)).map((c) => c.id));
      ids.addAll((await Store.loadAccounts(raw: true)).map((a) => a.id));
      ids.addAll((await Store.loadSavingsGoals()).map((g) => g.id));
      ids.addAll((await Store.loadSavingsContributions()).map((c) => c.id));
      for (final l in await Store.loadShoppingLists()) {
        ids
          ..add(l.id)
          ..addAll(l.items.map((i) => i.id));
      }
    } catch (_) {}
    return ids;
  }
}

/// When the oldest and the newest of the records with [ids] were made: an id
/// made by the app holds the moment in microseconds ("1712345678901234",
/// "bank_1712345678901234_3", "c_1712345678901234").
({DateTime? oldest, DateTime? newest}) recordTimes(Iterable<String> ids) {
  DateTime? oldest, newest;
  final earliest = DateTime(2015);
  final latest = DateTime.now().add(const Duration(days: 2));
  final pattern = RegExp(r'^(?:[a-z]+_)?(\d{16})(?:\D|$)');
  for (final id in ids) {
    final m = pattern.firstMatch(id);
    if (m == null) continue;
    final t = DateTime.fromMicrosecondsSinceEpoch(int.parse(m.group(1)!));
    if (t.isBefore(earliest) || t.isAfter(latest)) continue;
    if (oldest == null || t.isBefore(oldest)) oldest = t;
    if (newest == null || t.isAfter(newest)) newest = t;
  }
  return (oldest: oldest, newest: newest);
}

/// The menu entries that are in the full version (marked «ویژه» in the trial
/// version from the start; opening one once the trial is over shows what the
/// full version has).
const premiumMenuIndices = {22, 19, 8, 10, 9, 14, 18, 15, 16, 7, 17};

/// The small «ویژه» mark of what is in the full version (with a lock once
/// the trial is over).
class PremiumBadge extends StatelessWidget {
  const PremiumBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final color = ChartColors.of(context).warningText;
    final locked = !Entitlements.premium;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(locked ? Icons.lock_outline : Icons.workspace_premium_outlined, size: 12, color: color),
          const SizedBox(width: 3),
          Text(loc('ویژه'), style: TextStyle(fontSize: 11, height: 1.3, color: color, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

/// True when [feature] can be used; otherwise says it's in the full version
/// (with the way there) and returns false.
Future<bool> requirePremium(BuildContext context, String feature) async {
  if (Entitlements.premium) return true;
  await showPremiumSheet(context, feature);
  return false;
}

/// "[feature] is in the full version": what's free, and the way to the full
/// version.
Future<void> showPremiumSheet(BuildContext context, String feature, {String? message}) async {
  final more = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final colors = ChartColors.of(ctx);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconChip(icon: Icons.workspace_premium_outlined, color: colors.warningText, size: 36),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(locf('«{0}» در نسخه‌ی کامل است', [feature]),
                        style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                message ?? loc('دوره‌ی آزمایشی ۳۰ روزه تمام شده است. ثبت تراکنش‌ها و امکانات اصلی رایگان می‌ماند و اطلاعات شما سر جایش است.'),
                style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant, height: 1.6),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                icon: const Icon(Icons.workspace_premium_outlined),
                label: Text(loc('درباره‌ی نسخه‌ی کامل')),
                onPressed: () => Navigator.pop(ctx, true),
              ),
              const SizedBox(height: 8),
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(loc('بستن'))),
            ],
          ),
        ),
      );
    },
  );
  if (more == true && context.mounted) {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => PremiumScreen(feature: feature)));
  }
}

/// What the free and the full version have, the full version's page on
/// Bazaar and moving this version's data there.
class PremiumScreen extends StatelessWidget {
  /// The locked feature that led here.
  final String? feature;
  const PremiumScreen({this.feature, super.key});

  static List<String> get freeFeatures => [
        loc('ثبت، ویرایش و حذف تراکنش‌ها، بدون محدودیت'),
        loc('خانه: موجودی، «امن برای خرج»، پرداخت‌های ۷ روز آینده، روند هزینه و نمودار دسته‌ها'),
        loc('همه‌ی تراکنش‌ها با جستجو، و دسته‌بندی‌ها'),
        locf('{0} حساب به ارز اصلی و انتقال بین آن‌ها', [persianDigits('${Entitlements.freeAccounts}')]),
        loc('تراکنش‌های تکرارشونده و اقساط'),
        loc('لیست‌های خرید'),
        locf('خواندن رسید و فیش حقوقی: {0} بار در ماه', [persianDigits('${Entitlements.scanQuota}')]),
        loc('پشتیبان‌گیری و بازیابی دستی'),
        loc('قفل برنامه، زبان، تقویم و ظاهر'),
        loc('یادآوری پرداخت‌ها: ۶ ماه کامل، بعد از آن کوتاه (بدون نام و مبلغ)'),
      ];

  static List<String> get fullFeatures => [
        loc('پیش‌نویس‌ها و پیدا کردن تراکنش‌های تکراری'),
        loc('صفحه‌ی پرداخت‌های پیش‌رو'),
        loc('پشتیبان‌گیری خودکار'),
        loc('بارگذاری صورتحساب بانکی'),
        loc('اهداف هزینه، بودجه‌ی صفر-مبنا و هشدار نزدیک شدن به سقف'),
        loc('اهداف پس‌انداز و پیشنهاد پس‌انداز'),
        loc('گزارش‌ها، پیش‌بینی هزینه، ارزش خالص و تقویم ماه'),
        loc('خروجی اکسل'),
        loc('حساب‌های بیشتر و ارزهای دیگر'),
        loc('خواندن رسید بدون محدودیت'),
        loc('یادآوری‌های کامل (با نام و مبلغ) برای همیشه'),
      ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = ChartColors.of(context);
    final left = Entitlements.daysLeft;
    final open = Entitlements.premium;
    Widget section(String title, IconData icon, Color color, List<String> items) => Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                for (final item in items)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, size: 18, color: color),
                        const SizedBox(width: 8),
                        Expanded(child: Text(item, style: const TextStyle(height: 1.5))),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: Text(loc('نسخه‌ی کامل'))),
      bottomNavigationBar: pinnedBottomButtons(
        context,
        [
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            icon: const Icon(Icons.shopping_bag_outlined),
            label: Text(loc('دریافت نسخه‌ی کامل از بازار'), maxLines: 1, overflow: TextOverflow.ellipsis),
            onPressed: () => openFullVersionPage(context),
          ),
        ],
        above: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: const Icon(Icons.move_up_outlined),
          label: Text(loc('انتقال اطلاعات به نسخه‌ی کامل'), maxLines: 1, overflow: TextOverflow.ellipsis),
          onPressed: () => transferToFullVersion(context),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            // (Opaque: a see-through card shows its shadow through it.)
            color: open ? scheme.secondaryContainer : Color.alphaBlend(colors.warning.withValues(alpha: 0.18), scheme.surface),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  IconChip(icon: open ? Icons.hourglass_top_outlined : Icons.lock_clock_outlined, color: open ? scheme.primary : colors.warningText, size: 40),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          open ? locf('دوره‌ی آزمایشی: {0} روز مانده', [persianDigits('$left')]) : loc('دوره‌ی آزمایشی تمام شده است'),
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          open
                              ? locf('تا {0} همه‌ی امکانات باز است.', [formatDate(Entitlements.trialEnd.subtract(const Duration(days: 1)))])
                              : loc('امکانات اصلی رایگان ادامه دارد؛ موارد «ویژه» در نسخه‌ی کامل است.'),
                          style: TextStyle(color: scheme.onSurfaceVariant, height: 1.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (feature != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
              child: Text(locf('«{0}» در نسخه‌ی کامل است.', [feature!]), style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          const SizedBox(height: 8),
          section(loc('همیشه رایگان'), Icons.check_circle_outline, colors.goodText, freeFeatures),
          section(loc('در نسخه‌ی کامل، علاوه بر این‌ها'), Icons.workspace_premium_outlined, colors.warningText, fullFeatures),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(loc('انتقال اطلاعات'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text(
                    loc('نسخه‌ی کامل برنامه‌ی جداگانه‌ای در بازار است. بعد از نصب آن، «انتقال اطلاعات به نسخه‌ی کامل» را بزنید و در فهرست برنامه‌ها «مدیریت مالی شخصی» را انتخاب کنید: همه‌ی تراکنش‌ها، دسته‌بندی‌ها، حساب‌ها، اهداف و لیست‌های خرید منتقل می‌شود. بعد از اطمینان از انتقال، می‌توانید این نسخه را حذف کنید.'),
                    style: TextStyle(color: scheme.onSurfaceVariant, height: 1.6),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens the full version's page in the Bazaar app (or on its website).
Future<void> openFullVersionPage(BuildContext context) async {
  if (await AppChannel.openStorePage(kFullVersionPackage)) return;
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(loc('بازار باز نشد')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // (The full version's name on Bazaar.)
          Text(loc('در برنامه‌ی بازار، «مدیریت مالی خانواده» را جستجو کنید؛ یا این نشانی را در مرورگر باز کنید:')),
          const SizedBox(height: 8),
          const SelectableText('https://cafebazaar.ir/app/$kFullVersionPackage', textDirection: TextDirection.ltr),
        ],
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(loc('بستن')))],
    ),
  );
}

/// Hands all of this version's data to the full version (through Android's
/// share window, where the person picks it).
Future<void> transferToFullVersion(BuildContext context) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(loc('انتقال اطلاعات به نسخه‌ی کامل')),
      content: Text(
        loc('۱. اگر هنوز نصب نکرده‌اید، نسخه‌ی کامل را از بازار نصب کنید.\n۲. در پنجره‌ی بعد، «مدیریت مالی شخصی» را انتخاب کنید.\n۳. در نسخه‌ی کامل، انتقال را تأیید کنید.\n\nاطلاعات این نسخه پاک نمی‌شود.'),
        style: const TextStyle(height: 1.7),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(loc('ادامه'))),
      ],
    ),
  );
  if (go != true) return;
  try {
    final data = await Store.exportBackupData();
    data['fromTrial'] = true;
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}${Platform.pathSeparator}personal_finance_transfer.json');
    await file.writeAsString(jsonEncode(data));
    await noteBackupMade();
    await Share.shareXFiles([XFile(file.path, mimeType: 'application/json')], subject: loc('انتقال اطلاعات مدیریت مالی شخصی'));
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(locf('خطا: {0}', [e]))));
  }
}

/// The app's own bits of Android: the store page and data handed over
/// from another app. (Elsewhere - and in tests - each call quietly does
/// nothing.)
class AppChannel {
  AppChannel._();
  static const _channel = MethodChannel('personal_finance/app');

  static Future<bool> openStorePage(String package) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openStore', {'package': package}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Whether Android holds the app back in the background to save battery
  /// (reminders may then come late, or only once it is opened).
  static Future<bool> batteryRestricted() async {
    if (!NotificationService.onAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('batteryRestricted') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Asks Android to let the app run in the background.
  static Future<bool> liftBatteryRestriction() async {
    if (!NotificationService.onAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('liftBatteryRestriction') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// The app's page in Android's settings.
  static Future<bool> openAppSettings() async {
    if (!NotificationService.onAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openAppSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Who made the phone ("Xiaomi", "samsung"...).
  static Future<String> manufacturer() async {
    if (!NotificationService.onAndroid) return '';
    try {
      return await _channel.invokeMethod<String>('manufacturer') ?? '';
    } catch (_) {
      return '';
    }
  }

  /// The data another app handed over (once), if any.
  static Future<String?> takeIncoming() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('takeIncoming');
    } catch (_) {
      return null;
    }
  }

  /// [onIncoming] when data is handed over while the app is running.
  static void listen(VoidCallback onIncoming) {
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'incoming') onIncoming();
      return null;
    });
  }
}

/// Watches for backups handed over from another app (the trial version's
/// "transfer", or a backup file shared or opened from a file manager or a
/// messenger), in every Android version but the trial one.
void startIncomingBackups() {
  if (Entitlements.isTrial || !Platform.isAndroid) return;
  AppChannel.listen(() => unawaited(checkIncomingBackup()));
}

bool _checkingIncoming = false;

/// Restores a backup handed over from another app, once the person agrees.
Future<void> checkIncomingBackup() async {
  if (Entitlements.isTrial || _checkingIncoming) return;
  _checkingIncoming = true;
  try {
    final text = await AppChannel.takeIncoming();
    if (text == null || text.trim().isEmpty) return;
    await whenUnlocked();
    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    Map<String, dynamic>? data;
    try {
      final j = jsonDecode(text);
      if (j is Map<String, dynamic> && j['transactions'] is List && j['categories'] is List && j['accounts'] is List) data = j;
    } catch (_) {}
    if (data == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(loc('این فایل یک نسخه‌ی پشتیبان معتبر برنامه نیست.'))));
      return;
    }
    final fromTrial = data['fromTrial'] == true;
    final count = (data['transactions'] as List).length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(fromTrial ? loc('انتقال اطلاعات از نسخه‌ی آزمایشی') : loc('بازیابی نسخه‌ی پشتیبان')),
        content: Text(
          locf('{0} تراکنش به همراه دسته‌بندی‌ها، حساب‌ها، اهداف و لیست‌های خرید در این فایل است. همه‌ی اطلاعات فعلی این برنامه با آن جایگزین می‌شود. ادامه می‌دهید؟', [persianDigits('$count')]),
          style: const TextStyle(height: 1.6),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(fromTrial ? loc('انتقال') : loc('بازیابی'))),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await Store.restoreBackupData(data);
      rootNavigatorKey.currentState?.popUntil((r) => r.isFirst);
      homeRefresh?.call();
      messenger.showSnackBar(SnackBar(
        duration: const Duration(seconds: 6),
        content: Text(fromTrial ? loc('اطلاعات منتقل شد. حالا می‌توانید نسخه‌ی آزمایشی را حذف کنید.') : loc('بازیابی با موفقیت انجام شد.')),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(locf('خطا در بازیابی: {0}', [e]))));
    }
  } finally {
    _checkingIncoming = false;
  }
}

// ---------------------------------------------------------------------------
// Backups once the trial is over (no automatic ones): a reminder on Home.

const _lastBackupKey = 'last_backup_at';

/// A backup was made (by hand, automatically or for the move to the full
/// version).
Future<void> noteBackupMade() async {
  final sp = await SharedPreferences.getInstance();
  await sp.setString(_lastBackupKey, DateTime.now().toIso8601String());
}

/// Days since the last backup when it's time to make one: in the trial
/// version once automatic backups stopped, after 14 days (null otherwise).
Future<int?> backupOverdueDays() async {
  if (Entitlements.premium) return null;
  final sp = await SharedPreferences.getInstance();
  final at = [
    DateTime.tryParse(sp.getString(_lastBackupKey) ?? ''),
    await Store.loadLastAutoBackupAt(),
  ].whereType<DateTime>().fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
  final since = at ?? Entitlements.trialEnd;
  final days = DateUtils.dateOnly(Entitlements.now).difference(DateUtils.dateOnly(since)).inHours ~/ 24;
  return days >= 14 ? days : null;
}

// ---------------------------------------------------------------------------
// On Home.

/// The trial's line on Home: the days left (in the last week more
/// noticeable), or that it's over.
class TrialBanner extends StatelessWidget {
  const TrialBanner({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Entitlements.isTrial) return const SizedBox.shrink();
    final colors = ChartColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final left = Entitlements.daysLeft;
    final open = Entitlements.premium;
    final urgent = !open || left <= 7;
    final color = urgent ? colors.warning : scheme.primary;
    final text = open
        ? (left <= 1 ? loc('امروز آخرین روز دوره‌ی آزمایشی است') : locf('دوره‌ی آزمایشی: {0} روز مانده', [persianDigits('$left')]))
        : loc('نسخه‌ی رایگان: امکانات «ویژه» در نسخه‌ی کامل است');
    return AttentionRow(
      icon: open ? Icons.hourglass_top_outlined : Icons.workspace_premium_outlined,
      color: color,
      iconColor: urgent ? colors.warningText : scheme.primary,
      text: text,
      detail: open ? loc('همه‌ی امکانات باز است • نسخه‌ی کامل') : loc('درباره‌ی نسخه‌ی کامل و انتقال اطلاعات'),
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PremiumScreen())),
    );
  }
}

// ---------------------------------------------------------------------------
// Messages once: the trial is over; reminders become short soon / did.

const _noticesKey = 'trial_notices_shown';

/// Once each: after the trial ended; in the week before reminders become
/// the short ones; and after they did.
Future<void> showTrialNotices(BuildContext context) async {
  if (!Entitlements.isTrial) return;
  final sp = await SharedPreferences.getInstance();
  final shown = (sp.getStringList(_noticesKey) ?? const <String>[]).toSet();
  final now = Entitlements.now;
  final switchAt = Entitlements.fullRemindersEnd;
  String? key;
  if (!Entitlements.fullReminders) {
    key = 'reminders_short';
  } else if (!now.isBefore(switchAt.subtract(const Duration(days: 7)))) {
    key = 'reminders_soon';
  } else if (!Entitlements.premium) {
    key = 'trial_over';
  }
  if (key == null || shown.contains(key) || !context.mounted) return;
  await sp.setStringList(_noticesKey, [...shown, key]);
  if (!context.mounted) return;
  final (String title, String body) = switch (key) {
    'trial_over' => (
        loc('دوره‌ی آزمایشی تمام شد'),
        loc('ثبت تراکنش‌ها، خانه، جستجو، دسته‌بندی‌ها، دو حساب، تراکنش‌های تکرارشونده، لیست‌های خرید و پشتیبان‌گیری دستی همچنان رایگان است و اطلاعات شما سر جایش است. امکانات «ویژه» (گزارش‌ها، اهداف، پیش‌نویس‌ها، پشتیبان خودکار و...) در نسخه‌ی کامل است و اطلاعات با یک دکمه به آن منتقل می‌شود.'),
      ),
    'reminders_soon' => (
        loc('یادآوری‌ها به‌زودی کوتاه می‌شوند'),
        locf('از {0}، یادآوری پرداخت‌ها بدون نام و مبلغ می‌آید (روزی حداکثر یکی) و با زدن آن برنامه باز می‌شود. در نسخه‌ی کامل یادآوری‌ها کامل می‌ماند. یادآوری‌های کوتاه را در تنظیمات می‌توانید خاموش کنید.', [formatDate(switchAt)]),
      ),
    _ => (
        loc('یادآوری‌ها کوتاه شدند'),
        loc('از این به بعد یادآوری پرداخت‌ها بدون نام و مبلغ می‌آید (روزی حداکثر یکی)؛ جزئیات را در برنامه می‌بینید. در نسخه‌ی کامل یادآوری‌ها کامل است. یادآوری‌های کوتاه را در تنظیمات می‌توانید خاموش کنید.'),
      ),
  };
  final more = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body, style: const TextStyle(height: 1.7)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(loc('متوجه شدم'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(loc('نسخه‌ی کامل'))),
      ],
    ),
  );
  if (more == true && context.mounted) {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const PremiumScreen()));
  }
}

/// The trial version's switch for the short reminders (in Settings).
class TeaserSwitchTile extends StatefulWidget {
  const TeaserSwitchTile({super.key});
  @override
  State<TeaserSwitchTile> createState() => _TeaserSwitchTileState();
}

class _TeaserSwitchTileState extends State<TeaserSwitchTile> {
  @override
  Widget build(BuildContext context) {
    if (!Entitlements.isTrial) return const SizedBox.shrink();
    return SwitchListTile(
      secondary: const Icon(Icons.notifications_paused_outlined),
      title: Text(loc('یادآوری‌های کوتاه بعد از ۶ ماه')),
      subtitle: Text(
        locf('از {0}، یادآوری پرداخت‌ها بدون نام و مبلغ می‌آید (روزی حداکثر یکی). خاموش: بعد از آن هیچ یادآوری‌ای نمی‌آید.', [formatDate(Entitlements.fullRemindersEnd)]),
      ),
      value: Entitlements.teasersOn,
      onChanged: (v) async {
        await Entitlements.setTeasersOn(v);
        if (mounted) setState(() {});
      },
    );
  }
}
