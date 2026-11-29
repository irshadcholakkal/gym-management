class CollectionTotals {
  CollectionTotals(Iterable<Map> payments, Iterable<Map> reversals) {
    final byId = <Object?, Map>{};
    for (final payment in payments) {
      byId[payment['id']] = payment;
      _add(payment, payment['created_at'], 1);
    }
    for (final reversal in reversals) {
      final payment = byId[reversal['payment_id']];
      if (payment != null) _add(payment, reversal['created_at'], -1);
    }
  }

  final _days = <(String, int, int, int), int>{};
  final _months = <(String, int, int), int>{};
  final _currencies = <String>{};

  Iterable<String> get currencies => _currencies;

  void _add(Map payment, Object? timestamp, int direction) {
    final instant = DateTime.tryParse(timestamp?.toString() ?? '');
    final amount = payment['amount_minor'];
    if (instant == null || amount is! int) return;

    final local = instant.toUtc().add(const Duration(hours: 4));
    final currency = payment['currency'] as String? ?? 'AED';
    final day = (currency, local.year, local.month, local.day);
    final month = (currency, local.year, local.month);
    final change = amount * direction;
    _currencies.add(currency);
    _days.update(day, (total) => total + change, ifAbsent: () => change);
    _months.update(month, (total) => total + change, ifAbsent: () => change);
  }

  int forDay(String currency, DateTime date) =>
      _days[(currency, date.year, date.month, date.day)] ?? 0;

  int forMonth(String currency, DateTime date) =>
      _months[(currency, date.year, date.month)] ?? 0;
}
