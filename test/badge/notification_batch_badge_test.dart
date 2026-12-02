import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_ad_ecommerce/features/app_badge/app_badge_host.dart';
import 'package:flutter_ad_ecommerce/models/account_info.dart';
import 'package:flutter_ad_ecommerce/provider/account_provider.dart';
import 'package:flutter_ad_ecommerce/provider/app_badge_provider.dart';
import 'package:flutter_ad_ecommerce/provider/dio_provider.dart';
import 'package:flutter_ad_ecommerce/provider/message_stats_provider.dart';
import 'package:flutter_ad_ecommerce/provider/notification_sync_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/chat_test_support.dart';
import '../notification/notification_sync_test.dart' show counts, notice, page;
import 'app_badge_test.dart' show badge;

class _Account extends AccountNotifier {
  @override
  AccountInfo build() =>
      AccountInfo.zero().copyWith(id: 'u', oauthId: 'auth-u');
}

void main() {
  testWidgets(
    'batch read updates message counters and refreshes the complete app badge',
    (tester) async {
      final api = ChatAdapter(eventPath: '/api/notification/events');
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
        ..httpClientAdapter = api;
      final sync = NotificationSyncController(dio, () async => false);
      final writtenBadges = <int>[];
      final badgeController = AppBadgeController(
        dio,
        (count) async => writtenBadges.add(count),
      );
      var markedRead = false;
      api.handler = (request) async {
        if (request.path == '/api/app/badge') {
          return jsonResponse(
            badge(
              version: markedRead ? 2 : 1,
              notifications: markedRead ? 0 : 2,
              chats: 3,
              boxes: 1,
            ),
          );
        }
        if (request.method == 'POST') {
          markedRead = true;
          return jsonResponse({
            'notifications': [
              notice('a', read: true, version: 2),
              notice('b', read: true, version: 2),
            ],
            'stats': counts(2, unread: 0),
          });
        }
        if (request.path.endsWith('/stats')) {
          return jsonResponse(counts(1, unread: 2));
        }
        return jsonResponse({
          ...page([notice('a'), notice('b')]),
          'stats': counts(1, unread: 2),
        });
      };
      final container = ProviderContainer(
        overrides: [
          dioProvider.overrideWithValue(dio),
          accountNotifierProvider.overrideWith(_Account.new),
          notificationSyncProvider.overrideWith((ref) => sync),
          appBadgeProvider.overrideWith((ref) => badgeController),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: AppBadgeHost(
              loggedIn: true,
              sessionReady: true,
              child: SizedBox(),
            ),
          ),
        ),
      );
      sync.configureSession('u', foreground: true);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
      api.event('stream.ready', {'schemaVersion': 1, 'cursor': 'head'});
      final query = sync.openQuery();
      sync.setQueryVisible(query, true);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(container.read(messageStatsNotifierProvider).data?.total, 2);
      expect(writtenBadges.last, 6);
      final before = api.requests
          .where((r) => r.path == '/api/app/badge')
          .length;
      final result = sync.markReadMany(['a', 'b']);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect((await result).isSuccess, isTrue);
      expect(container.read(messageStatsNotifierProvider).data?.total, 0);
      expect(
        api.requests.where((r) => r.path == '/api/app/badge').length,
        greaterThan(before),
      );
      expect(writtenBadges.last, 4); // Preserve chat and treasure-box counts.
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      dio.close(force: true);
      await tester.pump();
    },
  );
}
