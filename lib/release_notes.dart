// What's new: shown once after a Cafe Bazaar version was updated. (Bazaar
// updates the app by itself, so nobody sees what changed; the GitHub
// version shows the notes in its own update screen before updating.)
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'main.dart';

/// Raised with every Bazaar release that brings something to tell (with
/// its notes added to [releaseNoteHistory]): after updating, the notes of
/// every release not seen yet are shown once. A new install shows none.
const kReleaseNotesVersion = 10;

/// What each release brought, in short lines, the newest first.
List<(int, List<(IconData, String)>)> releaseNoteHistory() => [
      (10, [
        (Icons.currency_exchange, loc('حساب‌هایی با واحد پول دیگر (مثلاً ریال) حالا همه‌جا حساب می‌شوند: در گزارش، نمودارها، بودجه و پیش‌بینی، هر تراکنش با نرخ آخرین انتقال پیش از آن به واحد حساب اصلی تبدیل می‌شود.')),
        (Icons.swap_horiz, loc('در فهرست تراکنش‌ها زیر مبلغ ارزی، معادلش به واحد حساب اصلی هم هست. در جزئیات تراکنش، نرخ و انتقالی که از آن آمده دیده می‌شود و با زدن نرخ، همان انتقال باز می‌شود.')),
      ]),
      (9, [
        (Icons.assignment_return_outlined, loc('مرجوع کردن کالا: در جزئیات هر خرید، کنار هر کالا دکمه‌ی «مرجوع کردن» هست. مبلغش با یک تراکنش «بازگشت وجه» به همان حساب برمی‌گردد و کالا در خرید «مرجوع شده» علامت می‌خورد.')),
      ]),
      (8, [
        (Icons.zoom_in, loc('برش تصویر رسید: ذره‌بین گوشه‌ها همیشه کامل دیده می‌شود (گوشه‌های بالا هم) و خودِ لبه‌ی رسید را نشان می‌دهد.')),
      ]),
      (7, [
        (Icons.menu_book_outlined, loc('راهنمای کامل صفحه‌ها: در صفحه‌هایی که نمودار و نوار دارند (خانه، بودجه، پس‌انداز، گزارش، پرداخت‌های پیش‌رو، تقویم ماه، پیش‌بینی هزینه و ارزش خالص)، دکمه‌ی «i» کنار عنوان توضیح می‌دهد هر بخش چه نشان می‌دهد و چطور خوانده می‌شود.')),
        (Icons.error_outline, loc('اگر فیلد ضروری‌ای خالی بماند (مثلاً مبلغ هدف پس‌انداز)، با زدن «ذخیره» زیر همان فیلد پیغام می‌آید و پنجره بسته نمی‌شود.')),
        (Icons.repeat, loc('تراکنش‌های تکرارشونده در دو زبانه: «جاری» و «پایان‌یافته».')),
      ]),
      (6, [
        (Icons.menu_open, loc('منوی برنامه مرتب شد: گزینه‌ها در گروه‌های «تراکنش‌ها»، «برنامه‌ریزی و بودجه»، «تحلیل» و «حساب‌ها و داده‌ها» هستند و هر گروه با یک ضربه باز و بسته می‌شود.')),
        (Icons.tab_outlined, loc('صفحه‌های هم‌خانواده یکی شدند و با زبانه از هم جدا می‌شوند: «پرداخت‌های پیش‌رو» با تقویم ماه، «بودجه‌ی ماهانه» با بودجه‌بندی صفر-پایه، و «پس‌انداز» با پیشنهاد پس‌انداز. پیش‌نویس‌ها و تکراری‌ها هم یک گزینه شدند.')),
        (Icons.date_range_outlined, loc('فهرست تراکنش‌ها از صفحه‌ی اصلی به «همه‌ی تراکنش‌ها» رفت؛ آن‌جا با یک ضربه تراکنش‌های این ماه، ماه قبل، ۳ ماه اخیر، امسال، یا هر ماه و بازه‌ی دلخواه را ببینید.')),
        (Icons.rule_folder_outlined, loc('تراکنش‌هایی که با حذف یک دسته‌بندی جابه‌جا شده‌اند، حالا در صفحه‌ی «دسته‌بندی‌ها» هستند.')),
      ]),
      (5, [
        (Icons.notifications_active_outlined, loc('یادآوری‌ها سر وقت می‌رسند، حتی اگر برنامه بسته باشد یا چند روز باز نشده باشد.')),
        (Icons.battery_charging_full_outlined, loc('در «تنظیمات › اعلان‌ها و یادآوری‌ها» ببینید چیزی جلوی یادآوری‌ها را نگرفته باشد، محدودیت باتری را بردارید و یک اعلان آزمایشی بفرستید.')),
      ]),
      (4, [
        (Icons.account_tree_outlined, loc('گزارش با فیلتر یک دسته: هزینه‌ها به تفکیک زیردسته‌های همان دسته نشان داده می‌شود.')),
        (Icons.unfold_more, loc('فیلتر دسته‌بندی در گزارش و «همه‌ی تراکنش‌ها»: زیردسته‌های هر دسته‌ی اصلی با فلش کنارش باز و بسته می‌شوند و خود دسته‌ی اصلی هم با یک ضربه انتخاب می‌شود.')),
      ]),
      (3, [
        (Icons.hub_outlined, loc('خواندن رسید با Claude: اگر از سرویس واسطی استفاده می‌کنید که رابط Anthropic را ارائه می‌کند، آدرس آن را در تنظیمات هوش مصنوعی وارد کنید.')),
      ]),
      (2, [
        (Icons.date_range_outlined, loc('گزارش هر ماه، هر فصل، هر سال یا هر بازه‌ی دلخواه: با دکمه‌های کنار نام دوره، یا با زدن نام آن و انتخاب از فهرست.')),
        (Icons.bar_chart_outlined, loc('نمودار درآمد و هزینه‌ی ۶ ماه در صفحه‌ی گزارش؛ با دکمه‌ها ماه‌های قبل و بعد را ببینید و با زدن هر ماه، گزارش همان ماه را.')),
      ]),
      (1, [
        (Icons.notifications_active_outlined, loc('یادآوری‌ها مطمئن‌تر شدند: بعد از هر تغییر، بازیابی پشتیبان یا ورود اطلاعات، فوراً دوباره تنظیم می‌شوند، و برای هر قسط تا ۵ یادآوری بعدی از پیش آماده است.')),
        (Icons.tune_outlined, loc('هر نوع اعلان (یادآوری اقساط، مهلت مرجوعی، هزینه‌ی غیرعادی، اهداف هزینه) جدا در تنظیمات اندروید قابل خاموش کردن است.')),
        (Icons.backup_outlined, loc('پشتیبان حالا اهداف هزینه، اهداف پس‌انداز، واریزها، لیست‌های خرید و نرخ ارزها را هم دارد.')),
        (Icons.move_down_outlined, loc('دریافت اطلاعات از نسخه‌ی آزمایشی، یا باز کردن فایل پشتیبان مستقیماً از تلگرام و مدیر فایل.')),
        (Icons.event_repeat_outlined, loc('با روشن کردن یادآوری اقساط، «۱ روز قبل از هر قسط» از پیش انتخاب می‌شود.')),
      ]),
    ];

/// The notes of every release after the one numbered [seen], newest first.
List<(IconData, String)> releaseNotesSince(int seen) => [
      for (final (version, notes) in releaseNoteHistory())
        if (version > seen) ...notes,
    ];

/// Whether the app had been used before this start (decided at the start,
/// before anything is written on a new install; unknown counts as a new
/// install, which shows no notes).
bool usedBeforeThisStart = false;

const _seenKey = 'release_notes_seen';

/// Shows [releaseNotes] once after a Bazaar version was updated to a release
/// with new notes.
Future<void> maybeShowReleaseNotes(BuildContext context) async {
  if (!kBazaar) return;
  final sp = await SharedPreferences.getInstance();
  final seen = sp.getInt(_seenKey);
  await sp.setInt(_seenKey, kReleaseNotesVersion);
  // A new install: nothing has changed for this person.
  if (seen == null && !usedBeforeThisStart) return;
  if ((seen ?? 0) >= kReleaseNotesVersion || !context.mounted) return;
  await Navigator.push(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => ReleaseNotesScreen(since: seen ?? 0)));
}

class ReleaseNotesScreen extends StatelessWidget {
  /// The notes of the releases after this one are shown.
  final int since;
  const ReleaseNotesScreen({this.since = kReleaseNotesVersion - 1, super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(loc('تازه‌های این نسخه'))),
      bottomNavigationBar: pinnedBottomButtons(context, [
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: () => Navigator.pop(context),
          child: Text(loc('متوجه شدم')),
        ),
      ]),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              IconChip(icon: Icons.new_releases_outlined, color: scheme.primary, size: 44),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(loc('برنامه به‌روز شد'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                    if (kBazaarBuild > 0)
                      Text(locf('نسخه‌ی {0}', [ltr(persianDigits('1.0.$kBazaarBuild'))]), style: TextStyle(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          for (final (icon, text) in releaseNotesSince(since))
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: scheme.primary),
                    const SizedBox(width: 12),
                    Expanded(child: Text(text, style: const TextStyle(height: 1.6))),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
