import "l10n/translation.dart";

/// What an allowance is counted in; [share] is a bare percentage, with a max
/// of 1.
enum UsageUnit { share, usd, requests, tokens }

/// What a provider says the account has spent or has left: an allowance with a
/// size or a balance without.
sealed class ProviderUsage {
  const ProviderUsage(this.label);

  /// The provider's own words for it: "Weekly", "Monthly credits",
  /// "Purchased credits".
  final Phrase label;
}

/// One metered allowance and how much of it is spent. [used] is always what is
/// gone, never what is left.
class UsageWindow extends ProviderUsage {
  const UsageWindow({
    required Phrase label,
    required this.used,
    required this.max,
    required this.unit,
    this.resetsAt,
  }) : super(label);

  final double used;
  final double max;
  final UsageUnit unit;

  /// When it starts again. Null where the provider does not say.
  final DateTime? resetsAt;

  /// How much of it is spent, from 0 to 1; a max of zero counts as all spent.
  double get fraction => max <= 0 ? 1 : (used / max).clamp(0, 1).toDouble();

  @override
  bool operator ==(Object other) =>
      other is UsageWindow &&
      other.label == label &&
      other.used == used &&
      other.max == max &&
      other.unit == unit &&
      other.resetsAt == resetsAt;

  @override
  int get hashCode => Object.hash(label, used, max, unit, resetsAt);

  @override
  String toString() =>
      "UsageWindow($label, $used/$max ${unit.name}, resets $resetsAt)";
}

/// Money the account holds with no allowance behind it: what is left, with
/// nothing to measure it against.
class CreditBalance extends ProviderUsage {
  const CreditBalance({required Phrase label, required this.usd})
    : super(label);

  final double usd;

  @override
  bool operator ==(Object other) =>
      other is CreditBalance && other.label == label && other.usd == usd;

  @override
  int get hashCode => Object.hash(label, usd);

  @override
  String toString() => "CreditBalance($label, \$$usd)";
}

/// [value] as a provider's ISO 8601 time, or null where it is not one.
DateTime? isoTimeOf(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;
