import "package:entoli_core/model/formatting.dart" show formatUntil;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/provider_usage.dart";

import "../core/l10n/translation.dart";

/// [usage] as one line, at [now]: what is spent of what and when it starts
/// again where the provider says, or what is left of a balance.
String describeUsage(ProviderUsage usage, DateTime now, Translations tr) =>
    switch (usage) {
      CreditBalance(:final label, :final usd) => tr.chat.labelAmountLeft(
        amount: _usd(usd),
        label: label.said(tr),
      ),
      final UsageWindow window => _describeWindow(window, now, tr),
    };

String _usd(double usd) => "\$${usd.toStringAsFixed(2)}";

String _describeWindow(UsageWindow window, DateTime now, Translations tr) {
  final used = window.used;
  final max = window.max;
  final amount = switch (window.unit) {
    UsageUnit.share => tr.chat.percentUsed(
      percent: (window.fraction * 100).round(),
    ),
    UsageUnit.usd => tr.chat.usedOfMax(max: _usd(max), used: _usd(used)),
    UsageUnit.requests => tr.chat.usedOfMaxRequests(
      max: max.round(),
      used: used.round(),
    ),
    UsageUnit.tokens => tr.chat.usedOfMaxTokens(
      max: max.round(),
      used: used.round(),
    ),
  };
  final resets = window.resetsAt;
  return [
    "${window.label.said(tr)}: $amount",
    if (resets != null)
      tr.chat.resetsWhen(when: formatUntil(resets.difference(now), tr)),
  ].join(" · ");
}
