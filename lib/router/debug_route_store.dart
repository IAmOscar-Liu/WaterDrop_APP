import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_ad_ecommerce/models/chatroom.dart';
import 'package:flutter_ad_ecommerce/models/message.dart';
import 'package:flutter_ad_ecommerce/models/order.dart';
import 'package:flutter_ad_ecommerce/models/product.dart';
import 'package:flutter_ad_ecommerce/router/routes.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Only navigation identifiers and display flags survive a debug restart.
/// Forms, checkout payloads, and cached account/product data are never saved.
class DebugRouteSnapshot {
  const DebugRouteSnapshot(this.location, {this.extra, this.parent});

  final String location;
  final Map<String, dynamic>? extra;
  final String? parent;

  static const _tabPages = {
    Routes.homePage,
    Routes.explorePage,
    Routes.productPage,
    Routes.cartPage,
    Routes.minePage,
  };

  // Every standalone page needs a tab-backed path after a restart.
  static const _pageParents = {
    Routes.mineProfilePage: Routes.minePage,
    Routes.collectionPage: Routes.minePage,
    Routes.orderPage: Routes.minePage,
    Routes.chatroomListPage: Routes.minePage,
    Routes.accountDelivery: Routes.minePage,
    Routes.help: Routes.minePage,
    Routes.messagePage: Routes.homePage,
    Routes.userConsentPage: Routes.homePage,
  };

  static DebugRouteSnapshot? fromRoute(Uri uri, Object? extra) {
    final path = uri.path;
    if (_tabPages.contains(path) || _pageParents.containsKey(path)) {
      return DebugRouteSnapshot(path, parent: _pageParents[path]);
    }
    final data = extra is Map ? extra : const {};
    String? id(Object? value) =>
        value is String && value.trim().isNotEmpty ? value.trim() : null;
    DebugRouteSnapshot detail(String key, String? value, String parent) =>
        value == null
        ? fromRoute(Uri.parse(parent), null)!
        : DebugRouteSnapshot(path, extra: {key: value}, parent: parent);
    switch (path) {
      case Routes.singleProductDetails:
        final product = data['product'];
        final productId = id(
          product is Product ? product.id : data['productId'],
        );
        if (productId == null) {
          return const DebugRouteSnapshot(Routes.productPage);
        }
        final flags = <String, dynamic>{'productId': productId};
        final variantId = id(data['productVariantId']);
        if (variantId != null) flags['productVariantId'] = variantId;
        for (final key in [
          'hideAddCartItemButton',
          'hideAddCollectionButton',
          'removeFromCollection',
        ]) {
          if (data[key] is bool) flags[key] = data[key];
        }
        return DebugRouteSnapshot(
          path,
          extra: flags,
          parent: data['removeFromCollection'] == true
              ? Routes.collectionPage
              : Routes.productPage,
        );
      case Routes.singleOrderDetails:
        final order = data['order'];
        return detail(
          'orderId',
          id(order is Order ? order.id : data['orderId']),
          Routes.orderPage,
        );
      case Routes.chatroomPage:
        final room = data['chatRoom'];
        return detail(
          'chatRoomId',
          id(room is Chatroom ? room.id : data['chatRoomId']),
          Routes.chatroomListPage,
        );
      case Routes.singleMessageDetails:
        final message = data['message'];
        return detail(
          'messageId',
          id(message is Message ? message.id : data['messageId']),
          Routes.messagePage,
        );
      case Routes.paymentSettingsPage:
      case Routes.ecPayPage:
        return const DebugRouteSnapshot(Routes.cartPage);
      case Routes.tradeDocumentPage:
        return fromRoute(Uri.parse(Routes.orderPage), null);
      case Routes.advertisementVideoPlayer:
        return const DebugRouteSnapshot(Routes.homePage);
      case Routes.textSearch:
        return const DebugRouteSnapshot(Routes.productPage);
      case Routes.signIn:
        return null;
    }
    if (uri.pathSegments.length == 2 && uri.pathSegments.first == 'order') {
      return DebugRouteSnapshot(
        Routes.singleOrderDetails,
        extra: {'orderId': uri.pathSegments.last},
        parent: Routes.orderPage,
      );
    }
    // Media previews and other temporary screens retain the last saved page.
    return null;
  }

  Future<void> reopen(
    GoRouter router, {
    required bool Function() canContinue,
  }) async {
    if (!kDebugMode || !canContinue()) return;
    final backLocation = parent ?? _pageParents[location];
    if (backLocation == null) {
      router.go(location, extra: extra);
      return;
    }
    // Restore the parent's back destination too (e.g. Mine → Orders → Order).
    final parentSnapshot = fromRoute(Uri.parse(backLocation), null)!;
    await parentSnapshot.reopen(router, canContinue: canContinue);
    WidgetsBinding.instance.ensureVisualUpdate();
    await WidgetsBinding.instance.endOfFrame;
    if (canContinue() && router.state.uri.path == backLocation) {
      unawaited(router.push(location, extra: extra));
    }
  }

  Map<String, dynamic> toJson() => {'location': location, 'extra': extra};
}

class DebugRouteStore {
  DebugRouteStore(this.preferences, {required String flavor})
    : key = 'debug-last-route-v1-$flavor';

  final SharedPreferences preferences;
  final String key;

  DebugRouteSnapshot? read(String? owner) {
    if (!kDebugMode || owner == null) return null;
    try {
      final raw = preferences.getString(key);
      if (raw == null) return null;
      final data = jsonDecode(raw);
      if (data is! Map ||
          data['owner'] != owner ||
          data['location'] is! String) {
        return null;
      }
      return DebugRouteSnapshot.fromRoute(
        Uri.parse(data['location']),
        data['extra'],
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> save(String owner, Uri uri, Object? extra) async {
    if (!kDebugMode) return;
    final snapshot = DebugRouteSnapshot.fromRoute(uri, extra);
    if (snapshot == null) return;
    try {
      await preferences.setString(
        key,
        jsonEncode({'owner': owner, ...snapshot.toJson()}),
      );
    } catch (error) {
      debugPrint('Could not save debug page: $error');
    }
  }

  Future<void> clear() async {
    if (!kDebugMode) return;
    try {
      await preferences.remove(key);
    } catch (error) {
      debugPrint('Could not clear debug page: $error');
    }
  }
}
