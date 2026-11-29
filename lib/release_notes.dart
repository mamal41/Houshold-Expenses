// What's new: shown once after a Cafe Bazaar version was updated. (Bazaar
// updates the app by itself, so nobody sees what changed; the GitHub
// version shows the notes in its own update screen before updating.)
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'main.dart';

/// Raised with every Bazaar release that brings something to tell (and
/// [releaseNotes] rewritten): the notes are shown once after updating to a
/// version with a higher number. A new install shows none.
const kReleaseNotesVersion = 1;

/// What the release numbered [kReleaseNotesVersion] brings, in short lines.
List<(IconData, String)> releaseNotes() => [
      (Icons.notifications_active_outlined, loc('یادآوری‌ها مطمئن‌تر شدند: بعد از هر تغییر، بازیابی پشتیبان یا ورود اطلاعات، فوراً دوباره تنظیم می‌شوند، و برای هر قسط تا ۵ یادآوری بعدی از پیش آماده است.')),
      (Icons.tune_outlined, loc('هر نوع اعلان (یادآوری اقساط، مهلت مرجوعی، هزینه‌ی غیرعادی، اهداف هزینه) جدا در تنظیمات اندروید قابل خاموش کردن است.')),
      (Icons.backup_outlined, loc('پشتیبان حالا اهداف هزینه، اهداف پس‌انداز، واریزها، لیست‌های خرید و نرخ ارزها را هم دارد.')),
      (Icons.move_down_outlined, loc('دریافت اطلاعات از نسخه‌ی آزمایشی، یا باز کردن فایل پشتیبان مستقیماً از تلگرام و مدیر فایل.')),
      (Icons.event_repeat_outlined, loc('با روشن کردن یادآوری اقساط، «۱ روز قبل از هر قسط» از پیش انتخاب می‌شود.')),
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
  await Navigator.push(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => const ReleaseNotesScreen()));
}

class ReleaseNotesScreen extends StatelessWidget {
  const ReleaseNotesScreen({super.key});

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
          for (final (icon, text) in releaseNotes())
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
