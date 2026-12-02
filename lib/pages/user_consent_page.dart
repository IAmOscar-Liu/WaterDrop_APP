import 'dart:async';
import 'package:flutter_ad_ecommerce/constants/colors.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_ad_ecommerce/models/user_consent.dart';
import 'package:flutter_ad_ecommerce/provider/dio_provider.dart';
import 'package:flutter_ad_ecommerce/provider/user_consent_provider.dart';
import 'package:flutter_ad_ecommerce/provider/session_logout_provider.dart';
import 'package:flutter_ad_ecommerce/shared/layouts/app_scaffold.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/app_dialog.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/page_status.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/recoverable_webview.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/simple_app_bar.dart';
import 'package:flutter_ad_ecommerce/utils/app_failure.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

typedef ConsentDocumentBuilder =
    Widget Function(
      BuildContext context,
      ConsentVersion version,
      ValueChanged<bool> onReadingChanged,
    );

/// Mounted by the root layout, rather than pushed over a business page. Removing
/// the gate restores the original route and its extra/deep-link data.
class UserConsentPage extends ConsumerStatefulWidget {
  const UserConsentPage({super.key, this.documentBuilder});
  final ConsentDocumentBuilder? documentBuilder;
  @override
  ConsumerState<UserConsentPage> createState() => _UserConsentPageState();
}

class _UserConsentPageState extends ConsumerState<UserConsentPage> {
  String? _readingIdentity;
  bool _completed = false;

  Future<void> _disagree() async {
    await showAppDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('提醒'),
        content: const Text('您若不同意此份同意書，將無法使用本服務'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              signOutWithFeedback(context, ref);
            },
            child: const Text('確認'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final consent = ref.watch(userConsentProvider);
    final version = consent.status?.currentVersion;
    if (_readingIdentity != version?.identity ||
        consent.loading ||
        consent.error != null) {
      _readingIdentity = version?.identity;
      _completed = false;
    }
    Widget document;
    if (consent.loading) {
      document = const Center(child: CircularProgressIndicator());
    } else if (consent.error != null) {
      document = PageError(
        consent.error!,
        onRetry: () => consent.refresh(blockWhileChecking: true),
      );
    } else if (version == null) {
      document = PageError(
        const AppFailure(kind: FailureKind.unavailable),
        onRetry: () => consent.refresh(blockWhileChecking: true),
      );
    } else {
      void readingChanged(bool completed) {
        if (mounted &&
            ref.read(userConsentProvider).status?.currentVersion?.identity ==
                version.identity) {
          setState(() => _completed = completed);
        }
      }

      document =
          widget.documentBuilder?.call(context, version, readingChanged) ??
          ConsentDocumentView(
            key: ValueKey(version.identity),
            version: version,
            onReadingChanged: readingChanged,
          );
    }
    return PopScope(
      canPop: false,
      child: AppScaffold(
        appBar: SimpleAppBar(title: '用戶同意書', automaticallyImplyLeading: false),
        useSafeArea: true,
        body: Column(
          children: [
            if (consent.notice != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  consent.notice!,
                  style: const TextStyle(color: AppColors.warningColor),
                ),
              ),
            Expanded(child: document),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primaryTextColor,
                        disabledForegroundColor: AppColors.secondaryTextColor,
                        side: const BorderSide(
                          color: AppColors.secondaryTextColor,
                        ),
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: consent.submitting ? null : _disagree,
                      child: const Text('不同意'),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.navbarIndicatorColor,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: AppColors.containerBgColor,
                        disabledForegroundColor: AppColors.secondaryTextColor,
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed:
                          _completed &&
                              version != null &&
                              !consent.loading &&
                              !consent.submitting &&
                              consent.error == null
                          ? () async {
                              await consent.accept(version);
                            }
                          : null,
                      child: Text(consent.submitting ? '處理中…' : '同意'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ConsentDocumentView extends StatefulWidget {
  const ConsentDocumentView({
    super.key,
    required this.version,
    required this.onReadingChanged,
  });
  final ConsentVersion version;
  final ValueChanged<bool> onReadingChanged;
  @override
  State<ConsentDocumentView> createState() => _ConsentDocumentViewState();
}

class _ConsentDocumentViewState extends State<ConsentDocumentView> {
  InAppWebViewController? _controller;
  String _nonce = '';
  bool _loaded = false;
  bool _readCompleted = false;
  bool _checkingScroll = false;

  bool _sameWebView(InAppWebViewController controller) =>
      identical(controller.platform, _controller?.platform);

  Future<void> _completeReading(
    InAppWebViewController controller,
    String nonce,
  ) async {
    if (!mounted ||
        !_loaded ||
        _readCompleted ||
        nonce != _nonce ||
        !_sameWebView(controller)) {
      return;
    }
    final url = await controller.getUrl();
    if (mounted &&
        _loaded &&
        !_readCompleted &&
        nonce == _nonce &&
        _sameWebView(controller) &&
        url != null &&
        widget.version.allowsNavigation(Uri.parse(url.toString()))) {
      _readCompleted = true;
      widget.onReadingChanged(true);
    }
  }

  Future<void> _checkBottom(InAppWebViewController controller) async {
    if (!_loaded ||
        _readCompleted ||
        _checkingScroll ||
        !_sameWebView(controller)) {
      return;
    }
    _checkingScroll = true;
    final nonce = _nonce;
    try {
      final atBottom = await controller.evaluateJavascript(
        source: r'''
        (() => {
          const root = document.scrollingElement || document.documentElement;
          const height = Math.max(root.scrollHeight, document.body.scrollHeight);
          const viewport = window.innerHeight || root.clientHeight;
          return height > 0 && viewport > 0 && Math.ceil(root.scrollTop + viewport) >= height - 4;
        })();
      ''',
      );
      if (atBottom == true) await _completeReading(controller, nonce);
    } catch (_) {
      // The injected observer remains the primary path; retry on the next scroll.
    } finally {
      _checkingScroll = false;
    }
  }

  void _invalidate() {
    _loaded = false;
    _readCompleted = false;
    widget.onReadingChanged(false);
  }

  @override
  Widget build(BuildContext context) {
    return RecoverableWebView(
      settings: InAppWebViewSettings(
        useShouldOverrideUrlLoading: true,
        javaScriptCanOpenWindowsAutomatically: false,
        supportMultipleWindows: false,
        mediaPlaybackRequiresUserGesture: true,
      ),
      onFailure: _invalidate,
      onPermissionRequest: (_, request) async => PermissionResponse(
        resources: request.resources,
        action: PermissionResponseAction.DENY,
      ),
      shouldOverrideUrlLoading: (_, action) async {
        final uri = Uri.tryParse(action.request.url?.toString() ?? '');
        if (uri != null && widget.version.allowsNavigation(uri)) {
          return NavigationActionPolicy.ALLOW;
        }
        if (uri != null &&
            action.hasGesture == true &&
            ['https', 'http'].contains(uri.scheme)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
        return NavigationActionPolicy.CANCEL;
      },
      onCreated: (controller) async {
        _controller = controller;
        _nonce = const Uuid().v4();
        final nonce = _nonce;
        // Register before navigating. Only our observer for this load may enable Agree.
        controller.addJavaScriptHandler(
          handlerName: 'complete-reading',
          callback: (args) async {
            if (!mounted ||
                !_loaded ||
                _nonce != nonce ||
                args.isEmpty ||
                args.first != nonce) {
              return;
            }
            await _completeReading(controller, nonce);
          },
        );
        await controller.loadUrl(
          urlRequest: URLRequest(
            url: WebUri(widget.version.documentUri.toString()),
          ),
        );
      },
      onScrollChanged: (controller, _, _) =>
          unawaited(_checkBottom(controller)),
      onLoadStart: (controller, _) async {
        if (_sameWebView(controller)) _invalidate();
      },
      onLoadStop: (controller, url) async {
        if (!mounted ||
            !_sameWebView(controller) ||
            url == null ||
            !widget.version.allowsNavigation(Uri.parse(url.toString()))) {
          return;
        }
        _loaded = true;
        // Reading behavior belongs to Flutter. Uploaded HTML needs only text and CSS.
        await controller.evaluateJavascript(
          source:
              '''
          (() => {
            const marker = document.createElement('div');
            marker.style.height = '1px'; document.body.appendChild(marker);
            const observer = new IntersectionObserver(entries => {
              if (entries.some(entry => entry.isIntersecting)) {
                window.flutter_inappwebview.callHandler('complete-reading', ${jsonEncode(_nonce)});
                observer.disconnect();
              }
            });
            observer.observe(marker);
          })();
        ''',
        );
        await _checkBottom(controller);
      },
    );
  }
}

/// Read-only route; viewing published terms never submits an acceptance.
class ReadOnlyConsentPage extends ConsumerStatefulWidget {
  const ReadOnlyConsentPage({super.key});
  @override
  ConsumerState<ReadOnlyConsentPage> createState() =>
      _ReadOnlyConsentPageState();
}

class _ReadOnlyConsentPageState extends ConsumerState<ReadOnlyConsentPage> {
  late Future<ConsentVersion> _document;
  Future<ConsentVersion> _load() async {
    final response = await ref
        .read(dioProvider)
        .get('/api/user-consent/current');
    final version = response.data['data']?['currentVersion'];
    if (version is! Map) throw const FormatException('Consent not initialized');
    return ConsentVersion.fromMap(Map<String, dynamic>.from(version));
  }

  @override
  void initState() {
    super.initState();
    _document = _load();
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
    appBar: SimpleAppBar(title: '用戶同意書'),
    body: FutureBuilder<ConsentVersion>(
      future: _document,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return PageError(
            AppFailure.from(snapshot.error),
            onRetry: () => setState(() => _document = _load()),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return ConsentDocumentView(
          key: ValueKey(snapshot.data!.identity),
          version: snapshot.data!,
          onReadingChanged: (_) {},
        );
      },
    ),
  );
}
