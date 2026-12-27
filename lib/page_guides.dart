// Guides of the pages that show money as pictures (bars, charts, rings,
// colors): the (i) beside the page's title opens one, explaining each part
// of the page - what it shows and how to read it - in plain words, with a
// small drawing where that helps.
import 'package:flutter/material.dart';

import 'main.dart';

/// One part of a page's guide.
class GuideSection {
  const GuideSection(this.icon, this.title, this.text, {this.example});
  final IconData icon;
  final String title;
  final String text;

  /// A small drawing of what is explained (a bar, the colors...).
  final Widget? example;
}

/// The (i) beside a page's title: the page's guide.
Widget guideButton(BuildContext context, String title, List<GuideSection> Function() sections) => IconButton(
      icon: const Icon(Icons.info_outline),
      tooltip: loc('راهنمای این صفحه'),
      onPressed: () => showPageGuide(context, title, sections()),
    );

Future<void> showPageGuide(BuildContext context, String title, List<GuideSection> sections) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.9,
        minChildSize: 0.4,
        maxChildSize: 1,
        builder: (ctx, scroll) {
          final scheme = Theme.of(ctx).colorScheme;
          return ListView(
            controller: scroll,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              Row(
                children: [
                  Icon(Icons.menu_book_outlined, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      locf('راهنمای «{0}»', [title]),
                      style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              for (final s in sections) ...[_GuideCard(s), const SizedBox(height: 10)],
              const SizedBox(height: 6),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                onPressed: () => Navigator.pop(ctx),
                child: Text(loc('متوجه شدم')),
              ),
            ],
          );
        },
      ),
    );

class _GuideCard extends StatelessWidget {
  const _GuideCard(this.section);
  final GuideSection section;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = ChartColors.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconChip(icon: section.icon, color: colors.accent, size: 32),
                const SizedBox(width: 10),
                Expanded(child: Text(section.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
              ],
            ),
            const SizedBox(height: 8),
            Text(section.text, style: TextStyle(fontSize: 13.5, height: 1.75, color: scheme.onSurface)),
            if (section.example != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: section.example,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ---- Small drawings ----

/// A bar with its caption above it.
Widget _barExample(String caption, double fraction, Color color, {double? marker}) => Builder(
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(caption, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          MeterBar(fraction: fraction, color: color, marker: marker, height: 10),
        ],
      ),
    );

Widget _rows(List<Widget> rows) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rows.length; i++) ...[if (i > 0) const SizedBox(height: 12), rows[i]],
      ],
    );

/// The line of today on the budget's bars: behind it and past it.
Widget _todayLineExample() => Builder(builder: (context) {
      final colors = ChartColors.of(context);
      return _rows([
        _barExample(loc('رنگ هنوز به خط نرسیده: آهسته‌تر از گذشت ماه (خوب)'), 0.15, colors.good, marker: 0.23),
        _barExample(loc('رنگ از خط جلو زده: تندتر از گذشت ماه'), 0.6, colors.good, marker: 0.23),
      ]);
    });

/// The three colors of a spend against its limit.
Widget _limitColorsExample() => Builder(builder: (context) {
      final colors = ChartColors.of(context);
      return Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          StatusChip(color: colors.good, text: loc('کمتر از ۸۰٪: در محدوده')),
          StatusChip(color: colors.warning, text: loc('۸۰ تا ۱۰۰٪: نزدیک سقف')),
          StatusChip(color: colors.bad, text: loc('۱۰۰٪ و بیشتر: رد شده')),
        ],
      );
    });

// ---- The guides ----

List<GuideSection> homeGuide() => [
      GuideSection(
        Icons.account_balance_wallet_outlined,
        loc('موجودی کل'),
        loc('جمع موجودی همه‌ی حساب‌ها تا امروز. اگر بالای صفحه از «حساب» یک حساب را انتخاب کنید، همه‌ی اعداد این صفحه فقط مال همان حساب می‌شود. حساب‌هایی که واحد پول دیگری دارند با نرخ آخرین انتقال بین آن‌ها و حساب اصلی به واحد حساب اصلی تبدیل شده‌اند؛ نرخ زیر همین عدد آمده و با زدن آن، همان انتقال باز می‌شود.'),
      ),
      GuideSection(
        Icons.shield_outlined,
        loc('امن برای خرج تا آخر ماه'),
        loc('موجودی امروز منهای همه‌ی هزینه‌هایی که تا آخر ماه در پیش است: قسط‌ها، پرداخت‌های تکرارشونده و تراکنش‌هایی که با تاریخ آینده ثبت کرده‌اید. یعنی چقدر را واقعاً می‌توانید آزادانه خرج کنید. اگر پرداخت‌های پیش رو از موجودی بیشتر باشد، با رنگ قرمز هشدار می‌دهد. با «جزئیات» فهرست همان پرداخت‌ها را ببینید.'),
      ),
      GuideSection(
        Icons.calendar_today_outlined,
        loc('این ماه'),
        loc('درآمد و هزینه‌ی این ماه تا امروز. انتقال پول بین حساب‌های خودتان نه درآمد حساب می‌شود نه هزینه.'),
      ),
      GuideSection(
        Icons.notification_important_outlined,
        loc('ردیف‌های یادآوری'),
        loc('چیزهایی که به بررسی نیاز دارند، مثل تراکنش‌هایی که احتمالاً دو بار ثبت شده‌اند یا کالاهایی که مهلت مرجوعی‌شان نزدیک است. با زدن هر ردیف به همان صفحه می‌روید. آیکون بالای صفحه هم پیش‌نویس‌ها را باز می‌کند و عدد رویش تعداد پیش‌نویس‌هایی است که منتظر تأیید هستند.'),
      ),
      GuideSection(
        Icons.dashboard_outlined,
        loc('کارت‌ها'),
        loc('«پرداخت‌های ۷ روز آینده»: جمع و تعداد پرداخت‌های هفته‌ی پیش رو. «بودجه‌ی این ماه»: چقدر از سقف دسته‌ها مانده؛ خط عمودی روی نوارش جای امروز در ماه است، مثل صفحه‌ی بودجه. «اهداف پس‌انداز»: چند درصد از مبلغ همه‌ی اهداف پس‌انداز شده. «روند خرج این ماه»: خرج این ماه در مقایسه با همین تعداد روز از ماه قبل، و میانگین خرج روزانه. با زدن هر کارت، صفحه‌اش باز می‌شود.'),
      ),
      GuideSection(
        Icons.pie_chart_outline,
        loc('هزینه‌ها بر اساس دسته‌بندی'),
        loc('سهم هر دسته از هزینه‌های این ماه. دسته‌ای را که زیردسته دارد بزنید تا تفکیک زیردسته‌هایش را ببینید، و با «بازگشت» برگردید.'),
      ),
      GuideSection(
        Icons.bar_chart,
        loc('روند ۶ ماه اخیر'),
        loc('درآمد و هزینه‌ی هر کدام از ۶ ماه اخیر کنار هم، تا ببینید در ماه‌های اخیر چطور تغییر کرده‌اند.'),
      ),
      GuideSection(
        Icons.add_circle_outline,
        loc('ثبت و دیدن تراکنش‌ها'),
        loc('با «تراکنش جدید» یک تراکنش را دستی ثبت کنید و با «خواندن رسید» از روی عکس رسید یا فیش. فهرست همه‌ی تراکنش‌ها در منو، گروه «تراکنش‌ها» است.'),
      ),
    ];

List<GuideSection> budgetCapsGuide() => [
      GuideSection(
        Icons.flag_outlined,
        loc('این صفحه چیست؟'),
        loc('برای هر دسته‌ی هزینه یک سقف ماهانه می‌گذارید و برنامه خرجِ این ماهِ آن دسته را (با همه‌ی زیردسته‌هایش) با سقفش مقایسه می‌کند. ماه طبق تقویمی است که در تنظیمات انتخاب کرده‌اید.'),
      ),
      GuideSection(
        Icons.summarize_outlined,
        loc('کارت بالا'),
        loc('جمع خرجِ همه‌ی دسته‌هایی که سقف دارند، در برابر جمع سقف‌هایشان، با یک نوار برای همه. «روز ۷ از ۳۱» یعنی چند روز از ماه گذشته است. برچسب‌های زیر نوار می‌گویند چند دسته در محدوده‌اند، چند دسته نزدیک سقف‌اند و چند دسته از سقف رد شده‌اند.'),
      ),
      GuideSection(
        Icons.linear_scale,
        loc('نوار هر دسته'),
        loc('طول رنگیِ نوار نشان می‌دهد چند درصد از سقف آن دسته خرج شده؛ نوار پر یعنی کل سقف خرج شده. زیر نوار نوشته شده چقدر از سقف خرج شده و چقدر مانده، یا چقدر بیشتر از سقف خرج شده است.'),
        example: Builder(builder: (context) => _barExample(loc('۶۰٪ از سقف خرج شده'), 0.6, ChartColors.of(context).good)),
      ),
      GuideSection(
        Icons.today_outlined,
        loc('خط عمودی روی نوارها'),
        loc('جای امروز در ماه را نشان می‌دهد. مثلاً روز ۷ از ۳۱ یعنی حدود ۲۳٪ از ماه گذشته، پس خط روی ۲۳٪ همه‌ی نوارهاست. چون تاریخ امروز برای همه‌ی دسته‌ها یکی است، خط روی همه‌ی نوارها در یک جاست.\n\nاگر رنگ نوار هنوز به خط نرسیده، آن دسته را آهسته‌تر از گذشت ماه خرج کرده‌اید و اوضاع خوب است. اگر از خط جلو زده، خرج آن دسته از روند ماه جلو افتاده.\n\nبرای هزینه‌هایی که یک‌جا اول ماه پرداخت می‌شوند (مثل اجاره، قسط و قبض)، جلو بودن از خط در اوایل ماه طبیعی است؛ این خط بیشتر برای خرج‌های روزمره مثل خوراک و رفت‌وآمد به کار می‌آید.'),
        example: _todayLineExample(),
      ),
      GuideSection(
        Icons.palette_outlined,
        loc('رنگ‌ها'),
        loc('رنگ هر نوار فقط به درصدِ خرج‌شده از سقف بستگی دارد، نه به خط امروز: سبز یعنی کمتر از ۸۰٪ سقف خرج شده، نارنجی یعنی ۸۰ تا ۱۰۰٪، و قرمز یعنی سقف پر شده یا از آن رد شده‌اید.'),
        example: _limitColorsExample(),
      ),
      GuideSection(
        Icons.notifications_outlined,
        loc('هشدارها'),
        loc('وقتی خرج یک دسته به ۸۰٪ سقفش برسد، وقتی سقف پر شود و وقتی بیش از ۵٪ از سقف رد شود، یک اعلان می‌آید؛ هر کدام فقط یک بار در ماه.'),
      ),
      GuideSection(
        Icons.edit_outlined,
        loc('گذاشتن و تغییر سقف'),
        loc('روی هر دسته بزنید تا سقفش را عوض یا حذف کنید. دسته‌هایی که سقف ندارند، با خرج این ماهشان، در فهرست «بدون هدف» هستند؛ با «هدف» برایشان سقف بگذارید. همین مبلغ‌ها در زبانه‌ی «تقسیم درآمد (صفر-پایه)» هم به کار می‌روند.'),
      ),
      GuideSection(
        Icons.currency_exchange,
        loc('چند واحد پول'),
        loc('سقف‌ها به واحد پولِ حساب اصلی هستند. خرجِ حساب‌هایی با واحد پول دیگر با نرخ آخرین انتقال پیش از آن خرج (بین آن واحد پول و حساب اصلی) تبدیل و حساب می‌شود.'),
      ),
    ];

List<GuideSection> zeroBasedGuide() => [
      GuideSection(
        Icons.pie_chart_outline,
        loc('بودجه‌بندی صفر-پایه چیست؟'),
        loc('یعنی از اول ماه برای همه‌ی درآمدتان برنامه بریزید: هر مبلغ را به یک دسته بدهید (خرج، قسط یا پس‌انداز)، تا جمع تخصیص‌ها با درآمد برابر شود و چیزی بی‌برنامه نماند.'),
      ),
      GuideSection(
        Icons.payments_outlined,
        loc('درآمد این ماه'),
        loc('جمع درآمدهای ثبت‌شده‌ی این ماه (انتقال بین حساب‌ها حساب نمی‌شود). تا وقتی برای این ماه درآمدی ثبت نکرده‌اید، میانگین درآمد ۳ ماه قبل به‌عنوان برآورد نشان داده می‌شود.'),
      ),
      GuideSection(
        Icons.view_week_outlined,
        loc('نوار تقسیم'),
        loc('بخش رنگی نوار مبلغی است که به دسته‌ها تخصیص داده‌اید و بخش خاکستری، مانده برای تخصیص. اگر بیش از درآمد تخصیص داده باشید، بخش رنگی قرمز می‌شود.'),
        example: Builder(builder: (context) {
          final colors = ChartColors.of(context);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(loc('۷۰٪ تخصیص یافته، ۳۰٪ مانده'), style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              const SizedBox(height: 6),
              ShareBar(parts: [(value: 70, color: colors.accent), (value: 30, color: colors.track)]),
            ],
          );
        }),
      ),
      GuideSection(
        Icons.task_alt,
        loc('کادر وضعیت'),
        loc('سبز: همه‌ی درآمد تخصیص یافته. نارنجی: هنوز مبلغی بی‌برنامه مانده (مقدارش نوشته شده). قرمز: بیش از درآمد تخصیص داده‌اید.'),
      ),
      GuideSection(
        Icons.list_alt,
        loc('تخصیص‌ها و خرج این ماه'),
        loc('برای هر دسته، مبلغی که برایش گذاشته‌اید و خرجی که تا امروز داشته. نوارها، رنگ‌ها و خط عمودیِ امروز همان معنیِ زبانه‌ی «سقف هر دسته» را دارند.'),
        example: _todayLineExample(),
      ),
      GuideSection(
        Icons.sync_alt,
        loc('یک مبلغ، دو نما'),
        loc('مبلغ تخصیص هر دسته همان سقفِ آن در زبانه‌ی «سقف هر دسته» است؛ تغییر یکی، دیگری را هم عوض می‌کند. روی هر دسته بزنید تا مبلغش را عوض کنید؛ «صفر کن» تخصیص را برمی‌دارد.'),
      ),
    ];

List<GuideSection> savingsGoalsGuide() => [
      GuideSection(
        Icons.savings_outlined,
        loc('این صفحه چیست؟'),
        loc('برای هر هدف (مثلاً سفر یا خرید ماشین) یک مبلغ و اگر بخواهید یک تاریخ می‌گذارید، و هر بار که برایش پس‌انداز کردید یک واریز ثبت می‌کنید. این اهداف مستقل از حساب‌ها هستند: پولی جابه‌جا نمی‌شود، فقط پیشرفتتان دنبال می‌شود.'),
      ),
      GuideSection(
        Icons.summarize_outlined,
        loc('کارت «همه‌ی اهداف»'),
        loc('جمع پس‌اندازِ همه‌ی اهداف در برابر جمع مبلغ‌هایشان (پس‌اندازِ هر هدف حداکثر تا مبلغ خودش حساب می‌شود)، و اینکه چند هدف به مقصد رسیده‌اند.'),
      ),
      GuideSection(
        Icons.donut_large,
        loc('دایره‌ی هر هدف'),
        loc('چند درصد از مبلغ هدف پس‌انداز شده؛ دایره‌ی کامل یعنی به هدف رسیده‌اید.'),
        example: Builder(builder: (context) {
          final colors = ChartColors.of(context);
          return Row(
            children: [
              SizedBox(
                width: 52,
                height: 52,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox.expand(
                      child: CircularProgressIndicator(value: 0.4, strokeWidth: 6, strokeCap: StrokeCap.round, backgroundColor: colors.track, color: colors.accent),
                    ),
                    Text(ltr(persianDigits('40%')), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(loc('۴۰٪ از مبلغ هدف پس‌انداز شده'), style: const TextStyle(fontSize: 12.5))),
            ],
          );
        }),
      ),
      GuideSection(
        Icons.tips_and_updates_outlined,
        loc('کادر رنگی زیر هر هدف'),
        loc('آبی: توضیح، مثلاً اینکه با روند فعلی حدوداً چند ماه دیگر به هدف می‌رسید. سبز: به هدف رسیده‌اید، یا روند فعلی برای رسیدن تا تاریخ هدف کافی است. نارنجی: با روند فعلی تا تاریخ هدف نمی‌رسید؛ مبلغ ماهانه‌ای که لازم است نوشته شده. قرمز: تاریخ هدف گذشته است.\n\n«روند» میانگینِ ماهانه‌ی واریزهای همان هدف است، از اولین واریز تا امروز.'),
      ),
      GuideSection(
        Icons.touch_app_outlined,
        loc('دکمه‌ها'),
        loc('«واریز»: ثبت مبلغی که کنار گذاشته‌اید. «تاریخچه»: دیدن و حذف واریزهای قبلی. مداد: ویرایش یا حذف هدف. «… مانده»: مبلغی که تا هدف باقی است. «هدف جدید»: ساختن هدف؛ نام و مبلغ آن را باید وارد کنید.'),
      ),
    ];

List<GuideSection> savingsSuggestionGuide() => [
      GuideSection(
        Icons.calculate_outlined,
        loc('اعداد بالا'),
        loc('میانگین درآمد و هزینه‌ی ماهانه در ۳ ماه اخیر، و «مازاد قابل پس‌انداز»: درآمد منهای هزینه، یعنی مبلغی که به‌طور میانگین هر ماه می‌شود کنار گذاشت.'),
      ),
      GuideSection(
        Icons.percent,
        loc('نرخ پس‌انداز'),
        loc('چند درصد از درآمدتان مازاد مانده است؛ نوار پر یعنی همه‌ی درآمد. سبز یعنی ۲۰٪ یا بیشتر (خوب)، نارنجی یعنی کمتر از ۲۰٪، و قرمز یعنی چیزی نمانده یا هزینه از درآمد بیشتر بوده است.'),
        example: Builder(builder: (context) => _barExample(loc('نرخ پس‌انداز ۲۵٪'), 0.25, ChartColors.of(context).good)),
      ),
      GuideSection(
        Icons.call_split,
        loc('یک نقطه‌ی شروع ساده'),
        loc('پیشنهادی رایج برای تقسیم مازاد: حدود نیمی برای اهداف نزدیک‌مدت (همان اهداف پس‌اندازتان) و بقیه، ماهانه و خودکار، برای سرمایه‌گذاری بلندمدت.'),
      ),
      GuideSection(
        Icons.warning_amber_rounded,
        loc('اگر هزینه از درآمد بیشتر است'),
        loc('وقتی در ۳ ماه اخیر هزینه‌ها از درآمد بیشتر بوده، پیشنهاد می‌شود اول هزینه‌ها را کم یا درآمد را زیاد کنید.'),
      ),
      GuideSection(
        Icons.auto_awesome_outlined,
        loc('پیشنهاد هوشمند'),
        loc('با سرویس هوش مصنوعی‌ای که در «تنظیمات › هوش مصنوعی» انتخاب کرده‌اید، یک یادداشت کوتاه بر اساس همین اعداد و اهداف پس‌اندازتان نوشته می‌شود.'),
      ),
      GuideSection(
        Icons.info_outline,
        loc('توجه'),
        loc('این صفحه آموزشی و کلی است و جای مشاوره‌ی مالی رسمی را نمی‌گیرد.'),
      ),
    ];

List<GuideSection> reportsGuide() => [
      GuideSection(
        Icons.date_range_outlined,
        loc('دوره‌ی گزارش'),
        loc('با «ماه، فصل، سال، دلخواه» نوع دوره را انتخاب کنید. با فلش‌های دو طرفِ نام دوره به دوره‌ی قبل یا بعد بروید، یا روی نام دوره بزنید و از فهرست انتخاب کنید؛ «دلخواه» هر بازه‌ای از روزهاست. دوره‌ی جاری تا امروز حساب می‌شود.'),
      ),
      GuideSection(
        Icons.filter_alt_outlined,
        loc('فیلترها'),
        loc('گزارش را به یک دسته (با زیردسته‌هایش)، یک حساب، یا فقط درآمد یا فقط هزینه محدود کنید. انتقال پول بین حساب‌های خودتان نه درآمد حساب می‌شود نه هزینه، مگر اینکه خود دسته‌ی انتقال را انتخاب کنید.'),
      ),
      GuideSection(
        Icons.summarize_outlined,
        loc('خلاصه'),
        loc('درآمد، هزینه و خالص (درآمد منهای هزینه) دوره. زیر هر عدد، تغییرش نسبت به دوره‌ی قبل آمده: فلش رو به بالا یعنی بیشتر شده و رو به پایین یعنی کمتر. سبز یعنی تغییر خوب (درآمد بیشتر یا هزینه‌ی کمتر) و قرمز یعنی تغییر بد. دوره‌ای که هنوز تمام نشده، با همان تعداد روزِ اولِ دوره‌ی قبل مقایسه می‌شود. با زدن هر عدد، تراکنش‌هایش را ببینید.'),
      ),
      GuideSection(
        Icons.bar_chart,
        loc('نمودار درآمد و هزینه‌ی هر ماه'),
        loc('ستون سبز درآمد و ستون قرمز هزینه‌ی هر ماه است، ۶ ماه در هر نما. ماه‌های داخل دوره‌ی گزارش پررنگ و با زمینه‌ی روشن نشان داده می‌شوند. با فلش‌ها ماه‌های قبل و بعد را ببینید و با زدن هر ماه، گزارش همان ماه را.'),
      ),
      GuideSection(
        Icons.view_agenda_outlined,
        loc('هزینه‌ها به تفکیک'),
        loc('نوار رنگی بالا سهم هر دسته از کل هزینه‌هاست (دسته‌های کوچک‌تر با هم، به رنگ خاکستری). در هر ردیف: مبلغ، درصد آن از کل هزینه‌ها، و نواری که آن را با بزرگ‌ترین دسته مقایسه می‌کند. با «فروشگاه» همین تفکیک برای فروشگاه‌ها نشان داده می‌شود. اگر یک دسته را در فیلتر انتخاب کرده باشید، تفکیک به زیردسته‌های آن است. با زدن هر ردیف، تراکنش‌هایش را ببینید.'),
        example: Builder(builder: (context) {
          final colors = ChartColors.of(context);
          return ShareBar(parts: [
            (value: 45, color: colors.slot(0)),
            (value: 25, color: colors.slot(1)),
            (value: 15, color: colors.slot(2)),
            (value: 15, color: colors.other),
          ]);
        }),
      ),
      GuideSection(
        Icons.currency_exchange,
        loc('چند واحد پول'),
        loc('اعداد به واحد حساب اصلی‌اند: تراکنش‌های حساب‌هایی با واحد پول دیگر، هر کدام با نرخ آخرین انتقال پیش از تاریخ خودش (بین آن واحد پول و حساب اصلی) تبدیل و جمع می‌شوند. اگر یک حساب را در فیلتر انتخاب کنید، اعداد به واحد پول همان حساب‌اند. در فهرست تراکنش‌ها، زیر مبلغ هر تراکنش ارزی معادلش به واحد حساب اصلی هم آمده است.'),
      ),
    ];

List<GuideSection> upcomingGuide() => [
      GuideSection(
        Icons.upcoming_outlined,
        loc('این صفحه چیست؟'),
        loc('پرداخت‌هایی که پیش رو دارید: قسط‌ها و پرداخت‌های تکرارشونده، و تراکنش‌هایی که با تاریخ آینده ثبت کرده‌اید.'),
      ),
      GuideSection(
        Icons.date_range_outlined,
        loc('بازه‌ی زمانی'),
        loc('«تا آخر این ماه» (از امروز)، «ماه بعد» (کل ماه بعد) یا هر ماه دلخواه. جمع هزینه‌های پیش‌رو در همان بازه بالای فهرست نوشته شده است.'),
      ),
      GuideSection(
        Icons.list,
        loc('هر ردیف'),
        loc('تاریخ پرداخت و چند روز به آن مانده، مبلغ، و برای اقساط شماره‌ی قسط (مثلاً «آخرین قسط ۱۲ از ۱۲»). با زدن هر ردیف، تراکنشش را ببینید.'),
      ),
      GuideSection(
        Icons.bar_chart,
        loc('نمودار'),
        loc('با دکمه‌ی نمودار بالای صفحه نشان داده یا پنهان می‌شود. هر ستون، کل پرداخت‌های تکرارشونده و آینده‌ی یک ماه است (برای ماه جاری کل ماه، حتی آن‌هایی که پرداخت شده‌اند)؛ با فلش‌ها ماه‌های قبل و بعد را ببینید.'),
      ),
      GuideSection(
        Icons.account_balance_wallet_outlined,
        loc('حساب'),
        loc('اگر چند حساب دارید، فقط پرداخت‌های یک حساب را ببینید.'),
      ),
      GuideSection(
        Icons.calendar_month_outlined,
        loc('زبانه‌ی «تقویم ماه»'),
        loc('همین ماه را روز به روز نشان می‌دهد، با درآمدها، هزینه‌ها و پرداخت‌های تکرارشونده‌ی هر روز.'),
      ),
    ];

List<GuideSection> monthCalendarGuide() => [
      GuideSection(
        Icons.grid_view,
        loc('خانه‌های تقویم'),
        loc('هر خانه یک روز است: درآمد آن روز با + و هزینه‌اش با −. هرچه رنگ خانه پررنگ‌تر باشد، هزینه‌ی آن روز بیشتر بوده. روزهای آینده کم‌رنگ‌اند چون هنوز سررسید نشده‌اند، و امروز مشخص شده است.'),
      ),
      GuideSection(
        Icons.repeat,
        loc('پرداخت‌های تکرارشونده'),
        loc('قسط‌ها و پرداخت‌های تکرارشونده در روز سررسیدشان آمده‌اند؛ «سررسید شده» یعنی موعدش رسیده و «سررسیدنشده» یعنی هنوز در راه است.'),
      ),
      GuideSection(
        Icons.summarize_outlined,
        loc('جمع‌ها'),
        loc('درآمد، هزینه و خالصِ این ماه تا امروز.'),
      ),
      GuideSection(
        Icons.touch_app_outlined,
        loc('یک روز'),
        loc('روی هر روز بزنید تا تراکنش‌هایش را ببینید.'),
      ),
      GuideSection(
        Icons.swap_horiz,
        loc('ماه و حساب'),
        loc('با فلش‌ها ماه قبل و بعد را ببینید و «برو به این ماه» شما را برمی‌گرداند. با «حساب» فقط یک حساب را ببینید.'),
      ),
    ];

List<GuideSection> forecastGuide() => [
      GuideSection(
        Icons.bar_chart,
        loc('الگوی هزینه در ماه‌های سال'),
        loc('میانگینِ هزینه‌ی هر ماهِ سال در سال‌های گذشته؛ مثلاً ستون اسفند، میانگین اسفندهای سال‌های قبل است. با این نمودار ماه‌های پرخرج سال را از قبل می‌بینید. با زدن هر ماه، جزئیاتش را ببینید.'),
      ),
      GuideSection(
        Icons.today_outlined,
        loc('ماه جاری'),
        loc('میانگین هزینه‌ی همین ماه در سال‌های قبل (یعنی پیش‌بینی این ماه)، و خرج این ماه تا امروز در برابر میانگینِ تا همین روز در سال‌های قبل. اگر تندتر از معمول خرج کرده باشید یا از میانگین کل ماه گذشته باشید، همین‌جا گفته می‌شود.'),
      ),
      GuideSection(
        Icons.category_outlined,
        loc('به تفکیک دسته'),
        loc('برای هر دسته، میانگین همین ماه در سال‌های قبل در برابر خرج این ماه تا امروز.'),
      ),
      GuideSection(
        Icons.hourglass_empty,
        loc('داده‌ی لازم'),
        loc('پیش‌بینی به داده‌ی همان ماه در سال‌های قبل نیاز دارد؛ تا حدود یک سال از ثبت تراکنش‌ها نگذشته باشد، برای بیشتر ماه‌ها چیزی نشان داده نمی‌شود.'),
      ),
    ];

List<GuideSection> netWorthGuide() => [
      GuideSection(
        Icons.account_balance_outlined,
        loc('ارزش خالص دارایی چیست؟'),
        loc('جمع موجودی همه‌ی حساب‌ها با هم. حسابی که موجودی‌اش منفی است (مثل بدهی کارت اعتباری) از آن کم می‌کند.'),
      ),
      GuideSection(
        Icons.show_chart,
        loc('نمودار'),
        loc('همین عدد را برای ۱۲ ماه اخیر نشان می‌دهد تا ببینید دارایی‌تان در طول زمان بیشتر شده یا کمتر.'),
      ),
      GuideSection(
        Icons.currency_exchange,
        loc('چند واحد پول'),
        loc('همه‌چیز به واحد پول حساب اصلی جمع زده می‌شود: موجودی حساب‌هایی با واحد پول دیگر در هر ماه با نرخ آخرین انتقال تا آن روز (بین آن واحد پول و حساب اصلی) تبدیل می‌شود. برای حسابی که هنوز انتقالی ندارد، نرخ روزی که برایش وارد کرده‌اید به کار می‌رود؛ اگر آن هم نیست، آن حساب در جمع نمی‌آید و پیغامش نشان داده می‌شود.'),
      ),
    ];
