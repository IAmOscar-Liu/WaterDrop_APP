import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_ad_ecommerce/models/user_consent.dart';
import 'package:flutter_ad_ecommerce/provider/dio_provider.dart';
import 'package:flutter_ad_ecommerce/utils/app_failure.dart';

final userConsentProvider = ChangeNotifierProvider<UserConsentController>((
  ref,
) {
  return UserConsentController(ref.read(dioProvider));
});

/// Only authoritative versioned status can unlock a session. Historical timestamps
/// and a successful token refresh do not establish consent.
class UserConsentController extends ChangeNotifier {
  UserConsentController(this.dio);
  final Dio dio;
  String? owner;
  ConsentStatus? status;
  AppFailure? error;
  String? notice;
  bool loading = false, submitting = false;
  bool _checking = false,
      _forced = false,
      _disposed = false,
      _awaitingSession = false;
  int _generation = 0, _statusGeneration = 0;
  Future<void>? _pending;

  bool get blocksAccess =>
      owner != null &&
      (_forced ||
          _checking ||
          status == null ||
          status!.requiresConsent ||
          error != null);

  /// Revalidate a previously cleared session without replacing its current page.
  /// Access and transports remain blocked until the server check completes.
  bool get isRecheckingAcceptedSession =>
      owner != null &&
      _checking &&
      !_forced &&
      status?.requiresConsent == false &&
      error == null;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void beginSession() {
    _generation++;
    owner ??= '_pending_authentication';
    status = null;
    error = null;
    notice = null;
    loading = true;
    submitting = false;
    _checking = true;
    _forced = true;
    _awaitingSession = true;
    _pending = null;
    _notify();
  }

  void configureSession(String? userId, [ConsentStatus? summary]) {
    _generation++;
    owner = userId;
    _awaitingSession = false;
    status = userId == null ? null : summary;
    error = null;
    notice = null;
    loading = false;
    submitting = false;
    _checking = false;
    _forced = false;
    _pending = null;
    _notify();
    if (userId != null && summary == null) {
      unawaited(refresh(blockWhileChecking: true));
    }
  }

  Future<void> refresh({bool blockWhileChecking = false}) {
    if (_disposed || owner == null || _awaitingSession) return Future.value();
    if (_pending != null) {
      if (blockWhileChecking && !_checking) {
        _checking = true;
        _notify();
      }
      return _pending!;
    }
    final generation = _generation;
    loading = true;
    _checking = blockWhileChecking;
    error = null;
    _notify();
    final future = _refresh(generation, ++_statusGeneration);
    _pending = future;
    return future;
  }

  Future<void> _refresh(int generation, int statusGeneration) async {
    try {
      final response = await dio.get('/api/user-consent/status');
      final next = _status(response);
      if (_disposed ||
          generation != _generation ||
          statusGeneration != _statusGeneration) {
        return;
      }
      status = next;
      _forced = false;
      error = null;
    } catch (failure) {
      if (_disposed ||
          generation != _generation ||
          statusGeneration != _statusGeneration) {
        return;
      }
      error = AppFailure.from(failure);
    } finally {
      if (!_disposed &&
          generation == _generation &&
          statusGeneration == _statusGeneration) {
        loading = false;
        _checking = false;
        _pending = null;
        _notify();
      }
    }
  }

  /// Invalidates an older in-flight status result; many parallel 403s coalesce.
  void requireConsent({String? requestOwner}) {
    if (_disposed ||
        owner == null ||
        _awaitingSession ||
        (requestOwner != null && requestOwner != owner)) {
      return;
    }
    if (_forced && loading) return;
    _generation++;
    _pending = null;
    _forced = true;
    submitting = false;
    notice = null;
    unawaited(refresh(blockWhileChecking: true));
  }

  Future<bool> accept(ConsentVersion displayed) async {
    if (_disposed ||
        owner == null ||
        submitting ||
        loading ||
        displayed.identity != status?.currentVersion?.identity) {
      return false;
    }
    final generation = _generation;
    submitting = true;
    error = null;
    notice = null;
    _notify();
    try {
      final response = await dio.post(
        '/api/user-consent/accept',
        data: {
          'versionId': displayed.id,
          'documentSha256': displayed.documentSha256,
          'agreed': true,
        },
      );
      final next = _status(response);
      if (_disposed || generation != _generation) return false;
      _statusGeneration++;
      _pending = null;
      loading = false;
      _checking = false;
      status = next;
      _forced = false;
      if (next.requiresConsent) notice = '同意書已更新，請閱讀最新版本後再同意。';
      return !next.requiresConsent;
    } catch (failure) {
      if (_disposed || generation != _generation) return false;
      final parsed = AppFailure.from(failure);
      if (parsed.code == 'CONSENT_VERSION_CHANGED') {
        notice = '同意書已更新，請閱讀最新版本後再同意。';
        _forced = true;
        await refresh(blockWhileChecking: true);
      } else {
        error = parsed;
      }
      return false;
    } finally {
      if (!_disposed && generation == _generation) {
        submitting = false;
        _notify();
      }
    }
  }

  ConsentStatus _status(Response<dynamic> response) {
    final body = response.data;
    if (body is! Map || body['success'] != true || body['data'] is! Map) {
      throw const FormatException('Invalid consent response');
    }
    return ConsentStatus.fromMap(
      Map<String, dynamic>.from(body['data'] as Map),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    super.dispose();
  }
}

bool consentExemptRequest(String method, String path) {
  final clean = path.split('?').first.replaceFirst(RegExp(r'/+$'), '');
  return const {
    'POST /api/auth/login',
    'GET /api/auth/profile',
    'DELETE /api/auth/device-token',
    'GET /api/user-consent/current',
    'GET /api/user-consent/status',
    'POST /api/user-consent/accept',
    'GET /api/file/user-consent',
    'GET /api/system/info',
    'GET /api/system/customer-support',
    'GET /api/system/bank-list',
  }.contains('${method.toUpperCase()} $clean');
}
