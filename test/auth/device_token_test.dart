import 'package:dio/dio.dart';
import 'package:flutter_ad_ecommerce/models/account_info.dart';
import 'package:flutter_ad_ecommerce/provider/account_provider.dart';
import 'package:flutter_ad_ecommerce/provider/dio_provider.dart';
import 'package:flutter_ad_ecommerce/provider/session_logout_provider.dart';
import 'package:flutter_ad_ecommerce/provider/system_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TestAccount extends AccountNotifier {
  @override
  AccountInfo build() =>
      AccountInfo.zero().copyWith(id: 'user', oauthId: 'oauth');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'registration and removal use the same installation ID; empty result succeeds',
    () async {
      SharedPreferences.setMockInitialValues({
        'pushInstallationId': 'installation',
      });
      final requests = <RequestOptions>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request);
            handler.resolve(
              Response(
                requestOptions: request,
                data: {
                  'success': true,
                  'data': request.method == 'DELETE'
                      ? []
                      : {'fcmToken': 'token'},
                },
              ),
            );
          },
        ),
      );
      final container = ProviderContainer(
        overrides: [
          dioProvider.overrideWithValue(dio),
          accountNotifierProvider.overrideWith(TestAccount.new),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(() => dio.close(force: true));

      final registration = container.read(deviceRegistrationProvider);
      await registration.register('token');
      final result = await registration.unregister();
      expect(result.isSuccess, isTrue);
      expect(requests.map((r) => r.method), ['POST', 'DELETE']);
      expect(requests.last.path, '/api/auth/device-token');
      expect(requests.last.data, {'deviceId': 'installation'});
      expect(requests.first.data['deviceId'], requests.last.data['deviceId']);
      expect(requests.last.extra['authOwner'], 'user');
      expect(container.read(systemNotifierProvider).fcmToken, isNull);

      final invalid = await container
          .read(systemNotifierProvider.notifier)
          .clearFcmToken('  ');
      expect(invalid.isFailure, isTrue);
      expect(requests, hasLength(2));

      // Opaque identifiers are sent unchanged, and repeated empty results work.
      final notifier = container.read(systemNotifierProvider.notifier);
      expect((await notifier.clearFcmToken(' original ID ')).isSuccess, isTrue);
      expect(requests.last.data, {'deviceId': ' original ID '});
      expect((await notifier.clearFcmToken(' original ID ')).isSuccess, isTrue);
      expect(requests, hasLength(4));

      // Switching accounts while resolving the ID must not target the new user.
      final pendingRemoval = registration.removeToken();
      container.read(accountNotifierProvider.notifier).reset();
      expect((await pendingRemoval).isFailure, isTrue);
      expect(requests, hasLength(4));
    },
  );
}
