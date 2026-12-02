import 'package:flutter/material.dart';
import 'package:flutter_ad_ecommerce/models/user_consent.dart';
import 'package:flutter_ad_ecommerce/pages/user_consent_page.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/recoverable_webview.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

// The native plugin constructs different app-facing wrappers for onCreated and
// load callbacks. They share a platform controller; wrapper identity is unstable.
class _FakeController extends PlatformInAppWebViewController {
  _FakeController()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 'test'),
      );
  WebUri? url;
  bool bottom = false;
  final scripts = <String>[];
  final handlers = <String, JavaScriptHandlerCallback>{};
  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) {
    handlers[handlerName] = callback;
  }

  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    Uri? iosAllowingReadAccessTo,
    WebUri? allowingReadAccessTo,
  }) async {
    url = urlRequest.url;
  }

  @override
  Future<WebUri?> getUrl() async => url;
  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    scripts.add(source);
    return source.contains('root.scrollHeight') ? bottom : null;
  }
}

class _FakeWebView extends PlatformInAppWebViewWidget {
  _FakeWebView(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox();
  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      params.controllerFromPlatform!(controller) as T;
  @override
  void dispose() {}
}

class _FakePlatform extends InAppWebViewPlatform {
  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _FakeWebView(params);
}

void main() {
  final version = ConsentVersion(
    id: 'v1',
    version: 'v1',
    title: 'Terms',
    documentUri: Uri.parse('https://consent.example.test/v1.html'),
    documentSha256: 'a' * 64,
  );
  late InAppWebViewPlatform original;
  setUp(() {
    original = InAppWebViewPlatform.instance ?? _FakePlatform();
    InAppWebViewPlatform.instance = _FakePlatform();
  });
  tearDown(() {
    InAppWebViewPlatform.instance = original;
  });

  for (final observer in [true, false]) {
    testWidgets(
      'reading completes through ${observer ? 'observer' : 'scroll fallback'} with distinct controller wrappers',
      (tester) async {
        final native = _FakeController();
        final created = InAppWebViewController.fromPlatform(platform: native);
        final callback = InAppWebViewController.fromPlatform(platform: native);
        expect(identical(created, callback), isFalse);
        final reading = <bool>[];
        await tester.pumpWidget(
          MaterialApp(
            home: ConsentDocumentView(
              version: version,
              onReadingChanged: reading.add,
            ),
          ),
        );
        final view = tester.widget<RecoverableWebView>(
          find.byType(RecoverableWebView),
        );
        await view.onCreated(created);
        await view.onLoadStart!(callback, native.url);
        await view.onLoadStop!(callback, native.url);
        expect(
          native.scripts.any(
            (source) => source.contains('IntersectionObserver'),
          ),
          isTrue,
        );
        expect(reading.last, isFalse);
        if (observer) {
          final script = native.scripts.firstWhere(
            (source) => source.contains('IntersectionObserver'),
          );
          final nonce = RegExp(
            r'''callHandler\('complete-reading', "([^"]+)"\)''',
          ).firstMatch(script)!.group(1)!;
          await native.handlers['complete-reading']!(['wrong-load']);
          expect(reading.last, isFalse);
          await native.handlers['complete-reading']!([nonce]);
        } else {
          native.bottom = true;
          view.onScrollChanged!(callback, 0, 9999);
          await tester.pump();
          await tester.pump();
        }
        expect(reading.last, isTrue);
        view.onFailure!();
        expect(reading.last, isFalse);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'short documents complete on load and callbacks from retired native views are ignored',
    (tester) async {
      final native = _FakeController()..bottom = true;
      final created = InAppWebViewController.fromPlatform(platform: native);
      final callback = InAppWebViewController.fromPlatform(platform: native);
      final reading = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ConsentDocumentView(
            version: version,
            onReadingChanged: reading.add,
          ),
        ),
      );
      final view = tester.widget<RecoverableWebView>(
        find.byType(RecoverableWebView),
      );
      await view.onCreated(created);
      final other = _FakeController()
        ..bottom = true
        ..url = native.url;
      await view.onLoadStop!(
        InAppWebViewController.fromPlatform(platform: other),
        other.url,
      );
      expect(reading.contains(true), isFalse);
      await view.onLoadStop!(callback, native.url);
      expect(reading.last, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
