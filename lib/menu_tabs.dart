// Pages that are two in one menu entry, switched with tabs under their
// shared title: Upcoming payments with the month's calendar, the monthly
// budget with its zero-based view, savings goals with the savings
// suggestion. Each page keeps its own buttons in its own app bar, the tabs
// under them; a page is opened afresh when its tab is picked, so it shows
// what was just changed in the other one (the budget's two views edit the
// same amounts).
import 'package:flutter/material.dart';

import 'main.dart';

/// Where a page sits in a [TabbedMenuPage]: the shared title, and the tabs
/// shown under it in the page's own app bar.
class PageTabs {
  const PageTabs(this.title, this.bar);
  final String title;
  final PreferredSizeWidget bar;
}

/// The app bar of a page that may be a tab of a [TabbedMenuPage]: on its
/// own its [title]; as a tab the shared title, with the tabs under it.
AppBar tabbedAppBar(PageTabs? tabs, String title, {List<Widget>? actions}) =>
    AppBar(title: Text(tabs?.title ?? title), bottom: tabs?.bar, actions: actions);

/// A page that is still loading; as a tab, the title and the tabs stay.
Widget loadingPage(PageTabs? tabs) => Scaffold(
      appBar: tabs == null ? null : AppBar(title: Text(tabs.title), bottom: tabs.bar),
      body: const Center(child: CircularProgressIndicator()),
    );

class TabbedMenuPage extends StatefulWidget {
  const TabbedMenuPage({required this.title, required this.tabs, this.initialTab = 0, super.key});

  final String title;

  /// Each tab's name and its page (told where it sits).
  final List<(String, Widget Function(PageTabs tabs))> tabs;
  final int initialTab;

  @override
  State<TabbedMenuPage> createState() => _TabbedMenuPageState();
}

class _TabbedMenuPageState extends State<TabbedMenuPage> with SingleTickerProviderStateMixin {
  late final TabController _controller =
      TabController(length: widget.tabs.length, vsync: this, initialIndex: widget.initialTab)..addListener(_changed);
  late final PageTabs _where = PageTabs(
    widget.title,
    TabBar(controller: _controller, tabs: [for (final t in widget.tabs) Tab(text: t.$1)]),
  );

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final i = _controller.index;
    return KeyedSubtree(key: ValueKey(i), child: widget.tabs[i].$2(_where));
  }
}

/// Upcoming payments: the list (with its chart) and the month's calendar.
class UpcomingHubScreen extends StatelessWidget {
  const UpcomingHubScreen({this.initialTab = 0, super.key});
  final int initialTab;

  @override
  Widget build(BuildContext context) => TabbedMenuPage(
        title: loc('پرداخت‌های پیش‌رو'),
        initialTab: initialTab,
        tabs: [
          (loc('فهرست'), (t) => UpcomingPaymentsScreen(tabs: t)),
          (loc('تقویم ماه'), (t) => MonthCalendarScreen(tabs: t)),
        ],
      );
}

/// The monthly budget: a cap for each category, and the same amounts
/// against the month's income (zero-based).
class BudgetHubScreen extends StatelessWidget {
  const BudgetHubScreen({this.initialTab = 0, super.key});
  final int initialTab;

  @override
  Widget build(BuildContext context) => TabbedMenuPage(
        title: loc('بودجه‌ی ماهانه'),
        initialTab: initialTab,
        tabs: [
          (loc('سقف هر دسته'), (t) => BudgetGoalsScreen(tabs: t)),
          (loc('تقسیم درآمد (صفر-پایه)'), (t) => ZeroBasedBudgetScreen(tabs: t)),
        ],
      );
}

/// Savings: the goals, and a suggestion of how much to put aside.
class SavingsHubScreen extends StatelessWidget {
  const SavingsHubScreen({this.initialTab = 0, super.key});
  final int initialTab;

  @override
  Widget build(BuildContext context) => TabbedMenuPage(
        title: loc('پس‌انداز'),
        initialTab: initialTab,
        tabs: [
          (loc('اهداف'), (t) => SavingsGoalsScreen(tabs: t)),
          (loc('پیشنهاد'), (t) => SavingsSuggestionScreen(tabs: t)),
        ],
      );
}
