import 'package:flutter_ad_ecommerce/models/order.dart';
import 'package:flutter_ad_ecommerce/models/product.dart';
import 'package:flutter_ad_ecommerce/models/refund_window_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('missing, invalid, unlimited and disabled remain distinct', () {
    for (final raw in [
      {},
      {'refundWindowDays': 8},
      {'refundWindowHours': -1},
      {'refundWindowHours': 1.5},
      {'refundWindowHours': '192'},
      {'refundWindowHours': 87600001},
    ]) {
      final policy = RefundWindowPolicy.fromMap(raw.cast<String, dynamic>());
      expect(policy.isKnown, isFalse);
      expect(policy.hours, isNull);
      expect(policy.toMap(), isEmpty);
      expect(policy.badgeLabel, isNull);
    }
    final unlimited = RefundWindowPolicy.fromMap({'refundWindowHours': null});
    expect(unlimited.isKnown, isTrue);
    expect(unlimited.hours, isNull);
    expect(unlimited.badgeLabel, isNull);
    expect(unlimited.toMap(), {'refundWindowHours': null});
    final disabled = RefundWindowPolicy.fromMap({'refundWindowHours': 0});
    expect(disabled.isKnown, isTrue);
    expect(disabled.hours, 0);
    expect(disabled.badgeLabel, '無鑑賞期');
  });

  test(
    'shared policy display preserves exact hours outside product detail badges',
    () {
      for (final entry in {
        1: '1小時',
        12: '12小時',
        24: '1日',
        23: '23小時',
        25: '25小時',
        36: '36小時',
        47: '47小時',
        48: '2日',
        49: '49小時',
        71: '71小時',
        72: '3日',
        73: '73小時',
        95: '95小時',
        96: '4日',
        168: '7日',
        192: '8日',
        240: '10日',
        720: '30日',
        87600000: '3650000日',
      }.entries) {
        final policy = RefundWindowPolicy.fromMap({
          'refundWindowHours': entry.key,
        });
        expect(policy.badgeLabel, '${entry.value}鑑賞期');
        expect(policy.toMap()['refundWindowHours'], entry.key);
      }
    },
  );

  test('product copy and serialization retain each variant policy', () {
    final product = Product.fromApiResponseMap({
      'id': 'p',
      'refundWindowDays': 999,
      'variants': [
        {'id': 'a', 'refundWindowHours': 0},
        {'id': 'b', 'refundWindowHours': 192},
        {'id': 'c', 'refundWindowHours': null},
        {'id': 'd', 'refundWindowDays': 8},
      ],
      'variant': {'id': 'b', 'refundWindowHours': 192},
    });
    final copy = Product.fromApiResponseMap(
      product.copyWith(isCollected: true).toMap(),
    );
    expect(copy.variants.map((v) => v.refundWindowHours), [0, 192, null, null]);
    expect(copy.variants.map((v) => v.hasRefundWindowPolicy), [
      true,
      true,
      true,
      false,
    ]);
    expect(copy.variant!.refundWindowHours, 192);
    expect(copy.variants[1].copyWith(price: 12).refundWindowHours, 192);
    expect(product.toMap().containsKey('refundWindowDays'), isFalse);
  });

  test(
    'cart rows use their selected variant, never the product or other variants',
    () {
      for (final hours in [0, 12, 192, null]) {
        final row = CartItem.fromApiResponseMap({
          'productVariantId': 'selected',
          'product': {
            'refundWindowDays': 99,
            'variants': [
              {'id': 'other', 'refundWindowHours': 720},
            ],
          },
          'variant': {'id': 'selected', 'refundWindowHours': hours},
        });
        expect(row.variant!.hasRefundWindowPolicy, isTrue);
        expect(row.copyWith(quantity: 2).variant!.refundWindowHours, hours);
      }
      final summary = CartItem.fromApiResponseMap({
        'product': {'refundWindowDays': 8},
        'variant': {'id': 'selected'},
      });
      expect(summary.variant!.hasRefundWindowPolicy, isFalse);
    },
  );

  test(
    'purchased hour snapshots and effective timestamps survive live policy edits',
    () {
      final deadline = DateTime.utc(2026, 12, 1, 1, 2, 3, 456);
      for (final hours in [0, 12, 240, null]) {
        final raw = {
          'refundWindowHoursAtSale': hours,
          'refundDeadlineAt': deadline.toIso8601String(),
          'originalRefundDeadlineAt': '2026-11-20T00:00:00Z',
          'refundWindowStartsAt': '2026-11-10T00:00:00Z',
          'canRefund': true,
          'remainingRefundQuantity': 2,
          'product': {
            'variants': [
              {'refundWindowHours': 0, 'status': 'inactive'},
            ],
          },
        };
        final item = OrderItem.fromApiResponseMap(raw).copyWith(quantity: 3);
        expect(item.hasRefundWindowPolicyAtSale, isTrue);
        expect(item.refundWindowHoursAtSale, hours);
        expect(item.refundDeadlineAt!.isAtSameMomentAs(deadline), isTrue);
        expect(item.canRefund, isTrue); // Eligibility is server-computed.
        expect(
          DeliveryItem.fromApiResponseMap(raw).refundWindowHoursAtSale,
          hours,
        );
        expect(
          RefundItem.fromApiResponseMap(raw).refundWindowHoursAtSale,
          hours,
        );
      }
      final legacy = OrderItem.fromApiResponseMap({
        'refundWindowDaysAtSale': 10,
      });
      expect(legacy.hasRefundWindowPolicyAtSale, isFalse);
      expect(legacy.refundWindowHoursAtSale, isNull);
      expect(legacy.canRefund, isFalse);
    },
  );

  test('manual delivery evidence accepts seller/admin and future sources', () {
    for (final source in [
      'seller_confirmation',
      'admin_confirmation',
      'future_source',
    ]) {
      final delivery = Delivery.fromApiResponseMap({
        'status': 'delivered',
        'receivedAt': '2026-11-12T03:04:05Z',
        'receiptEvidence': {'source': source, 'actorId': 'seller'},
      });
      expect(
        delivery.receivedAt!.isAtSameMomentAs(
          DateTime.utc(2026, 11, 12, 3, 4, 5),
        ),
        isTrue,
      );
      expect(delivery.receiptEvidence!['source'], source);
    }
  });
}
