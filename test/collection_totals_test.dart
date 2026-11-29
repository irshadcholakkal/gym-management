import 'package:flutter_test/flutter_test.dart';
import 'package:gym_saas/features/payments/domain/collection_totals.dart';

void main() {
  test('Net collections use the Dubai date of each payment and reversal', () {
    final totals = CollectionTotals([
      {
        'id': 'aed-payment',
        'currency': 'AED',
        'amount_minor': 8255,
        'created_at': '2026-10-31T19:59:00Z',
      },
      {
        'id': 'usd-payment',
        'currency': 'USD',
        'amount_minor': 3000,
        'created_at': '2026-10-31T20:00:00Z',
      },
    ], [
      {
        'payment_id': 'aed-payment',
        'created_at': '2026-10-31T20:01:00Z',
      },
    ]);

    expect(totals.forMonth('AED', DateTime.utc(2026, 10)), 8255);
    expect(totals.forDay('AED', DateTime.utc(2026, 10, 31)), 8255);
    expect(totals.forMonth('AED', DateTime.utc(2026, 11)), -8255);
    expect(totals.forDay('AED', DateTime.utc(2026, 11, 1)), -8255);
    expect(totals.forMonth('USD', DateTime.utc(2026, 11)), 3000);
  });
}
