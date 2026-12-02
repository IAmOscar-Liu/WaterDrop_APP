/// A missing/invalid policy stays unknown; JSON null explicitly means unlimited.
/// Units are always hours. Display conversion never changes the stored value.
class RefundWindowPolicy {
  const RefundWindowPolicy.unknown() : hours = null, isKnown = false;
  const RefundWindowPolicy._(this.hours) : isKnown = true;

  final int? hours;
  final bool isKnown;
  static const maxHours = 87600000;

  factory RefundWindowPolicy.fromMap(
    Map<String, dynamic> map, {
    String key = 'refundWindowHours',
  }) {
    if (!map.containsKey(key)) return const RefundWindowPolicy.unknown();
    final value = map[key];
    if (value == null) return const RefundWindowPolicy._(null);
    if (value is int && value >= 0 && value <= maxHours) {
      return RefundWindowPolicy._(value);
    }
    return const RefundWindowPolicy.unknown();
  }

  Map<String, dynamic> toMap({String key = 'refundWindowHours'}) => {
    if (isKnown) key: hours,
  };

  // Unlimited policies deliberately have no promotional badge.
  String? get badgeLabel {
    final value = hours;
    if (!isKnown || value == null) return null;
    if (value == 0) return '無鑑賞期';
    final showDays = value % 24 == 0;
    final duration = showDays ? '${value ~/ 24}日' : '$value小時';
    return '$duration鑑賞期';
  }
}
