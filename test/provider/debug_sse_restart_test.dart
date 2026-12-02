import 'package:dio/dio.dart';
import 'package:flutter_ad_ecommerce/provider/chat_sync_provider.dart';
import 'package:flutter_ad_ecommerce/provider/dio_provider.dart';
import 'package:flutter_ad_ecommerce/provider/notification_sync_provider.dart';
import 'package:flutter_ad_ecommerce/service/user_sse_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/chat_test_support.dart' as chat;
import '../notification/notification_sync_test.dart' as notification;

void main() {
  test(
    'debug chat survives repeated restarts without allocating snapshots',
    () async {
      for (var restart = 0; restart < 7; restart++) {
        final api = chat.ChatAdapter();
        final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
          ..httpClientAdapter = api;
        final container = ProviderContainer(
          overrides: [
            dioProvider.overrideWithValue(dio),
            chatTokenRefreshProvider.overrideWithValue(() async => false),
          ],
        );
        api.handler = (r) async {
          // Model a server whose five snapshot slots are already occupied.
          if (r.queryParameters['snapshot'] == true) {
            return chat.jsonResponse({
              'code': 'CHATROOM_LIST_SNAPSHOT_LIMIT',
            }, status: 429);
          }
          final page = r.queryParameters['page'] as int;
          return chat.jsonResponse({
            ...chat.listResponse(
              [chat.room('room-$page')],
              page: page,
              pages: 2,
            ),
            'listSnapshot': null,
            'listSnapshotExpiresAt': null,
          });
        };
        final sync = container.read(chatSyncProvider);
        sync.configureSession('u', foreground: true);
        sync.configureSession('u', foreground: true);
        await chat.settle();
        expect(api.connections, hasLength(1));
        api.event('stream.ready', {'schemaVersion': 1, 'cursor': 'head'});
        await chat.settle();
        await sync.loadList(more: true);
        expect(sync.listError, isNull);
        expect(sync.rooms.map((r) => r.id), containsAll(['room-1', 'room-2']));
        expect(sync.hasMoreRooms, isFalse);
        await sync.refreshListMetadata();
        expect(sync.listError, isNull);
        expect(sync.listValue.data?.page, 2);
        expect(
          api.requests
              .where((r) => r.path.endsWith('/list'))
              .map((r) => r.queryParameters['page']),
          [1, 2, 1, 2],
        );
        for (final request in api.requests) {
          expect(request.queryParameters.containsKey('snapshot'), isFalse);
          expect(request.queryParameters.containsKey('listSnapshot'), isFalse);
        }
        sync.applyEvent('chatroom.removed', {
          'chatRoomId': 'room-1',
          'roomVersion': 5,
          'listState': chat.listState(5, unread: 0),
        });
        expect(sync.rooms.map((r) => r.id), isNot(contains('room-1')));
        container.dispose();
        dio.close(force: true);
        await chat.settle();
      }
    },
  );

  test(
    'debug notifications paginate and apply SSE after repeated restarts',
    () async {
      for (var restart = 0; restart < 7; restart++) {
        final api = chat.ChatAdapter(eventPath: '/api/notification/events');
        final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
          ..httpClientAdapter = api;
        final container = ProviderContainer(
          overrides: [
            dioProvider.overrideWithValue(dio),
            chatTokenRefreshProvider.overrideWithValue(() async => false),
          ],
        );
        api.handler = (r) async {
          if (r.path.endsWith('/stats')) {
            return chat.jsonResponse(notification.counts(1));
          }
          if (r.queryParameters['snapshot'] == true) {
            return chat.jsonResponse({
              'code': 'NOTIFICATION_LIST_SNAPSHOT_LIMIT',
            }, status: 429);
          }
          final page = r.queryParameters['page'] as int;
          return chat.jsonResponse({
            ...notification.page(
              [notification.notice('notice-$page')],
              current: page,
              pages: 2,
            ),
            'listSnapshot': null,
            'listSnapshotExpiresAt': null,
          });
        };
        final sync = container.read(notificationSyncProvider);
        sync.configureSession('u', foreground: true);
        sync.configureSession('u', foreground: true);
        final query = sync.openQuery();
        sync.setQueryVisible(query, true);
        await chat.settle();
        expect(api.connections, hasLength(1));
        api.event('stream.ready', {'schemaVersion': 1, 'cursor': 'head'});
        await chat.settle();
        await sync.loadList(query, more: true);
        expect(query.error, isNull);
        expect(query.page, 2);
        expect(query.hasMore, isFalse);
        expect(
          sync.messages(query).map((n) => n.id),
          containsAll(['notice-1', 'notice-2']),
        );
        for (final request in api.requests) {
          expect(request.queryParameters.containsKey('snapshot'), isFalse);
          expect(request.queryParameters.containsKey('listSnapshot'), isFalse);
        }
        expect(
          api.requests
              .where((r) => r.path.endsWith('/list'))
              .map((r) => r.queryParameters['page']),
          [1, 2],
        );
        api.event('notification.deleted', {
          'schemaVersion': 1,
          'notificationId': 'notice-1',
          'version': 2,
          'stats': notification.counts(2, unread: 0),
        }, id: 'delete');
        await chat.settle();
        expect(
          sync.messages(query).map((n) => n.id),
          isNot(contains('notice-1')),
        );
        container.dispose();
        dio.close(force: true);
        await chat.settle();
      }
    },
  );

  for (final path in ['/api/chatroom/events', '/api/notification/events']) {
    testWidgets('$path keeps one connection and honors a stream 429 delay', (
      tester,
    ) async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
      var attempts = 0;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            attempts++;
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 429,
                headers: Headers.fromMap({
                  'retry-after': ['15'],
                }),
                data: chat.jsonResponse({'code': 'STREAM_LIMIT'}, status: 429),
              ),
            );
          },
        ),
      );
      final service = UserSseService(
        dio: dio,
        path: path,
        cursorInvalidCode: 'INVALID',
        refreshToken: () async => false,
        onReady: (_) {},
        onEvent: (_, _) {},
        onReset: () {},
        onStatus: (_) {},
      );
      addTearDown(() {
        service.stop();
        dio.close(force: true);
      });
      service.start();
      service.start();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
      expect(attempts, 1);
      await tester.pump(const Duration(seconds: 14));
      service.start();
      expect(attempts, 1);
      await tester.pump(const Duration(seconds: 2));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
      expect(attempts, 2);
      service.stop();
      dio.close(force: true);
      await tester.pump();
    });
  }
}
