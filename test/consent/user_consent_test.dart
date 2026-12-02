import 'dart:math' as math;
import 'package:flutter_ad_ecommerce/constants/colors.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/consent_session_host.dart';
import 'package:flutter_ad_ecommerce/provider/session_logout_provider.dart';
import 'package:flutter_ad_ecommerce/utils/result.dart';
import 'package:flutter_ad_ecommerce/service/user_sse_service.dart';
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_ad_ecommerce/layout/root_layout.dart';
import 'package:flutter_ad_ecommerce/models/user_consent.dart';
import 'package:flutter_ad_ecommerce/pages/user_consent_page.dart';
import 'package:flutter_ad_ecommerce/provider/account_provider.dart';
import 'package:flutter_ad_ecommerce/provider/dio_provider.dart';
import 'package:flutter_ad_ecommerce/provider/user_consent_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import '../chat/chat_test_support.dart' show ChatAdapter, jsonResponse, settle;

Map<String, dynamic> consentStatus({
  String id = 'v1',
  int revision = 1,
  bool required = true,
  bool enforced = true,
}) => {
  'policyRevision': revision,
  'enforcementEnabled': enforced,
  'requiresConsent': required,
  'currentVersion': {
    'id': id,
    'version': id,
    'title': '用戶同意書',
    'documentUrl': 'https://consent.example.test/$id.html',
    'documentSha256': List.filled(64, 'a').join(),
  },
  'acceptedVersionId': required ? null : id,
  'acceptedAt': required ? null : '2026-12-02T04:00:00Z',
};

void main() {
  late Dio dio;
  late ChatAdapter api;
  late UserConsentController consent;
  setUp(() {
    api = ChatAdapter();
    dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
      ..httpClientAdapter = api;
    consent = UserConsentController(dio);
  });
  tearDown(() {
    consent.dispose();
    dio.close(force: true);
  });

  test('requires versioned server status and validates document origin', () {
    final parsed = ConsentStatus.fromMap({...consentStatus()});
    expect(parsed.requiresConsent, isTrue);
    final document = parsed.currentVersion!;
    expect(
      document.allowsNavigation(
        Uri.parse('https://consent.example.test/v1.html#section'),
      ),
      isTrue,
    );
    for (final url in [
      'http://consent.example.test/v1.html',
      'https://evil.test/v1.html',
      'https://consent.example.test/v2.html',
      'https://user@consent.example.test/v1.html',
    ]) {
      expect(document.allowsNavigation(Uri.parse(url)), isFalse);
    }
    expect(
      () => ConsentStatus.fromMap({...consentStatus(), 'currentVersion': null}),
      throwsFormatException,
    );
  });

  test(
    'parallel consent failures coalesce and invalidate an older status response',
    () async {
      consent.configureSession(
        'a',
        ConsentStatus.fromMap(consentStatus(required: false)),
      );
      final stale = Completer<ResponseBody>(),
          fresh = Completer<ResponseBody>();
      api.handler = (_) =>
          api.requests.length == 1 ? stale.future : fresh.future;
      final earlier = consent.refresh();
      await settle();
      consent.requireConsent(requestOwner: 'a');
      consent.requireConsent(requestOwner: 'a');
      await settle();
      expect(api.requests, hasLength(2));
      fresh.complete(jsonResponse(consentStatus(id: 'v2', revision: 2)));
      await settle();
      stale.complete(jsonResponse(consentStatus(required: false)));
      await earlier;
      expect(consent.blocksAccess, isTrue);
      expect(consent.status!.currentVersion!.id, 'v2');
    },
  );

  test(
    'response from previous session cannot gate or unlock a new owner',
    () async {
      consent.configureSession('a', ConsentStatus.fromMap(consentStatus()));
      final pending = Completer<ResponseBody>();
      api.handler = (_) => pending.future;
      final check = consent.refresh();
      await settle();
      consent.configureSession(
        'b',
        ConsentStatus.fromMap(consentStatus(required: false)),
      );
      consent.requireConsent(requestOwner: 'a');
      pending.complete(jsonResponse(consentStatus()));
      await check;
      expect(consent.owner, 'b');
      expect(consent.blocksAccess, isFalse);
    },
  );

  test(
    'authentication transition invalidates old consent checks before new login finishes',
    () async {
      consent.configureSession(
        'a',
        ConsentStatus.fromMap(consentStatus(required: false)),
      );
      final response = Completer<ResponseBody>();
      api.handler = (_) => response.future;
      final check = consent.refresh();
      await settle();
      consent.beginSession();
      consent.requireConsent(requestOwner: 'a');
      await consent.refresh(blockWhileChecking: true);
      response.complete(jsonResponse(consentStatus(required: false)));
      await check;
      expect(consent.blocksAccess, isTrue);
      expect(consent.status, isNull);
      expect(api.requests, hasLength(1));
      consent.configureSession('b', ConsentStatus.fromMap(consentStatus()));
      expect(consent.owner, 'b');
      expect(consent.blocksAccess, isTrue);
    },
  );

  test(
    'duplicate Agree submits the displayed version once and successful acceptance wins a stale refresh',
    () async {
      consent.configureSession('a', ConsentStatus.fromMap(consentStatus()));
      final acceptance = Completer<ResponseBody>(),
          stale = Completer<ResponseBody>();
      api.handler = (r) =>
          r.method == 'POST' ? acceptance.future : stale.future;
      final displayed = consent.status!.currentVersion!;
      final result = consent.accept(displayed);
      expect(await consent.accept(displayed), isFalse);
      await settle();
      final check = consent.refresh(blockWhileChecking: true);
      await settle();
      final sent = api.requests.first.data as Map;
      expect(sent, {
        'versionId': 'v1',
        'documentSha256': displayed.documentSha256,
        'agreed': true,
      });
      acceptance.complete(jsonResponse(consentStatus(required: false)));
      expect(await result, isTrue);
      stale.complete(jsonResponse(consentStatus()));
      await check;
      expect(consent.blocksAccess, isFalse);
      expect(consent.loading, isFalse);
      expect(api.requests.where((r) => r.method == 'POST'), hasLength(1));
    },
  );

  test(
    'stale acceptance loads new document and keeps the user gated',
    () async {
      consent.configureSession('a', ConsentStatus.fromMap(consentStatus()));
      api.handler = (r) async => r.method == 'POST'
          ? jsonResponse({'code': 'CONSENT_VERSION_CHANGED'}, status: 409)
          : jsonResponse(consentStatus(id: 'v2', revision: 2));
      expect(await consent.accept(consent.status!.currentVersion!), isFalse);
      expect(consent.blocksAccess, isTrue);
      expect(consent.status!.currentVersion!.id, 'v2');
      expect(consent.notice, contains('已更新'));
      expect(consent.submitting, isFalse);
    },
  );

  test(
    'acceptance cannot change another session, even after a successful server response',
    () async {
      consent.configureSession('a', ConsentStatus.fromMap(consentStatus()));
      final response = Completer<ResponseBody>();
      api.handler = (_) => response.future;
      final request = consent.accept(consent.status!.currentVersion!);
      await settle();
      consent.configureSession(
        'b',
        ConsentStatus.fromMap(consentStatus(id: 'v2', revision: 2)),
      );
      response.complete(jsonResponse(consentStatus(required: false)));
      expect(await request, isFalse);
      expect(consent.owner, 'b');
      expect(consent.blocksAccess, isTrue);
      expect(consent.status!.currentVersion!.id, 'v2');
    },
  );

  test('foreground check fails closed and can recover', () async {
    consent.configureSession(
      'a',
      ConsentStatus.fromMap(consentStatus(required: false)),
    );
    api.handler = (_) async =>
        jsonResponse({'code': 'CONSENT_UNAVAILABLE'}, status: 503);
    final check = consent.refresh(blockWhileChecking: true);
    expect(consent.blocksAccess, isTrue);
    await check;
    expect(consent.blocksAccess, isTrue);
    expect(consent.error, isNotNull);
    api.handler = (_) async => jsonResponse(consentStatus(required: false));
    await consent.refresh(blockWhileChecking: true);
    expect(consent.blocksAccess, isFalse);
  });

  testWidgets(
    'Agree requires completed reading, pins version, and disables double submission',
    (tester) async {
      consent.configureSession('a', ConsentStatus.fromMap(consentStatus()));
      final acceptance = Completer<ResponseBody>();
      api.handler = (_) => acceptance.future;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [userConsentProvider.overrideWith((ref) => consent)],
          child: MaterialApp(
            home: UserConsentPage(
              documentBuilder: (_, version, onRead) => TextButton(
                onPressed: () => onRead(true),
                child: Text('閱讀完成 ${version.id}'),
              ),
            ),
          ),
        ),
      );
      expect(
        tester
            .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '同意'))
            .onPressed,
        isNull,
      );
      double contrast(Color foreground, Color background) {
        final a = foreground.computeLuminance(),
            b = background.computeLuminance();
        return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
      }

      expect(find.textContaining('版本：v1'), findsNothing);
      expect(find.textContaining('請完整閱讀後再同意'), findsNothing);
      final disabledStyle = tester
          .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '同意'))
          .style!;
      expect(
        contrast(
          disabledStyle.foregroundColor!.resolve({WidgetState.disabled})!,
          disabledStyle.backgroundColor!.resolve({WidgetState.disabled})!,
        ),
        greaterThanOrEqualTo(4.5),
      );
      final refuseStyle = tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '不同意'))
          .style!;
      expect(
        contrast(
          refuseStyle.foregroundColor!.resolve({})!,
          AppColors.scaffoldBgColor,
        ),
        greaterThanOrEqualTo(4.5),
      );
      await tester.tap(find.text('閱讀完成 v1'));
      await tester.pump();
      final enabledStyle = tester
          .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '同意'))
          .style!;
      expect(
        contrast(
          enabledStyle.foregroundColor!.resolve({})!,
          enabledStyle.backgroundColor!.resolve({})!,
        ),
        greaterThanOrEqualTo(4.5),
      );
      await tester.tap(find.text('同意'));
      await tester.pump();
      expect(find.text('處理中…'), findsOneWidget);
      expect(
        tester
            .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '處理中…'))
            .onPressed,
        isNull,
      );
      acceptance.complete(jsonResponse(consentStatus(required: false)));
      await tester.pumpAndSettle();
      expect(api.requests, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      // ChangeNotifierProvider owns and disposes its override.
      consent = UserConsentController(dio);
    },
  );

  testWidgets(
    'global gate preserves deep-link extra and does not mount protected content before check',
    (tester) async {
      final response = Completer<ResponseBody>();
      api.handler = (_) => response.future;
      consent.configureSession('a');
      var mountedBusiness = 0;
      final extra = {'orderId': 'order-a'};
      final router = GoRouter(
        initialLocation: '/order/order-a',
        initialExtra: extra,
        routes: [
          ShellRoute(
            builder: (_, state, child) => RootLayout(
              isLoggedIn: true,
              isLoading: false,
              error: null,
              navigationShell: child,
            ),
            routes: [
              GoRoute(
                path: '/order/:id',
                builder: (_, state) {
                  mountedBusiness++;
                  return Scaffold(
                    body: Text('business ${(state.extra as Map)['orderId']}'),
                  );
                },
              ),
            ],
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [userConsentProvider.overrideWith((ref) => consent)],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      expect(find.text('用戶同意書'), findsOneWidget);
      expect(mountedBusiness, 0);
      expect(router.state.uri.path, '/order/order-a');
      expect(router.state.extra, same(extra));
      response.complete(jsonResponse(consentStatus(required: false)));
      await tester.pumpAndSettle();
      expect(find.text('business order-a'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      router.dispose();
      consent = UserConsentController(dio);
    },
  );

  testWidgets(
    'new version resets reading and old document callbacks cannot enable Agree',
    (tester) async {
      consent.configureSession('a', ConsentStatus.fromMap(consentStatus()));
      ValueChanged<bool>? oldDocument;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [userConsentProvider.overrideWith((ref) => consent)],
          child: MaterialApp(
            home: UserConsentPage(
              documentBuilder: (_, version, onRead) {
                if (version.id == 'v1') oldDocument = onRead;
                return TextButton(
                  onPressed: () => onRead(true),
                  child: Text('read ${version.id}'),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('read v1'));
      await tester.pump();
      expect(
        tester
            .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '同意'))
            .onPressed,
        isNotNull,
      );
      api.handler = (_) async =>
          jsonResponse(consentStatus(id: 'v2', revision: 2));
      final refresh = consent.refresh(blockWhileChecking: true);
      await tester.pumpAndSettle();
      await refresh;
      oldDocument!(true);
      await tester.pump();
      expect(find.text('read v2'), findsOneWidget);
      expect(
        tester
            .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '同意'))
            .onPressed,
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
      consent = UserConsentController(dio);
    },
  );

  testWidgets(
    'refusal asks for confirmation and signs out only on confirmation',
    (tester) async {
      consent.configureSession('a', ConsentStatus.fromMap(consentStatus()));
      var signOuts = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            userConsentProvider.overrideWith((ref) => consent),
            sessionLogoutProvider.overrideWithValue(() async {
              signOuts++;
              return Result.success(true);
            }),
          ],
          child: MaterialApp(
            home: UserConsentPage(
              documentBuilder: (_, _, _) => const Text('document'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('不同意'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(signOuts, 0);
      await tester.tap(find.text('不同意'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('確認'));
      await tester.pumpAndSettle();
      expect(signOuts, 1);
      await tester.pumpWidget(const SizedBox());
      consent = UserConsentController(dio);
    },
  );

  testWidgets(
    'accepted session keeps its page and draft on resume without flashing consent',
    (tester) async {
      consent.configureSession(
        'a',
        ConsentStatus.fromMap(consentStatus(required: false)),
      );
      final response = Completer<ResponseBody>();
      api.handler = (_) => response.future;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [userConsentProvider.overrideWith((ref) => consent)],
          child: const MaterialApp(
            home: ConsentSessionHost(
              child: RootLayout(
                isLoggedIn: true,
                isLoading: false,
                error: null,
                navigationShell: Scaffold(body: TextField()),
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), '尚未送出的草稿');
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      expect(consent.blocksAccess, isTrue);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        expect(find.byType(UserConsentPage), findsNothing);
        expect(find.text('尚未送出的草稿'), findsOneWidget);
      }
      final blocker = find.ancestor(
        of: find.byType(TextField),
        matching: find.byType(AbsorbPointer),
      );
      expect(tester.widget<AbsorbPointer>(blocker.first).absorbing, isTrue);
      expect(api.requests.single.path, '/api/user-consent/status');
      response.complete(jsonResponse(consentStatus(required: false)));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        expect(find.byType(UserConsentPage), findsNothing);
      }
      expect(consent.blocksAccess, isFalse);
      expect(tester.widget<AbsorbPointer>(blocker.first).absorbing, isFalse);
      expect(find.text('尚未送出的草稿'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      consent = UserConsentController(dio);
    },
  );

  test(
    'a newly required agreement still gates a rechecked accepted session',
    () async {
      consent.configureSession(
        'a',
        ConsentStatus.fromMap(consentStatus(required: false)),
      );
      final response = Completer<ResponseBody>();
      api.handler = (_) => response.future;
      final checking = consent.refresh(blockWhileChecking: true);
      expect(consent.blocksAccess, isTrue);
      expect(consent.isRecheckingAcceptedSession, isTrue);
      response.complete(jsonResponse(consentStatus(id: 'v2', revision: 2)));
      await checking;
      expect(consent.blocksAccess, isTrue);
      expect(consent.isRecheckingAcceptedSession, isFalse);
      expect(consent.status!.currentVersion!.id, 'v2');
    },
  );

  testWidgets(
    'explicit consent failure shows the gate even with a cached accepted version',
    (tester) async {
      consent.configureSession(
        'a',
        ConsentStatus.fromMap(consentStatus(required: false)),
      );
      final response = Completer<ResponseBody>();
      api.handler = (_) => response.future;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [userConsentProvider.overrideWith((ref) => consent)],
          child: const MaterialApp(
            home: RootLayout(
              isLoggedIn: true,
              isLoading: false,
              error: null,
              navigationShell: Text('current-page'),
            ),
          ),
        ),
      );
      consent.requireConsent(requestOwner: 'a');
      await tester.pump();
      expect(consent.blocksAccess, isTrue);
      expect(consent.isRecheckingAcceptedSession, isFalse);
      expect(find.byType(UserConsentPage), findsOneWidget);
      response.complete(jsonResponse(consentStatus(required: false)));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(find.byType(UserConsentPage), findsNothing);
      await tester.pumpWidget(const SizedBox());
      consent = UserConsentController(dio);
    },
  );

  testWidgets(
    'resume checks policy and blocks while the result is unresolved',
    (tester) async {
      consent.configureSession(
        'a',
        ConsentStatus.fromMap(consentStatus(required: false)),
      );
      final response = Completer<ResponseBody>();
      api.handler = (_) => response.future;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [userConsentProvider.overrideWith((ref) => consent)],
          child: const MaterialApp(
            home: ConsentSessionHost(child: Text('app')),
          ),
        ),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(consent.blocksAccess, isTrue);
      // Dio schedules event-queue work; advance the widget test's fake clock
      // instead of awaiting a network future while that clock is stopped.
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(api.requests.single.path, '/api/user-consent/status');
      response.complete(jsonResponse(consentStatus(id: 'v2', revision: 2)));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(consent.status!.requiresConsent, isTrue);
      await tester.pumpWidget(const SizedBox());
      consent = UserConsentController(dio);
    },
  );

  for (final control in [false, true]) {
    test(
      'SSE consent ${control ? 'control' : 'HTTP failure'} pauses without refresh/reconnect and resumes explicitly',
      () async {
        final adapter = ChatAdapter(eventPath: control ? '/events' : '/unused');
        final streamDio = Dio(BaseOptions(baseUrl: 'https://example.test'))
          ..httpClientAdapter = adapter;
        var gated = 0, refreshed = 0;
        final statuses = <String>[];
        adapter.handler = (_) async =>
            jsonResponse({'code': 'CONSENT_REQUIRED'}, status: 403);
        final stream = UserSseService(
          dio: streamDio,
          path: '/events',
          cursorInvalidCode: 'BAD_CURSOR',
          refreshToken: () async {
            refreshed++;
            return true;
          },
          onReady: (_) {},
          onEvent: (_, _) {},
          onReset: () {},
          onStatus: statuses.add,
          onConsentRequired: () => gated++,
        );
        stream.start();
        await settle();
        if (control) {
          adapter.event('stream.ready', {'schemaVersion': 1, 'cursor': 'c1'});
          await settle();
          adapter.event('stream.reset', {'reason': 'consent_required'});
          await settle();
        }
        expect(gated, 1);
        expect(refreshed, 0);
        expect(stream.ready, isFalse);
        expect(statuses.last, 'consent_required');
        expect(adapter.requests, hasLength(1));
        stream.stop();
        if (!control) {
          adapter.handler = (_) async =>
              jsonResponse({'code': 'CONSENT_REQUIRED'}, status: 403);
        }
        stream.start();
        await settle();
        expect(adapter.requests, hasLength(2));
        stream.stop();
        streamDio.close(force: true);
      },
    );
  }

  test(
    'REST consent failure triggers one status check without auth refresh or business replay',
    () async {
      var refreshes = 0;
      final container = ProviderContainer(
        overrides: [
          chatTokenRefreshProvider.overrideWithValue(() async {
            refreshes++;
            return true;
          }),
        ],
      );
      addTearDown(container.dispose);
      final realDio = container.read(dioProvider);
      final adapter = ChatAdapter();
      realDio.httpClientAdapter = adapter;
      final owner = container.read(accountNotifierProvider).id;
      final controller = container.read(userConsentProvider);
      controller.configureSession(
        owner,
        ConsentStatus.fromMap(consentStatus(required: false)),
      );
      adapter.handler = (r) async => r.path == '/api/user-consent/status'
          ? jsonResponse(consentStatus(id: 'v2', revision: 2))
          : jsonResponse({
              'code': 'CONSENT_REQUIRED',
              'statusCode': 403,
            }, status: 403);
      await expectLater(
        realDio.post('/api/order/create', data: {'idempotencyKey': 'stable'}),
        throwsA(isA<DioException>()),
      );
      await settle();
      expect(
        adapter.requests.where((r) => r.path == '/api/order/create'),
        hasLength(1),
      );
      expect(controller.blocksAccess, isTrue);
      expect(refreshes, 0);
      await expectLater(
        realDio.post('/api/order/create'),
        throwsA(isA<DioException>()),
      );
      expect(
        adapter.requests.where((r) => r.path == '/api/order/create'),
        hasLength(1),
      );
      adapter.handler = (_) async => jsonResponse([]);
      expect(
        (await realDio.delete(
          '/api/auth/device-token',
          data: {'deviceId': 'local'},
        )).statusCode,
        200,
      );
    },
  );
}
