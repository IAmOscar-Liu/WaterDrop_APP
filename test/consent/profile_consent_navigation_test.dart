import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_ad_ecommerce/layout/root_layout.dart';
import 'package:flutter_ad_ecommerce/models/user_consent.dart';
import 'package:flutter_ad_ecommerce/pages/mine_page.dart';
import 'package:flutter_ad_ecommerce/pages/user_consent_page.dart';
import 'package:flutter_ad_ecommerce/provider/dio_provider.dart';
import 'package:flutter_ad_ecommerce/provider/user_consent_provider.dart';
import 'package:flutter_ad_ecommerce/router/routes.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/consent_session_host.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../chat/chat_test_support.dart' show ChatAdapter, jsonResponse;
import 'user_consent_test.dart' show consentStatus;

void main() {
  testWidgets(
    'profile consent opens inside Flutter and returns without a gate',
    (tester) async {
      PackageInfo.setMockInitialValues(
        appName: 'Waterdrop',
        packageName: 'test',
        version: '1',
        buildNumber: '1',
        buildSignature: '',
      );
      final api = ChatAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
        ..httpClientAdapter = api;
      // Exercise the real read-only route without mounting a native WebView.
      api.handler = (_) async => jsonResponse({}, status: 503);
      final consent = UserConsentController(dio)
        ..configureSession(
          'user',
          ConsentStatus.fromMap(consentStatus(required: false)),
        );
      final router = GoRouter(
        initialLocation: Routes.minePage,
        routes: [
          ShellRoute(
            builder: (_, _, child) => RootLayout(
              isLoggedIn: true,
              isLoading: false,
              error: null,
              navigationShell: child,
            ),
            routes: [
              GoRoute(
                path: Routes.minePage,
                builder: (_, _) => const MinePage(),
              ),
              GoRoute(
                path: Routes.userConsentPage,
                builder: (_, _) => const ReadOnlyConsentPage(),
              ),
            ],
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dioProvider.overrideWithValue(dio),
            userConsentProvider.overrideWith((_) => consent),
          ],
          child: ConsentSessionHost(
            child: MaterialApp.router(routerConfig: router),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('用戶同意書'));
      await tester.tap(find.text('用戶同意書'));
      await tester.pumpAndSettle();
      expect(find.byType(ReadOnlyConsentPage), findsOneWidget);
      expect(find.byType(UserConsentPage), findsNothing);
      expect(api.requests.single.path, '/api/user-consent/current');
      await tester.pageBack();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(UserConsentPage), findsNothing);
      }
      expect(find.text('會員個人資訊'), findsOneWidget);
      expect(router.routeInformationProvider.value.uri.path, Routes.minePage);
      expect(api.requests, hasLength(1));
      expect(consent.blocksAccess, isFalse);
      await tester.pumpWidget(const SizedBox());
      router.dispose();
      dio.close(force: true);
    },
  );
}
