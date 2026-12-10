import "package:entoli_core/model/formatting.dart" show formatUntil;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/provider_usage.dart";

import "../core/l10n/phrases.dart";

/// [usage] as one line, at [now]: what is spent of what and when it starts
/// again where the provider says, or what is left of a balance.
String describeUsage(ProviderUsage usage, DateTime now, Translation tr) =>
    switch (usage) {
      CreditBalance(:final label, :final usd) => tr(
        ChatPhrase.labelAmountLeft,
        {"label": tr(label), "amount": _usd(usd)},
      ),
      final UsageWindow window => _describeWindow(window, now, tr),
    };

String _usd(double usd) => "\$${usd.toStringAsFixed(2)}";

String _describeWindow(UsageWindow window, DateTime now, Translation tr) {
  final used = window.used;
  final max = window.max;
  final amount = switch (window.unit) {
    UsageUnit.share => tr(ChatPhrase.percentUsed, {
      "percent": (window.fraction * 100).round(),
    }),
    UsageUnit.usd => tr(ChatPhrase.usedOfMax, {
      "used": _usd(used),
      "max": _usd(max),
    }),
    UsageUnit.requests => tr(ChatPhrase.usedOfMaxRequests, {
      "used": used.round(),
      "max": max.round(),
    }),
    UsageUnit.tokens => tr(ChatPhrase.usedOfMaxTokens, {
      "used": used.round(),
      "max": max.round(),
    }),
  };
  final resets = window.resetsAt;
  return [
    "${tr(window.label)}: $amount",
    if (resets != null)
      tr(ChatPhrase.resetsWhen, {
        "when": formatUntil(resets.difference(now), tr),
      }),
  ].join(" · ");
}
