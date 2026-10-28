import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/core/analytics/marketing_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'sends actual value to both providers once for the same charge',
    () async {
      final firebase = <Map<String, Object>>[];
      final meta = <String>[];
      final service = MarketingService.forTesting(
        sendFirebase: (params) async => firebase.add(params),
        sendMeta: (amount, currency, id, product) async =>
            meta.add('$amount:$currency:$id:$product'),
      );
      final evidence = <String, dynamic>{
        'transaction_id': 'tx-1',
        'product_id': 'starter',
        'currency': 'USD',
        'amount': '5.00',
      };
      await Future.wait([
        service.paidSubscription(evidence),
        service.paidSubscription(evidence),
      ]);
      await service.paidSubscription(evidence);
      expect(firebase, hasLength(1));
      expect(firebase.single['value'], 5.0);
      expect(firebase.single['currency'], 'USD');
      expect(meta, ['5.0:USD:tx-1:starter']);
    },
  );

  test(
    'retries only the provider that failed and rejects zero values',
    () async {
      var firebase = 0;
      var meta = 0;
      final service = MarketingService.forTesting(
        sendFirebase: (_) async {
          firebase++;
        },
        sendMeta: (_, __, ___, ____) async {
          meta++;
          if (meta == 1) throw StateError('offline');
        },
      );
      final evidence = <String, dynamic>{
        'order_id': 'order-1',
        'product_id': 'starter',
        'currency': 'USD',
        'amount': '9.99',
      };
      await service.paidSubscription(evidence);
      await service.paidSubscription(evidence);
      await service.paidSubscription({
        ...evidence,
        'order_id': 'order-2',
        'amount': '0',
      });
      expect(firebase, 1);
      expect(meta, 2);
    },
  );
}
