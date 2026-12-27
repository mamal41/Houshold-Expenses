// What an amount in another currency is worth in the main account's
// currency: at the rate of the latest transfer between the two currencies on
// or before its day - the rate at which that money was really changed.
import 'package:flutter/material.dart';

import 'main.dart';

/// A rate between a currency and the main one, from a transfer between them.
class RatePoint {
  const RatePoint({required this.day, required this.perMain, required this.transferId});

  final DateTime day;

  /// 1 unit of the currency = [perMain] units of the main currency.
  final double perMain;

  /// The transfer leg on the other currency's side (opened from the rate).
  final String transferId;
}

/// The rate an amount is converted at.
class RateUse {
  const RateUse(this.perMain, {this.point, this.approximate = false, this.fixed = false});

  /// 1 unit of the account's currency = [perMain] units of the main one.
  final double perMain;

  /// The transfer it comes from; null for the account's own day rate (or a
  /// fixed one, Rial and Toman).
  final RatePoint? point;

  /// Before the first transfer: that transfer's rate stands in.
  final bool approximate;

  /// Rial and Toman: 10 to 1, always.
  final bool fixed;
}

/// The rates of the other currencies in use, from the transfers between them
/// and the main currency (either way, the same day counting): an amount on a
/// day counts at the rate of the latest such transfer on or before that day;
/// before the first one at the first one's rate (approximately); a currency
/// without any such transfer at its account's day rate, if one was set -
/// otherwise its rate isn't known.
class CurrencyRates {
  CurrencyRates._(this.main, this._accounts, this._points);

  final String main;
  final Map<String, Account> _accounts;
  final Map<String, List<RatePoint>> _points;
  final Map<String, List<RatePoint>> _derived = {};

  factory CurrencyRates.build(List<Transaction> tx, List<Account> accounts) {
    final main = mainCurrencyOf(accounts);
    final byAccount = {for (final a in accounts) a.id: a};
    final byId = {for (final t in tx) t.id: t};
    final points = <String, List<RatePoint>>{};
    for (final out in tx) {
      if (out.categoryId != '_transfer_out_' || out.draft || !out.id.endsWith('_out')) continue;
      final into = byId['${out.id.substring(0, out.id.length - 4)}_in'];
      if (into == null || into.draft || into.categoryId != '_transfer_in_') continue;
      final from = byAccount[out.accountId], to = byAccount[into.accountId];
      if (from == null || to == null || from.currency == to.currency || out.amount <= 0 || into.amount <= 0) continue;
      final Transaction mainLeg, otherLeg;
      if (from.currency == main) {
        mainLeg = out;
        otherLeg = into;
      } else if (to.currency == main) {
        mainLeg = into;
        otherLeg = out;
      } else {
        continue; // between two other currencies: says nothing about the main one
      }
      final currency = byAccount[otherLeg.accountId]!.currency;
      final perMain = mainLeg.amount / otherLeg.amount;
      // A repeating transfer changes money at the same rate every time.
      final days = out.isRecurring ? computeRecurrenceOccurrences(out) : [out.date];
      for (final d in days) {
        (points[currency] ??= []).add(RatePoint(day: DateTime(d.year, d.month, d.day), perMain: perMain, transferId: otherLeg.id));
      }
    }
    for (final list in points.values) {
      // The same day: the one recorded last (ids grow with time) counts.
      list.sort((a, b) {
        final byDay = a.day.compareTo(b.day);
        return byDay != 0 ? byDay : a.transferId.compareTo(b.transferId);
      });
    }
    return CurrencyRates._(main, byAccount, points);
  }

  static final Expando<({List<Transaction> tx, CurrencyRates rates})> _memo = Expando();

  /// The rates for [accounts] from [tx] (the transactions last loaded or
  /// saved if not given), worked out once for each pair of lists.
  static CurrencyRates of(List<Account> accounts, [List<Transaction>? tx]) {
    final source = tx ?? Store.cachedTransactions ?? const <Transaction>[];
    final memo = _memo[accounts];
    if (memo != null && identical(memo.tx, source)) return memo.rates;
    final rates = CurrencyRates.build(source, accounts);
    _memo[accounts] = (tx: source, rates: rates);
    return rates;
  }

  /// The transfers' rates of [currency], oldest first; Toman and Rial stand
  /// in for each other (1 Toman = 10 Rial).
  List<RatePoint> pointsOf(String currency) {
    final own = _points[currency];
    if (own != null) return own;
    const sibling = {'IRT': 'IRR', 'IRR': 'IRT'};
    final other = sibling[currency] == null ? null : _points[sibling[currency]];
    if (other == null) return const [];
    final f = currency == 'IRT' ? 10.0 : 0.1;
    return _derived[currency] ??= [
      for (final p in other) RatePoint(day: p.day, perMain: p.perMain * f, transferId: p.transferId),
    ];
  }

  /// The rate for an amount of account [accountId] on [day]; null when it
  /// isn't known.
  RateUse? rateFor(String accountId, DateTime day) {
    final a = _accounts[accountId];
    if (a == null) return null;
    if (a.currency == main) return const RateUse(1);
    if ({a.currency, main}.containsAll(const ['IRR', 'IRT'])) return RateUse(a.currency == 'IRR' ? 0.1 : 10, fixed: true);
    final points = pointsOf(a.currency);
    if (points.isNotEmpty) {
      final d = DateTime(day.year, day.month, day.day);
      // The last point on or before the day.
      var lo = 0, hi = points.length - 1, found = -1;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        if (points[mid].day.isAfter(d)) {
          hi = mid - 1;
        } else {
          found = mid;
          lo = mid + 1;
        }
      }
      if (found >= 0) return RateUse(points[found].perMain, point: points[found]);
      return RateUse(points.first.perMain, point: points.first, approximate: true);
    }
    if (a.rateUpdatedAt != null || a.exchangeRateToMain != 1.0) return RateUse(a.exchangeRateToMain);
    return null;
  }

  /// [amount] of account [accountId] on [day] in the main currency; null when
  /// its rate isn't known.
  double? amountToMain(double amount, String accountId, DateTime day) {
    final r = rateFor(accountId, day);
    return r == null ? null : roundMoney(amount * r.perMain);
  }

  /// [t]'s amount in the main currency, on its own day.
  double? toMain(Transaction t) => amountToMain(t.amount, t.accountId, t.date);

  /// Whether [accountId] is in another currency than the main one.
  bool isForeign(String accountId) {
    final a = _accounts[accountId];
    return a != null && a.currency != main;
  }

  /// The accounts in another currency, among those of [tx], whose rate
  /// isn't known: their amounts are left out of the totals.
  List<Account> unknownIn(Iterable<Transaction> tx) {
    final seen = <String>{};
    final out = <Account>[];
    for (final t in tx) {
      if (!seen.add(t.accountId)) continue;
      final a = _accounts[t.accountId];
      if (a != null && a.currency != main && rateFor(a.id, t.date) == null) out.add(a);
    }
    return out;
  }

  /// "1 Euro = 1,200,000 Rial" for a rate of [currency].
  String rateLabel(String currency, double perMain) {
    final inverted = dayRateInverted(currency, main);
    final v = inverted && perMain > 0 ? 1 / perMain : perMain;
    final shown = ltr(formatAmountInput(v, maxDecimals: v >= 100 ? 0 : 6));
    return inverted
        ? locf('۱ {0} = {1} {2}', [currencyLabel(main), shown, currencyLabel(currency)])
        : locf('۱ {0} = {1} {2}', [currencyLabel(currency), shown, currencyLabel(main)]);
  }
}

/// "≈ 4.20 €": what an amount of another currency than the main one comes to
/// in the main one (on [on], [t]'s own day if not given); null for the main
/// currency or a rate not known.
String? mainEquivalent(Transaction t, List<Account> accounts, {DateTime? on}) {
  final rates = CurrencyRates.of(accounts);
  if (!rates.isForeign(t.accountId)) return null;
  final v = rates.amountToMain(t.amount, t.accountId, on ?? t.date);
  return v == null ? null : '≈ ${ltr(formatMoney(v, rates.main))}';
}

/// A transaction's amount in a list ([text], in [style]) and, for another
/// currency than the main one, under it about how much that is in the main
/// one (see [mainEquivalent]).
class TxAmount extends StatelessWidget {
  const TxAmount({super.key, required this.t, required this.accounts, required this.text, this.style, this.on});

  final Transaction t;
  final List<Account> accounts;
  final String text;
  final TextStyle? style;
  final DateTime? on;

  @override
  Widget build(BuildContext context) {
    final equivalent = mainEquivalent(t, accounts, on: on);
    if (equivalent == null) return Text(text, style: style);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(text, style: style),
        Text(equivalent, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ],
    );
  }
}

/// Which accounts in another currency are left out of the totals because
/// their rate isn't known; tapping one asks for its day rate.
class UnknownRatesNotice extends StatelessWidget {
  const UnknownRatesNotice({super.key, required this.accounts, required this.mainCurrency, required this.onChanged});

  final List<Account> accounts;
  final String mainCurrency;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = ChartColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(color: colors.warning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final a in accounts)
            InkWell(
              onTap: () async {
                if (await editDayRate(context, a, mainCurrency) != null) onChanged();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Icon(Icons.currency_exchange, size: 18, color: colors.warningText),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        locf('نرخ تبدیل «{0}» ({1}) معلوم نیست و مبلغ‌هایش در جمع‌ها نیامده‌اند. یک انتقال بین این حساب و حساب اصلی ثبت کنید، یا برای وارد کردن نرخ بزنید.',
                            [a.name, currencyLabel(a.currency)]),
                        style: TextStyle(fontSize: 12.5, color: colors.warningText),
                      ),
                    ),
                    Icon(Icons.edit_outlined, size: 16, color: colors.warningText),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
