import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_ad_ecommerce/utils/app_failure.dart';
import 'page_status.dart';

/// Read-only document views can be recreated on an explicit retry.
class RecoverableWebView extends StatefulWidget {
  const RecoverableWebView({
    super.key,
    required this.onCreated,
    this.onPermissionRequest,
    this.onLoadStart,
    this.onLoadStop,
    this.onScrollChanged,
    this.onFailure,
    this.shouldOverrideUrlLoading,
    this.settings,
  });
  final Future<void> Function(InAppWebViewController) onCreated;
  final Future<PermissionResponse?> Function(
    InAppWebViewController,
    PermissionRequest,
  )?
  onPermissionRequest;
  final Future<void> Function(InAppWebViewController, WebUri?)? onLoadStart;
  final Future<void> Function(InAppWebViewController, WebUri?)? onLoadStop;
  final VoidCallback? onFailure;
  final void Function(InAppWebViewController, int, int)? onScrollChanged;
  final Future<NavigationActionPolicy?> Function(
    InAppWebViewController,
    NavigationAction,
  )?
  shouldOverrideUrlLoading;
  final InAppWebViewSettings? settings;
  @override
  State<RecoverableWebView> createState() => _RecoverableWebViewState();
}

class _RecoverableWebViewState extends State<RecoverableWebView> {
  AppFailure? _failure;
  int _generation = 0;
  void _fail(AppFailure failure) {
    if (mounted) {
      widget.onFailure?.call();
      setState(() => _failure = failure);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_failure != null) {
      return PageError(
        _failure,
        onRetry: () => setState(() {
          _failure = null;
          _generation++;
        }),
      );
    }
    final generation = _generation;
    return InAppWebView(
      key: ValueKey(_generation),
      onPermissionRequest: widget.onPermissionRequest,
      onScrollChanged: (controller, x, y) {
        if (generation == _generation) {
          widget.onScrollChanged?.call(controller, x, y);
        }
      },
      initialSettings: widget.settings,
      onLoadStart: (controller, uri) async {
        if (generation == _generation) {
          await widget.onLoadStart?.call(controller, uri);
        }
      },
      onLoadStop: (controller, uri) async {
        if (generation != _generation) return;
        try {
          await widget.onLoadStop?.call(controller, uri);
        } catch (_) {
          if (generation == _generation) {
            _fail(const AppFailure(kind: FailureKind.connection));
          }
        }
      },
      shouldOverrideUrlLoading: widget.shouldOverrideUrlLoading,
      onWebViewCreated: (controller) async {
        try {
          await widget.onCreated(controller);
        } catch (_) {
          _fail(const AppFailure(kind: FailureKind.connection));
        }
      },
      onReceivedError: (_, request, error) {
        if (generation == _generation && request.isForMainFrame == true) {
          _fail(const AppFailure(kind: FailureKind.connection));
        }
      },
      onReceivedHttpError: (_, request, response) {
        if (generation == _generation && request.isForMainFrame == true) {
          _fail(AppFailure.from({'statusCode': response.statusCode}));
        }
      },
    );
  }
}
