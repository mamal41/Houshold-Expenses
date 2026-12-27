// What the financial assistant (Claude) reads: a short summary of the
// person's data at the start of each chat, and the tools it calls for more
// detail - run here on the device, over the same data the app shows. The
// figures follow the app's own rules: payments of recurring transactions
// count on each due date, money moved between one's own accounts is
// neither income nor expense, and other currencies count at their
// account's rate.
import 'dart:math';

import 'main.dart';

const _weekdayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _jalaliMonthsEn = ['Farvardin', 'Ordibehesht', 'Khordad', 'Tir', 'Mordad', 'Shahrivar', 'Mehr', 'Aban', 'Azar', 'Dey', 'Bahman', 'Esfand'];
const _jalaliMonthsFa = ['فروردین', 'اردیبهشت', 'خرداد', 'تیر', 'مرداد', 'شهریور', 'مهر', 'آبان', 'آذر', 'دی', 'بهمن', 'اسفند'];
const _gregorianMonthsEn = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

bool get _jalali => currentCalendarSystem.value == CalendarSystem.jalali;

String _two(int n) => n.toString().padLeft(2, '0');

/// [d] as YYYY-MM-DD (Gregorian).
String isoDay(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${_two(d.month)}-${_two(d.day)}';

/// [d] as YYYY-MM-DD in the Jalali calendar.
String jalaliDay(DateTime d) {
  final j = gregorianToJalali(d.year, d.month, d.day);
  return '${j[0]}-${_two(j[1])}-${_two(j[2])}';
}

/// A day as the assistant reads it: in the app's calendar, a Jalali date
/// with its Gregorian one ("1405-09-09 = 2026-11-30").
String assistantDay(DateTime d) => _jalali ? '${jalaliDay(d)} = ${isoDay(d)}' : isoDay(d);

/// A month's place in time (year * 12 + month) in the app's calendar.
int calendarMonthIndex(DateTime d) {
  if (_jalali) {
    final j = gregorianToJalali(d.year, d.month, d.day);
    return j[0] * 12 + j[1] - 1;
  }
  return d.year * 12 + d.month - 1;
}

/// A calendar month as the assistant reads it ("1405-09 Azar (آذر)",
/// "2026-11 November").
String assistantMonth(CalendarMonth m) {
  if (_jalali) {
    final j = gregorianToJalali(m.start.year, m.start.month, m.start.day);
    return '${j[0]}-${_two(j[1])} ${_jalaliMonthsEn[j[1] - 1]} (${_jalaliMonthsFa[j[1] - 1]})';
  }
  return '${m.start.year}-${_two(m.start.month)} ${_gregorianMonthsEn[m.start.month - 1]}';
}

/// Calendar days from [a] to [b] (whatever the clock changes in between).
int _daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// An amount for the assistant: Latin digits with thousands separators, no
/// currency sign (Toman and Rial as whole numbers).
String plainAmount(double v, String currency) {
  final whole = isWholeNumberCurrency(currency);
  final value = whole ? v.roundToDouble() : (v * 100).roundToDouble() / 100;
  final text = value.abs().toStringAsFixed(whole ? 0 : 2);
  final parts = text.split('.');
  final grouped = parts[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');
  return '${value < 0 ? '-' : ''}$grouped${parts.length > 1 ? '.${parts[1]}' : ''}';
}

String _percent(double part, double whole) => whole == 0 ? '0%' : '${(part / whole * 100).toStringAsFixed(part / whole >= 0.1 ? 0 : 1)}%';

/// [s] with Persian and Arabic digits as Latin ones.
String latinDigits(String s) => s.replaceAllMapped(RegExp('[۰-۹٠-٩]'), (m) {
      final c = m[0]!.codeUnitAt(0);
      return String.fromCharCode(0x30 + c - (c >= 0x06F0 ? 0x06F0 : 0x0660));
    });

/// [s] reduced for searching: Latin digits, lower case, Arabic Yeh and Kaf
/// as the Persian letters, no half-spaces or vowel marks.
String searchForm(String s) => latinDigits(s)
    .toLowerCase()
    .replaceAll('ي', 'ی')
    .replaceAll('ى', 'ی')
    .replaceAll('ك', 'ک')
    .replaceAll('‌', '')
    .replaceAll(RegExp('[ً-ٰٟ]'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// A day the assistant gave: YYYY-MM-DD (or with slashes, in Persian
/// digits too). A year below 1700 is a Jalali date. Null if it isn't one.
DateTime? parseAssistantDay(Object? value) {
  if (value is! String) return null;
  final m = RegExp(r'^(\d{3,4})[-/.](\d{1,2})[-/.](\d{1,2})$').firstMatch(latinDigits(value.trim()));
  if (m == null) return null;
  final y = int.parse(m[1]!);
  final mo = int.parse(m[2]!);
  final day = int.parse(m[3]!);
  if (mo < 1 || mo > 12 || day < 1) return null;
  if (y < 1700) {
    if (day > (mo <= 6 ? 31 : 30)) return null;
    final g = jalaliToGregorian(y, mo, day);
    return DateTime(g[0], g[1], g[2]);
  }
  final d = DateTime(y, mo, day);
  return d.month == mo ? d : null;
}

String _short(String s, int max) => s.length <= max ? s : '${s.substring(0, max - 1)}…';

/// The person's data as the assistant reads it, loaded once per question.
class FinanceData {
  FinanceData({
    required this.confirmed,
    required this.categories,
    required this.accounts,
    this.budgets = const [],
    this.savingsGoals = const [],
    this.contributions = const [],
    this.drafts = 0,
  }) : now = DateTime.now() {
    today = _dateOnly(now);
    effective = [...confirmed, ...dueRecurringPayments(confirmed, until: today)];
    byId = {for (final c in categories) c.id: c};
  }

  /// Saved transactions that count (not drafts).
  final List<Transaction> confirmed;
  final List<Category> categories;
  final List<Account> accounts;
  final List<BudgetGoal> budgets;
  final List<SavingsGoal> savingsGoals;
  final List<SavingsContribution> contributions;

  /// Scanned receipts saved as drafts (not counted yet).
  final int drafts;
  final DateTime now;
  late final DateTime today;

  /// [confirmed] plus a dated copy of every payment of a recurring
  /// transaction that has fallen due (only a series' first payment is
  /// stored).
  late final List<Transaction> effective;
  late final Map<String, Category> byId;

  static Future<FinanceData> load() async {
    final all = await Store.loadTransactions();
    return FinanceData(
      confirmed: [for (final t in all) if (!t.draft) t],
      drafts: all.where((t) => t.draft).length,
      categories: await Store.loadCategories(),
      accounts: await Store.loadAccounts(),
      budgets: await Store.loadBudgetGoals(),
      savingsGoals: await Store.loadSavingsGoals(),
      contributions: await Store.loadSavingsContributions(),
    );
  }

  /// The main currency, which totals are given in.
  String get currency => mainCurrencyOf(accounts);

  /// [t]'s amount in the main currency.
  double inMain(Transaction t) => amountInMain(t, accounts);

  /// Money moved between one's own accounts: neither income nor expense.
  static bool isTransfer(Transaction t) => t.categoryId.startsWith('_transfer');

  Account? accountOf(String id) {
    for (final a in accounts) {
      if (a.id == id) return a;
    }
    return null;
  }

  String currencyOf(Transaction t) => accountOf(t.accountId)?.currency ?? currency;

  /// "Food > Groceries".
  String categoryPath(String id) {
    if (id == '_transfer_out_' || id == '_transfer_in_') return 'Transfer between own accounts';
    final names = <String>[];
    final seen = <String>{};
    var c = byId[id];
    while (c != null && seen.add(c.id)) {
      names.insert(0, c.name);
      c = c.parentId == null ? null : byId[c.parentId];
    }
    return names.isEmpty ? 'Uncategorized' : names.join(' > ');
  }

  /// The name of the top-level category [id] belongs to.
  String topCategoryName(String id) => byId[topCategoryIdOf(id, byId)]?.name ?? 'Uncategorized';

  /// [a]'s balance today.
  double balanceOf(Account a) {
    var b = a.initialBalance;
    for (final t in effective) {
      if (t.accountId != a.id || _dateOnly(t.date).isAfter(today)) continue;
      b += t.type == TxType.income ? t.amount : -t.amount;
    }
    return b;
  }

  /// What a transaction is: its shop, else its note, else its category.
  String labelOf(Transaction t) {
    if (t.merchant.trim().isNotEmpty) return t.merchant.trim();
    if (t.note.trim().isNotEmpty) return _short(t.note.trim().replaceAll('\n', ' '), 60);
    return categoryPath(t.categoryId);
  }

  /// "4,000,000 IRT", with the main-currency value of other currencies.
  String amountText(Transaction t) {
    final cur = currencyOf(t);
    final own = '${plainAmount(t.amount, cur)} $cur';
    return cur == currency ? own : '$own (≈ ${plainAmount(inMain(t), currency)} $currency)';
  }
}

// ---------------------------------------------------------------- the summary

/// Everything the assistant should know before the first question: the
/// accounts, each month's income and expenses, where the money goes,
/// budgets, savings goals, installments and what is coming up.
String financialSummary(FinanceData d) {
  final cur = d.currency;
  String a(double v) => plainAmount(v, cur);
  final b = StringBuffer();
  b.writeln('Data summary, worked out on ${assistantDay(d.today)} (${_weekdayNames[d.today.weekday - 1]}).');
  b.writeln(_jalali
      ? 'The app uses the Jalali (Solar Hijri) calendar; the months below are Jalali months.'
      : 'The app uses the Gregorian calendar.');
  final unit = switch (cur) { 'IRT' => ' (Toman; 1 Toman = 10 Rial)', 'IRR' => ' (Rial)', _ => '' };
  b.writeln('Totals are in $cur$unit; amounts kept in other currencies count at the rate set for their account in the app.');
  if (d.confirmed.isEmpty) {
    b.writeln('No transactions have been recorded yet.');
  } else {
    final dates = d.confirmed.map((t) => _dateOnly(t.date)).toList()..sort();
    final series = d.confirmed.where((t) => t.isRecurring).length;
    b.writeln('Records: ${d.confirmed.length} transactions from ${assistantDay(dates.first)} to ${assistantDay(dates.last)}'
        '${series > 0 ? ', $series of them recurring (each payment counts on its own due date)' : ''}.');
  }
  if (d.drafts > 0) b.writeln('${d.drafts} scanned receipts are saved as drafts and not counted yet.');

  // Accounts.
  b.writeln();
  b.writeln('Accounts and their balances today:');
  var all = 0.0;
  // Another currency at the rate of its latest transfer with the main one
  // (or its day rate when it has none).
  final rates = CurrencyRates.of(d.accounts);
  final today = DateTime.now();
  for (final acc in d.accounts) {
    final bal = d.balanceOf(acc);
    final use = rates.rateFor(acc.id, today);
    final inMain = use == null ? null : bal * use.perMain;
    all += inMain ?? 0;
    final String rate;
    if (acc.currency == cur) {
      rate = '';
    } else if (use == null) {
      rate = ' (no rate to $cur known: left out of the totals)';
    } else {
      final source = use.point != null
          ? 'rate of the transfer of ${assistantDay(use.point!.day)}'
          : use.fixed
              ? 'fixed rate'
              : acc.rateUpdatedAt == null
                  ? 'day rate'
                  : 'day rate set ${assistantDay(acc.rateUpdatedAt!)}';
      rate = ' ≈ ${a(inMain!)} $cur (1 ${acc.currency} = ${plainAmount(use.perMain, cur)} $cur, $source)';
    }
    b.writeln('- ${acc.name} (${_accountType(acc.type)}): ${plainAmount(bal, acc.currency)} ${acc.currency}$rate');
  }
  if (d.accounts.length > 1) b.writeln('All accounts together: ${a(all)} $cur');

  if (d.confirmed.isEmpty) return b.toString().trimRight();

  // Each month's income and expenses, and each category's share.
  final thisMonth = calendarMonthIndex(d.today);
  final income = <int, double>{};
  final expense = <int, double>{};
  final byCategory = <String, Map<int, double>>{}; // top category -> month -> amount
  final incomeBy = <String, double>{}; // last 3 full months
  final merchants = <String, ({double sum, int n})>{};
  final ninetyDaysAgo = DateTime(d.today.year, d.today.month, d.today.day - 90);
  for (final t in d.effective) {
    if (FinanceData.isTransfer(t)) continue;
    final day = _dateOnly(t.date);
    if (day.isAfter(d.today)) continue;
    final k = calendarMonthIndex(day) - thisMonth;
    final v = d.inMain(t);
    if (t.type == TxType.expense && t.merchant.trim().isNotEmpty && !day.isBefore(ninetyDaysAgo)) {
      final m = t.merchant.trim();
      final old = merchants[m];
      merchants[m] = (sum: (old?.sum ?? 0) + v, n: (old?.n ?? 0) + 1);
    }
    if (k <= -12) continue;
    if (t.type == TxType.income) {
      income[k] = (income[k] ?? 0) + v;
      if (k < 0 && k >= -3) incomeBy[d.topCategoryName(t.categoryId)] = (incomeBy[d.topCategoryName(t.categoryId)] ?? 0) + v;
    } else {
      expense[k] = (expense[k] ?? 0) + v;
      final top = d.topCategoryName(t.categoryId);
      (byCategory[top] ??= {})[k] = (byCategory[top]![k] ?? 0) + v;
    }
  }
  final firstDay = d.confirmed.map((t) => _dateOnly(t.date)).reduce((x, y) => x.isBefore(y) ? x : y);
  final months = <int>[
    for (var k = 0; k > -12; k--)
      if (!calendarMonthOf(d.today, k).end.isBefore(firstDay)) k,
  ];
  b.writeln();
  b.writeln('Month by month (income / expenses / net; money moved between own accounts left out):');
  for (final k in months) {
    final m = calendarMonthOf(d.today, k);
    final soFar = k == 0 ? ' (so far: day ${_daysBetween(m.start, d.today) + 1} of ${_daysBetween(m.start, m.end) + 1})' : '';
    final inc = income[k] ?? 0;
    final exp = expense[k] ?? 0;
    b.writeln('- ${assistantMonth(m)}$soFar: income ${a(inc)}, expenses ${a(exp)}, net ${a(inc - exp)}');
  }
  final full = months.where((k) => k < 0 && k >= -3).toList();
  if (full.isNotEmpty) {
    final inc = full.fold(0.0, (s, k) => s + (income[k] ?? 0)) / full.length;
    final exp = full.fold(0.0, (s, k) => s + (expense[k] ?? 0)) / full.length;
    b.writeln('Average of the last ${full.length} full month${full.length == 1 ? '' : 's'}: income ${a(inc)}, expenses ${a(exp)}, '
        'left over ${a(inc - exp)} a month${inc > 0 ? ' (${_percent(inc - exp, inc)} of income)' : ''}.');
  }

  // Where the money goes.
  if (byCategory.isNotEmpty) {
    final avgOf = full.isEmpty ? (String c) => 0.0 : (String c) => full.fold(0.0, (s, k) => s + (byCategory[c]![k] ?? 0)) / full.length;
    final order = byCategory.keys.toList()
      ..sort((x, y) => (avgOf(y) + (byCategory[y]![0] ?? 0)).compareTo(avgOf(x) + (byCategory[x]![0] ?? 0)));
    b.writeln();
    b.writeln('Expenses by category (this month so far | last month | average of the last ${max(1, full.length)} full months):');
    for (final c in order.take(15)) {
      b.writeln('- $c: ${a(byCategory[c]![0] ?? 0)} | ${a(byCategory[c]![-1] ?? 0)} | ${a(avgOf(c))}');
    }
    if (order.length > 15) b.writeln('- (${order.length - 15} smaller categories left out)');
  }
  if (incomeBy.isNotEmpty && full.isNotEmpty) {
    final order = incomeBy.keys.toList()..sort((x, y) => incomeBy[y]!.compareTo(incomeBy[x]!));
    b.writeln();
    b.writeln('Income by category, average per month over the last ${full.length} full months: '
        '${order.take(8).map((c) => '$c ${a(incomeBy[c]! / full.length)}').join('; ')}');
  }
  if (merchants.isNotEmpty) {
    final order = merchants.keys.toList()..sort((x, y) => merchants[y]!.sum.compareTo(merchants[x]!.sum));
    b.writeln();
    b.writeln('Shops and payees with the most spending in the last 90 days: '
        '${order.take(8).map((m) => '$m ${a(merchants[m]!.sum)} (${merchants[m]!.n} payment${merchants[m]!.n == 1 ? '' : 's'})').join('; ')}');
  }

  // Budget goals.
  if (d.budgets.isNotEmpty) {
    final spent = spendingByTopCategoryThisMonth(d.confirmed, d.categories, d.accounts);
    b.writeln();
    b.writeln('Monthly budget goals, this month so far:');
    for (final g in d.budgets) {
      final s = spent[g.categoryId] ?? 0;
      b.writeln('- ${d.byId[g.categoryId]?.name ?? 'Uncategorized'}: spent ${a(s)} of ${a(g.monthlyAmount)} (${_percent(s, g.monthlyAmount)})');
    }
  }

  // Savings goals.
  if (d.savingsGoals.isNotEmpty) {
    b.writeln();
    b.writeln('Savings goals:');
    for (final g in d.savingsGoals) {
      final deposits = d.contributions.where((c) => c.goalId == g.id).toList()..sort((x, y) => x.date.compareTo(y.date));
      final saved = deposits.fold(0.0, (s, c) => s + c.amount);
      final parts = ['saved ${a(saved)} of ${a(g.targetAmount)} (${_percent(saved, g.targetAmount)})'];
      if (g.targetDate != null) {
        final monthsLeft = max(1.0, g.targetDate!.difference(d.now).inDays / 30.44);
        parts.add('target date ${assistantDay(g.targetDate!)}, needs ${a(max(0.0, g.targetAmount - saved) / monthsLeft)} a month from now');
      }
      if (deposits.isEmpty) {
        parts.add('no deposits yet');
      } else {
        final months = max(1.0, d.now.difference(deposits.first.date).inDays / 30.44);
        parts.add('deposits so far average ${a(saved / months)} a month');
      }
      b.writeln('- ${g.name}: ${parts.join(', ')}');
    }
  }

  // Recurring payments and installments still running.
  final running = <String>[];
  var monthlyIn = 0.0;
  var monthlyOut = 0.0;
  for (final t in d.confirmed.where((t) => t.isRecurring && !FinanceData.isTransfer(t))) {
    final all = computeRecurrenceOccurrences(t);
    if (all.isEmpty) continue;
    final ends = t.installments != null || t.recurrenceEndDate != null;
    final done = all.where((x) => !_dateOnly(x).isAfter(d.today)).length;
    if (ends && done >= all.length) continue; // finished
    final perMonth = d.inMain(t) * _perMonth(t);
    if (t.type == TxType.income) {
      monthlyIn += perMonth;
    } else {
      monthlyOut += perMonth;
    }
    final next = all.firstWhere((x) => _dateOnly(x).isAfter(d.today), orElse: () => all.last);
    final progress = ends
        ? 'payment $done of ${all.length} made, ${all.length - done} left '
            '(${a(d.inMain(t) * (all.length - done))} $cur still to ${t.type == TxType.income ? 'come' : 'pay'}), last on ${assistantDay(all.last)}'
        : 'no end date, next on ${assistantDay(next)}';
    final label = d.labelOf(t);
    final path = d.categoryPath(t.categoryId);
    running.add('- ${label == path ? path : '$label ($path)'}: ${t.type == TxType.income ? 'income' : 'expense'} '
        '${d.amountText(t)} ${_frequency(t)}; $progress');
  }
  if (running.isNotEmpty) {
    b.writeln();
    b.writeln('Recurring payments, installments and income still running:');
    running.forEach(b.writeln);
    b.writeln('Together, per month: income ${a(monthlyIn)}, expenses ${a(monthlyOut)}.');
  }

  // What is coming up.
  final soon = _upcomingOccurrences(d, 30);
  final monthEnd = calendarMonthOf(d.today).end;
  final restOfMonth = soon.where((e) => !e.date.isAfter(monthEnd));
  b.writeln();
  if (soon.isEmpty) {
    b.writeln('Nothing is due in the next 30 days.');
  } else {
    final out = soon.where((e) => e.t.type == TxType.expense).fold(0.0, (s, e) => s + d.inMain(e.t));
    final inc = soon.where((e) => e.t.type == TxType.income).fold(0.0, (s, e) => s + d.inMain(e.t));
    b.writeln('Due in the next 30 days: ${soon.length} entries, expenses ${a(out)}, income ${a(inc)}. The next ones: '
        '${soon.take(6).map((e) => '${assistantDay(e.date)} ${d.labelOf(e.t)} ${plainAmount(e.t.amount, d.currencyOf(e.t))} ${d.currencyOf(e.t)}').join('; ')}');
    final restOut = restOfMonth.where((e) => e.t.type == TxType.expense).fold(0.0, (s, e) => s + d.inMain(e.t));
    final restIn = restOfMonth.where((e) => e.t.type == TxType.income).fold(0.0, (s, e) => s + d.inMain(e.t));
    b.writeln('Still to come this month (after today): expenses ${a(restOut)}, income ${a(restIn)}.');
  }
  return b.toString().trimRight();
}

String _accountType(AccountType t) => switch (t) {
      AccountType.cash => 'cash',
      AccountType.bank => 'bank account',
      AccountType.creditCard => 'credit card',
      AccountType.savings => 'savings',
      AccountType.investment => 'investment',
      AccountType.other => 'other',
    };

String _frequency(Transaction t) => switch (t.recurrence) {
      RecurrenceFrequency.weekly => 'every week',
      RecurrenceFrequency.monthly => 'every month${t.recurrenceDay != null ? ' on day ${t.recurrenceDay}' : ''}',
      RecurrenceFrequency.quarterly => 'every 3 months',
      RecurrenceFrequency.yearly => 'every year',
      RecurrenceFrequency.custom => 'every ${max(1, t.recurrenceIntervalDays ?? 30)} days',
      RecurrenceFrequency.none => 'once',
    };

/// How many payments of [t] fall in a month, on average.
double _perMonth(Transaction t) => switch (t.recurrence) {
      RecurrenceFrequency.weekly => 52 / 12,
      RecurrenceFrequency.monthly => 1,
      RecurrenceFrequency.quarterly => 1 / 3,
      RecurrenceFrequency.yearly => 1 / 12,
      RecurrenceFrequency.custom => 30.44 / max(1, t.recurrenceIntervalDays ?? 30),
      RecurrenceFrequency.none => 0,
    };

/// Income and payments still to come in the next [days] days (from
/// tomorrow): the coming payments of recurring transactions and entries
/// dated in the future, without transfers.
List<TxOccurrence> _upcomingOccurrences(FinanceData d, int days) {
  final end = DateTime(d.today.year, d.today.month, d.today.day + days);
  return occurrencesWithRecurringProjections(d.confirmed, horizonDays: days + 1)
      .where((e) => _dateOnly(e.date).isAfter(d.today) && !_dateOnly(e.date).isAfter(end) && !FinanceData.isTransfer(e.t))
      .toList()
    ..sort((x, y) => x.date.compareTo(y.date));
}

// ---------------------------------------------------------------- the tools

/// A tool call the assistant got wrong (its message goes back to it).
class AssistantToolError implements Exception {
  AssistantToolError(this.message);
  final String message;
  @override
  String toString() => message;
}

const _dayHelp = 'Day as YYYY-MM-DD: Gregorian, or Jalali when the year is below 1700 (e.g. 1405-09-01).';

Map<String, dynamic> _filterProperties({bool type = true}) => {
      'from': {'type': 'string', 'description': 'First day. $_dayHelp'},
      'to': {'type': 'string', 'description': 'Last day (default: today; later days are in get_upcoming_payments). $_dayHelp'},
      if (type) 'type': {'type': 'string', 'enum': ['expense', 'income', 'any']},
      'category': {'type': 'string', 'description': 'Category name as in the summary; includes its subcategories.'},
      'account': {'type': 'string', 'description': 'Account name.'},
      'text': {'type': 'string', 'description': 'Words to find in the shop name, the note, the category or receipt items.'},
      'min_amount': {'type': 'number', 'description': 'Smallest amount, in the main currency.'},
      'max_amount': {'type': 'number', 'description': 'Largest amount, in the main currency.'},
    };

/// The tools the assistant may call, as the Messages API takes them.
/// [eagerInput]: their input streams as it is written (then checked here).
List<Map<String, dynamic>> assistantToolDefinitions({bool eagerInput = false}) => [
      {
        'name': 'find_transactions',
        'description': 'Lists the transactions that match the filters, with date, amount, category, account, shop name and note, '
            'plus how many match and their totals. Call it to see what is behind a total, to find particular purchases, payments '
            'or income, to look up a shop or a word from a note, or to see the largest expenses of a period. Each payment of a '
            'recurring transaction is listed on its due date. Transfers between own accounts are left out unless include_transfers is true.',
        if (eagerInput) 'eager_input_streaming': true,
        'input_schema': {
          'type': 'object',
          'properties': {
            ..._filterProperties(),
            'sort': {'type': 'string', 'enum': ['newest', 'oldest', 'largest']},
            'limit': {'type': 'integer', 'description': 'How many to list (1-200, default 50).'},
            'include_items': {'type': 'boolean', 'description': 'Also list the items of scanned receipts.'},
            'include_transfers': {'type': 'boolean'},
          },
        },
      },
      {
        'name': 'get_totals',
        'description': 'Adds up expenses or income over a period, grouped by category, subcategory, shop, account, month, week or '
            'day (or income against expenses with group_by "type"). Call it for "how much" and "where does the money go" questions, '
            'to compare periods, and to see how a category or the whole budget changes month to month. Months follow the app\'s '
            'calendar. Without dates it covers this month so far.',
        if (eagerInput) 'eager_input_streaming': true,
        'input_schema': {
          'type': 'object',
          'properties': {
            'group_by': {
              'type': 'string',
              'enum': ['category', 'subcategory', 'merchant', 'account', 'month', 'week', 'day', 'type'],
            },
            ..._filterProperties(),
            'limit': {'type': 'integer', 'description': 'Most groups to list (1-100, default 30).'},
          },
          'required': ['group_by'],
        },
      },
      {
        'name': 'get_upcoming_payments',
        'description': 'Lists what is still to come: the next due dates of recurring payments, installments and income, and '
            'entries dated in the future, with installment numbers and totals per month. Call it for questions about bills, '
            'installments and loans, money needed in the coming weeks or months, or how much is left to spend.',
        if (eagerInput) 'eager_input_streaming': true,
        'input_schema': {
          'type': 'object',
          'properties': {
            'days': {'type': 'integer', 'description': 'How many days ahead (1-730, default 60).'},
            'type': {'type': 'string', 'enum': ['expense', 'income', 'any']},
          },
        },
      },
      {
        'name': 'get_financial_overview',
        'description': 'Works out the data summary from the start of this chat again, from the data as it is now. Call it when '
            'the person says they have added or changed entries, or when an app note says the data changed.',
        if (eagerInput) 'eager_input_streaming': true,
        'input_schema': {'type': 'object', 'properties': <String, dynamic>{}},
      },
    ];

/// Runs the assistant's tool [name] over [d]; returns what it found, or
/// throws an [AssistantToolError] for a call it got wrong.
String runAssistantTool(String name, Map<String, dynamic> input, FinanceData d) => switch (name) {
      'find_transactions' => _findTransactions(d, input),
      'get_totals' => _totals(d, input),
      'get_upcoming_payments' => _upcoming(d, input),
      'get_financial_overview' => financialSummary(d),
      _ => throw AssistantToolError('There is no tool named "$name".'),
    };

String? _string(Map<String, dynamic> input, String key) {
  final v = input[key];
  if (v == null) return null;
  if (v is! String) throw AssistantToolError('"$key" must be a string.');
  return v.trim().isEmpty ? null : v.trim();
}

double? _number(Map<String, dynamic> input, String key) {
  final v = input[key];
  if (v == null) return null;
  if (v is num) return v.toDouble();
  if (v is String && double.tryParse(latinDigits(v).replaceAll(',', '')) != null) return double.parse(latinDigits(v).replaceAll(',', ''));
  throw AssistantToolError('"$key" must be a number.');
}

int? _int(Map<String, dynamic> input, String key) => _number(input, key)?.round();

bool? _bool(Map<String, dynamic> input, String key) {
  final v = input[key];
  if (v == null) return null;
  if (v is bool) return v;
  throw AssistantToolError('"$key" must be true or false.');
}

String? _choice(Map<String, dynamic> input, String key, List<String> options) {
  final v = _string(input, key);
  if (v == null) return null;
  if (!options.contains(v)) throw AssistantToolError('"$key" must be one of ${options.join(', ')}.');
  return v;
}

DateTime? _day(Map<String, dynamic> input, String key) {
  final v = input[key];
  if (v == null || (v is String && v.trim().isEmpty)) return null;
  return parseAssistantDay(v) ?? (throw AssistantToolError('"$key" must be a day as YYYY-MM-DD, not "$v".'));
}

typedef _Filter = ({DateTime from, DateTime to, String type, bool Function(Transaction t) matches, String described});

/// The period and filters of a tool call. Unknown category or account
/// names are an error naming the ones there are.
_Filter _filter(FinanceData d, Map<String, dynamic> input, {required DateTime defaultFrom, String defaultType = 'any', bool transfers = false}) {
  final from = _day(input, 'from') ?? defaultFrom;
  final asked = _day(input, 'to') ?? d.today;
  final to = asked.isAfter(d.today) ? d.today : asked;
  if (from.isAfter(to)) throw AssistantToolError('"from" (${assistantDay(from)}) is after "to" (${assistantDay(to)}).');
  final type = _choice(input, 'type', const ['expense', 'income', 'any']) ?? defaultType;
  final described = <String>[type == 'any' ? 'income and expenses' : (type == 'income' ? 'income' : 'expenses')];

  final category = _string(input, 'category');
  final Set<String>? categoryIds;
  if (category != null) {
    final want = searchForm(category);
    var found = d.categories.where((c) => searchForm(c.name) == want).toList();
    if (found.isEmpty) {
      found = d.categories.where((c) {
        final name = searchForm(c.name);
        return name.contains(want) || (name.length >= 3 && want.contains(name));
      }).toList();
    }
    if (found.isEmpty) {
      throw AssistantToolError('No category is called "$category". The categories are: ${d.categories.map((c) => c.name).toSet().join(', ')}.');
    }
    categoryIds = {for (final c in found) c.id};
    described.add('category ${found.map((c) => d.categoryPath(c.id)).toSet().join(' / ')}');
  } else {
    categoryIds = null;
  }
  final account = _string(input, 'account');
  final Set<String>? accountIds;
  if (account != null) {
    final want = searchForm(account);
    var found = d.accounts.where((a) => searchForm(a.name) == want).toList();
    if (found.isEmpty) found = d.accounts.where((a) => searchForm(a.name).contains(want)).toList();
    if (found.isEmpty) throw AssistantToolError('No account is called "$account". The accounts are: ${d.accounts.map((a) => a.name).join(', ')}.');
    accountIds = {for (final a in found) a.id};
    described.add('account ${found.map((a) => a.name).join(' / ')}');
  } else {
    accountIds = null;
  }
  final text = _string(input, 'text');
  final words = text == null ? const <String>[] : searchForm(text).split(' ');
  if (text != null) described.add('with "$text"');
  final minAmount = _number(input, 'min_amount');
  final maxAmount = _number(input, 'max_amount');
  if (minAmount != null) described.add('at least ${plainAmount(minAmount, d.currency)}');
  if (maxAmount != null) described.add('at most ${plainAmount(maxAmount, d.currency)}');
  final withTransfers = transfers || (categoryIds?.any((id) => id.startsWith('_transfer')) ?? false);
  described.add('${assistantDay(from)} to ${assistantDay(to)}');

  bool matches(Transaction t) {
    final day = _dateOnly(t.date);
    if (day.isBefore(from) || day.isAfter(to)) return false;
    if (!withTransfers && FinanceData.isTransfer(t)) return false;
    if (type != 'any' && t.type.name != type) return false;
    if (categoryIds != null && !categoryIds.any((id) => categoryMatchesFilter(t.categoryId, id, d.categories))) return false;
    if (accountIds != null && !accountIds.contains(t.accountId)) return false;
    if (minAmount != null && d.inMain(t) < minAmount) return false;
    if (maxAmount != null && d.inMain(t) > maxAmount) return false;
    if (words.isNotEmpty) {
      final hay = searchForm('${t.merchant} ${t.note} ${d.categoryPath(t.categoryId)} ${t.items.map((i) => i.name).join(' ')}');
      if (!words.every(hay.contains)) return false;
    }
    return true;
  }

  return (from: from, to: to, type: type, matches: matches, described: described.join(', '));
}

String _row(FinanceData d, Transaction t, {bool items = false}) {
  final parts = [
    assistantDay(t.date),
    '${t.type == TxType.income ? 'income' : 'expense'} ${d.amountText(t)}',
    d.categoryPath(t.categoryId),
    d.accountOf(t.accountId)?.name ?? '?',
    if (t.merchant.trim().isNotEmpty) 'shop: ${t.merchant.trim()}',
    if (t.note.trim().isNotEmpty) 'note: ${_short(t.note.trim().replaceAll('\n', ' '), 120)}',
  ];
  final k = installmentOf(t, t.date);
  if (k != null) parts.add(k.total != null ? 'recurring, payment ${k.n} of ${k.total}' : 'recurring, payment ${k.n}');
  if (items && t.items.isNotEmpty) {
    parts.add('items: ${t.items.take(30).map((i) => '${i.name}${i.quantity != null && i.quantity != 1 ? ' x${_qty(i.quantity!)}' : ''}'
        '${i.price != null ? ' ${plainAmount(i.price!, d.currencyOf(t))}' : ''}').join(', ')}');
  }
  return '- ${parts.join(' | ')}';
}

String _qty(double q) => q == q.roundToDouble() ? q.round().toString() : q.toString();

String _findTransactions(FinanceData d, Map<String, dynamic> input) {
  final first = d.effective.isEmpty ? d.today : d.effective.map((t) => _dateOnly(t.date)).reduce((x, y) => x.isBefore(y) ? x : y);
  final f = _filter(d, input, defaultFrom: first, transfers: _bool(input, 'include_transfers') ?? false);
  final sort = _choice(input, 'sort', const ['newest', 'oldest', 'largest']) ?? 'newest';
  final limit = (_int(input, 'limit') ?? 50).clamp(1, 200);
  final items = _bool(input, 'include_items') ?? false;
  final list = d.effective.where(f.matches).toList();
  switch (sort) {
    case 'oldest':
      list.sort((x, y) => x.date.compareTo(y.date));
    case 'largest':
      list.sort((x, y) => d.inMain(y).compareTo(d.inMain(x)));
    default:
      list.sort((x, y) => y.date.compareTo(x.date));
  }
  final out = list.where((t) => t.type == TxType.expense).fold(0.0, (s, t) => s + d.inMain(t));
  final inc = list.where((t) => t.type == TxType.income).fold(0.0, (s, t) => s + d.inMain(t));
  final b = StringBuffer('${list.length == 1 ? '1 transaction matches' : '${list.length} transactions match'} (${f.described}): '
      'expenses ${plainAmount(out, d.currency)}, income ${plainAmount(inc, d.currency)} ${d.currency}.');
  if (list.isEmpty) return b.toString();
  b.writeln(list.length > limit ? ' Showing the $limit ${sort == 'largest' ? 'largest' : sort}:' : '');
  for (final t in list.take(limit)) {
    b.writeln(_row(d, t, items: items));
  }
  return b.toString().trimRight();
}

String _totals(FinanceData d, Map<String, dynamic> input) {
  final group = _choice(input, 'group_by', const ['category', 'subcategory', 'merchant', 'account', 'month', 'week', 'day', 'type']) ?? 'category';
  final f = _filter(d, input, defaultFrom: calendarMonthOf(d.today).start, defaultType: group == 'type' ? 'any' : 'expense');
  final limit = (_int(input, 'limit') ?? 30).clamp(1, 100);
  final cur = d.currency;
  final list = d.effective.where(f.matches).toList();
  final chronological = const {'month', 'week', 'day'}.contains(group);

  // group key -> (order, label)
  final labels = <String, String>{};
  final order = <String, int>{};
  ({String key, String label, int order}) keyOf(Transaction t) {
    final day = _dateOnly(t.date);
    switch (group) {
      case 'category':
        final n = d.topCategoryName(t.categoryId);
        return (key: n, label: n, order: 0);
      case 'subcategory':
        final n = d.categoryPath(t.categoryId);
        return (key: n, label: n, order: 0);
      case 'merchant':
        final n = t.merchant.trim().isEmpty ? '(no shop name)' : t.merchant.trim();
        return (key: searchForm(n), label: n, order: 0);
      case 'account':
        final n = d.accountOf(t.accountId)?.name ?? '?';
        return (key: n, label: n, order: 0);
      case 'month':
        final k = calendarMonthIndex(day);
        return (key: '$k', label: assistantMonth(calendarMonthOf(day)), order: k);
      case 'week':
        final back = _jalali ? (day.weekday - DateTime.saturday) % 7 : (day.weekday - DateTime.monday) % 7;
        final start = DateTime(day.year, day.month, day.day - back);
        return (key: isoDay(start), label: 'week from ${assistantDay(start)}', order: start.millisecondsSinceEpoch ~/ 86400000);
      case 'day':
        return (key: isoDay(day), label: assistantDay(day), order: day.millisecondsSinceEpoch ~/ 86400000);
      default:
        final n = t.type == TxType.income ? 'income' : 'expenses';
        return (key: n, label: n, order: 0);
    }
  }

  final spent = <String, double>{};
  final earned = <String, double>{};
  final count = <String, int>{};
  for (final t in list) {
    final k = keyOf(t);
    labels[k.key] = k.label;
    order[k.key] = k.order;
    final v = d.inMain(t);
    if (t.type == TxType.income) {
      earned[k.key] = (earned[k.key] ?? 0) + v;
    } else {
      spent[k.key] = (spent[k.key] ?? 0) + v;
    }
    count[k.key] = (count[k.key] ?? 0) + 1;
  }
  // Months without any entries are shown too (a month with nothing spent
  // says something).
  if (group == 'month') {
    for (var k = calendarMonthIndex(f.from); k <= calendarMonthIndex(f.to); k++) {
      if (labels.containsKey('$k')) continue;
      final m = calendarMonthOf(d.today, k - calendarMonthIndex(d.today));
      labels['$k'] = assistantMonth(m);
      order['$k'] = k;
      count['$k'] = 0;
    }
  }
  final totalOut = spent.values.fold(0.0, (s, v) => s + v);
  final totalIn = earned.values.fold(0.0, (s, v) => s + v);
  final both = f.type == 'any';
  double sizeOf(String k) => (spent[k] ?? 0) + (earned[k] ?? 0);
  final keys = labels.keys.toList()
    ..sort((x, y) => chronological ? order[x]!.compareTo(order[y]!) : sizeOf(y).compareTo(sizeOf(x)));
  final shown = chronological ? keys.skip(max(0, keys.length - limit)).toList() : keys.take(limit).toList();

  final b = StringBuffer('Totals of ${f.described}, by $group, in $cur. ');
  b.writeln(both
      ? 'Expenses ${plainAmount(totalOut, cur)}, income ${plainAmount(totalIn, cur)}, net ${plainAmount(totalIn - totalOut, cur)} (${list.length} transactions).'
      : 'Total ${plainAmount(f.type == 'income' ? totalIn : totalOut, cur)} (${list.length} transactions).');
  if (keys.length > shown.length) {
    b.writeln(chronological ? '(Showing the last ${shown.length} of ${keys.length}.)' : '(Showing the largest ${shown.length} of ${keys.length}.)');
  }
  for (final k in shown) {
    final n = count[k] ?? 0;
    if (both) {
      b.writeln('- ${labels[k]}: expenses ${plainAmount(spent[k] ?? 0, cur)}, income ${plainAmount(earned[k] ?? 0, cur)} ($n)');
    } else {
      final v = sizeOf(k);
      final total = f.type == 'income' ? totalIn : totalOut;
      b.writeln('- ${labels[k]}: ${plainAmount(v, cur)}${chronological ? '' : ' (${_percent(v, total)})'}, $n transaction${n == 1 ? '' : 's'}');
    }
  }
  return b.toString().trimRight();
}

String _upcoming(FinanceData d, Map<String, dynamic> input) {
  final days = (_int(input, 'days') ?? 60).clamp(1, 730);
  final type = _choice(input, 'type', const ['expense', 'income', 'any']) ?? 'any';
  final cur = d.currency;
  final list = _upcomingOccurrences(d, days).where((e) => type == 'any' || e.t.type.name == type).toList();
  final end = DateTime(d.today.year, d.today.month, d.today.day + days);
  if (list.isEmpty) return 'Nothing is due from tomorrow to ${assistantDay(end)}.';
  final perMonth = <int, ({double out, double inc})>{};
  for (final e in list) {
    final k = calendarMonthIndex(e.date);
    final old = perMonth[k] ?? (out: 0.0, inc: 0.0);
    final v = d.inMain(e.t);
    perMonth[k] = e.t.type == TxType.income ? (out: old.out, inc: old.inc + v) : (out: old.out + v, inc: old.inc);
  }
  final b = StringBuffer('${list.length} entries are due from tomorrow to ${assistantDay(end)}. Per month, in $cur:\n');
  for (final k in perMonth.keys.toList()..sort()) {
    final m = calendarMonthOf(d.today, k - calendarMonthIndex(d.today));
    b.writeln('- ${assistantMonth(m)}: expenses ${plainAmount(perMonth[k]!.out, cur)}, income ${plainAmount(perMonth[k]!.inc, cur)}');
  }
  b.writeln('Entries:');
  for (final e in list.take(150)) {
    final k = installmentOf(e.t, e.date);
    final which = k == null ? (e.t.isRecurring ? 'recurring' : 'planned entry') : (k.total != null ? 'payment ${k.n} of ${k.total}' : 'payment ${k.n}');
    final label = d.labelOf(e.t);
    final path = d.categoryPath(e.t.categoryId);
    b.writeln('- ${assistantDay(e.date)} | ${e.t.type == TxType.income ? 'income' : 'expense'} ${d.amountText(e.t)} | '
        '${label == path ? path : '$label ($path)'} | ${d.accountOf(e.t.accountId)?.name ?? '?'} | $which');
  }
  if (list.length > 150) b.writeln('(and ${list.length - 150} more)');
  return b.toString().trimRight();
}
