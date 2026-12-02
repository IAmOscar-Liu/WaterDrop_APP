import 'package:flutter_ad_ecommerce/provider/chat_message_provider.dart';
import 'package:flutter_ad_ecommerce/features/chatroom/widget/chat_reply_history_view.dart';
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_ad_ecommerce/features/chatroom/widget/chat_input_widget.dart';
import 'package:flutter_ad_ecommerce/features/chatroom/widget/chat_message_widget.dart';
import 'package:flutter_ad_ecommerce/models/chatroom.dart';
import 'package:flutter_ad_ecommerce/pages/sync_chatroom_page.dart';
import 'package:flutter_ad_ecommerce/provider/chat_sync_provider.dart';
import 'package:flutter_ad_ecommerce/provider/dio_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'chat_test_support.dart';

const quote = ChatReply(id: 'original', contentPreview: '原文\n第二行');
Map<String, dynamic> replyMessage(String id, {String? clientId}) => {
  ...message(id),
  'clientMessageId': clientId,
  'replyToMessageId': quote.id,
  'replyTo': quote.toMap(),
};

void main() {
  test(
    'old payloads parse, quote previews are bounded and read patches preserve replies',
    () {
      final old = Map<String, dynamic>.from(message('old'))
        ..remove('replyToMessageId')
        ..remove('replyTo');
      expect(ChatMessage.fromApiResponseMap(old).replyTo, isNull);
      expect(ChatMessage.fromApiResponseMap(old).supportsReplies, isFalse);
      final parsed = ChatMessage.fromApiResponseMap(replyMessage('reply'));
      expect(parsed.replyToMessageId, quote.id);
      expect(parsed.copyWith(isRead: true).replyTo!.preview, quote.preview);
      expect(
        ChatMessage.fromApiResponseMap(parsed.toMap()).replyTo!.preview,
        quote.preview,
      );
      final long = ChatMessage.fromApiResponseMap({
        ...message('long'),
        'content': List.filled(250, '😀').join(),
      });
      expect(ChatReply.fromMessage(long).contentPreview.runes.length, 200);
      expect(
        const ChatReply(id: 'file', attachmentKind: 'image').preview,
        '圖片',
      );
      expect(const ChatReply(id: 'gone', available: false).preview, '原訊息無法顯示');
    },
  );

  test('failed replies retry the frozen target and client ID', () async {
    final api = ChatAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
      ..httpClientAdapter = api;
    final sync = ChatSyncController(dio, () async => false);
    sync.configureSession('u', foreground: false);
    sync.histories['a'] = ChatHistory()..loaded = true;
    var fail = true;
    api.handler = (request) async => fail
        ? jsonResponse({}, status: 503)
        : jsonResponse(
            replyMessage('sent', clientId: request.data['clientMessageId']),
          );
    await sync.send('a', '回覆\n保留換行', [], replyTo: quote);
    final draft = sync.drafts['a']!.single;
    expect(draft.replyTo, quote);
    final first = Map<String, dynamic>.from(api.requests.last.data);
    fail = false;
    await sync.retrySend('a', draft);
    expect(api.requests.last.data['replyToMessageId'], 'original');
    expect(api.requests.last.data['clientMessageId'], first['clientMessageId']);
    expect(
      sync.histories['a']!.messages['sent']!.replyTo!.preview,
      quote.preview,
    );
    expect(sync.drafts['a'], isEmpty);
    sync.dispose();
    dio.close(force: true);
  });

  test('SSE arriving before REST confirms one reply with its quote', () async {
    final api = ChatAdapter();
    final response = Completer<ResponseBody>();
    api.handler = (_) => response.future;
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
      ..httpClientAdapter = api;
    final sync = ChatSyncController(dio, () async => false);
    sync.configureSession('u', foreground: false);
    sync.histories['a'] = ChatHistory()..loaded = true;
    final sending = sync.send('a', '內容', [], replyTo: quote);
    await settle();
    final id = sync.drafts['a']!.single.id;
    final sent = replyMessage('sent', clientId: id);
    sync.applyEvent('message.created', {'chatRoomId': 'a', 'message': sent});
    response.complete(jsonResponse(sent));
    await sending;
    expect(sync.histories['a']!.messages.keys, ['sent']);
    expect(sync.histories['a']!.messages['sent']!.replyTo!.id, quote.id);
    expect(sync.drafts['a'], isEmpty);
    sync.dispose();
    dio.close(force: true);
  });

  test(
    'unavailable originals keep a failed draft and never retry as ordinary text',
    () async {
      final api = ChatAdapter()
        ..handler = (_) async => jsonResponse({
          'code': 'CHAT_REPLY_TARGET_UNAVAILABLE',
        }, status: 404);
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
        ..httpClientAdapter = api;
      final sync = ChatSyncController(dio, () async => false);
      sync.configureSession('u', foreground: false);
      await sync.send('a', '內容', [], replyTo: quote);
      final draft = sync.drafts['a']!.single;
      expect(draft.retryable, isFalse);
      expect(draft.replyTo!.id, quote.id);
      await sync.retrySend('a', draft);
      expect(api.requests, hasLength(1));
      sync.dispose();
      dio.close(force: true);
    },
  );

  test(
    'legacy polling retains live messages without marking them read in context',
    () async {
      final api = ChatAdapter();
      var index = 0;
      api.handler = (_) async =>
          jsonResponse(historyResponse([message('legacy-${index++}')]));
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
        ..httpClientAdapter = api;
      final container = ProviderContainer(
        overrides: [dioProvider.overrideWithValue(dio)],
      );
      final subscription = container.listen(
        chatMessageNotifierProvider,
        (_, _) {},
      );
      final notifier = container.read(chatMessageNotifierProvider.notifier);
      await notifier.loadMessages(chatRoomId: 'a');
      await notifier.loadLatestMessages(
        chatRoomId: 'a',
        canMarkRead: () => false,
      );
      expect(
        container.read(chatMessageNotifierProvider).data!.chatMessages,
        hasLength(2),
      );
      expect(api.requests.where((r) => r.path.endsWith('/read')), isEmpty);
      subscription.close();
      container.dispose();
      dio.close(force: true);
    },
  );

  testWidgets('old backend payloads keep Copy but do not offer Reply', (
    tester,
  ) async {
    final old = Map<String, dynamic>.from(message('old'))
      ..remove('replyToMessageId')
      ..remove('replyTo');
    final parsed = ChatMessage.fromApiResponseMap(old);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatMessageWidget(message: parsed, onReply: (_) {}),
        ),
      ),
    );
    await tester.longPress(find.text(parsed.content));
    await tester.pumpAndSettle();
    expect(find.text('複製'), findsOneWidget);
    expect(find.text('回覆'), findsNothing);
  });

  testWidgets('context discards a response from an expired session', (
    tester,
  ) async {
    final response = Completer<ResponseBody>();
    final api = ChatAdapter()..handler = (_) => response.future;
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
      ..httpClientAdapter = api;
    var current = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatReplyHistoryView(
            dio: dio,
            roomId: 'a',
            targetId: 'original',
            isCurrent: () => current,
            onClose: () {},
            onReply: (_) {},
          ),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    current = false;
    response.complete(
      jsonResponse({
        'messages': [
          {...message('original'), 'content': 'private old-session text'},
        ],
        'targetMessageId': 'original',
        'olderCursor': null,
        'newerCursor': null,
      }),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(find.text('private old-session text'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    dio.close(force: true);
  });

  testWidgets('reply menu and cancelling a quote retain composer text', (
    tester,
  ) async {
    ChatReply? selected;
    final original = ChatMessage.fromApiResponseMap(message('original'));
    String? submitted;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => Column(
              children: [
                ChatMessageWidget(
                  message: original,
                  onReply: (m) =>
                      update(() => selected = ChatReply.fromMessage(m)),
                ),
                ChatInputWidget(
                  disabled: false,
                  replyTo: selected,
                  onCancelReply: () => update(() => selected = null),
                  onSubmit: (text, _) => submitted = text,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '尚未送出的文字');
    await tester.longPress(find.text(original.content));
    await tester.pumpAndSettle();
    await tester.tap(find.text('回覆'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('取消回覆'), findsOneWidget);
    expect(find.text('尚未送出的文字'), findsOneWidget);
    await tester.tap(find.byTooltip('取消回覆'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('取消回覆'), findsNothing);
    expect(find.text('尚未送出的文字'), findsOneWidget);
    expect(submitted, isNull);
  });

  testWidgets(
    'distant quote opens bounded context, pages forward and keeps live SSE separate',
    (tester) async {
      final api = ChatAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
        ..httpClientAdapter = api;
      final sync = ChatSyncController(dio, () async => false);
      final original = {...message('original'), 'content': '遠處原文'};
      api.handler = (request) async {
        if (request.path.endsWith('/list')) {
          return jsonResponse(listResponse([]));
        }
        if (request.path.contains('/around/')) {
          return jsonResponse({
            'messages': [original],
            'targetMessageId': 'original',
            'olderCursor': 'older-boundary',
            'newerCursor': 'newer-boundary',
          });
        }
        if (request.path.contains('/history/')) {
          if (request.queryParameters['after'] != null) {
            return jsonResponse({
              'messages': [message('nearby-newer')],
              'olderCursor': 'ignored',
              'newerCursor': null,
            });
          }
          if (request.queryParameters['before'] != null) {
            return jsonResponse({
              'messages': [message('nearby-older')],
              'olderCursor': null,
              'newerCursor': 'ignored',
            });
          }
          return jsonResponse(
            historyResponse([
              {
                ...replyMessage('latest'),
                'replyTo': {...quote.toMap(), 'contentPreview': '遠處原文'},
              },
            ]),
          );
        }
        if (request.path.endsWith('/read')) {
          return jsonResponse({'messages': []});
        }
        return jsonResponse(room('a'));
      };
      sync.configureSession('u', foreground: true);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            chatSyncProvider.overrideWith((_) => sync),
            dioProvider.overrideWithValue(dio),
          ],
          child: const MaterialApp(
            home: SyncChatroomPage(extra: {'chatRoomId': 'a'}),
          ),
        ),
      );
      for (var i = 0; i < 10 && api.connections.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
      api.event('stream.ready', {'schemaVersion': 1, 'cursor': 'head'});
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '保留草稿');
      await tester.tap(find.text('遠處原文'));
      await tester.pumpAndSettle();
      expect(find.text('回到最新訊息'), findsOneWidget);
      expect(
        api.requests.where((r) => r.path.contains('/around/')).single.path,
        '/api/chatroom/sync/history/a/around/original',
      );
      expect(sync.visibleRoom, isNull);
      final reads = api.requests.where((r) => r.path.endsWith('/read')).length;
      sync.applyEvent('message.created', {
        'chatRoomId': 'a',
        'message': {...message('live-new'), 'senderType': 'seller'},
      });
      await tester.pumpAndSettle();
      expect(sync.histories['a']!.messages.containsKey('live-new'), isTrue);
      expect(sync.histories['a']!.messages.containsKey('original'), isFalse);
      expect(
        api.requests.where((r) => r.path.endsWith('/read')),
        hasLength(reads),
      );
      await tester.ensureVisible(find.text('載入較新訊息'));
      await tester.tap(find.text('載入較新訊息'));
      await tester.pumpAndSettle();
      expect(
        api.requests.where(
          (r) => r.queryParameters['after'] == 'newer-boundary',
        ),
        hasLength(1),
      );
      await tester.ensureVisible(find.text('載入較舊訊息'));
      await tester.tap(find.text('載入較舊訊息'));
      await tester.pumpAndSettle();
      expect(
        api.requests.where(
          (r) => r.queryParameters['before'] == 'older-boundary',
        ),
        hasLength(1),
      );
      await tester.tap(find.text('回到最新訊息'));
      await tester.pumpAndSettle();
      expect(sync.visibleRoom, 'a');
      expect(find.text('保留草稿'), findsOneWidget);
      expect(find.text('你好 live-new'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      dio.close(force: true);
    },
  );
}
