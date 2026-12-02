import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ad_ecommerce/features/chatroom/widget/chat_message_widget.dart';
import 'package:flutter_ad_ecommerce/models/api_enums.dart';
import 'package:flutter_ad_ecommerce/models/chatroom.dart';
import 'package:flutter_test/flutter_test.dart';

ChatMessage message(String content, ChatMessageSenderType sender) =>
    ChatMessage(
      id: 'saved-message',
      chatRoomId: 'room',
      senderType: sender,
      content: content,
      isRead: false,
      createdAt: DateTime(2026, 12, 2),
    );

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> copied;
  setUp(() {
    copied = [];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
  });
  tearDown(
    () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );

  for (final sender in [
    ChatMessageSenderType.user,
    ChatMessageSenderType.seller,
    ChatMessageSenderType.admin,
  ]) {
    testWidgets(
      'copies full $sender message preserving whitespace and newlines',
      (tester) async {
        const content = '  第一行\n第二行\n\n最後一行 😀  ';
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ChatMessageWidget(message: message(content, sender)),
            ),
          ),
        );
        await tester.longPress(find.text(content));
        await tester.pumpAndSettle();
        expect(find.text('複製'), findsOneWidget);
        expect(copied, isEmpty);
        await tester.tap(find.text('複製'));
        await tester.pumpAndSettle();
        expect(copied, [content]);
        expect(find.text('已複製訊息'), findsOneWidget);
      },
    );
  }

  testWidgets('dismissing the menu does not change the clipboard', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatMessageWidget(
            message: message('訊息', ChatMessageSenderType.seller),
          ),
        ),
      ),
    );
    await tester.longPress(find.text('訊息'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();
    expect(find.text('複製'), findsNothing);
    expect(copied, isEmpty);
  });

  testWidgets('empty message placeholder has no copy action', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatMessageWidget(
            message: message('', ChatMessageSenderType.seller),
          ),
        ),
      ),
    );
    await tester.longPress(find.text('無法顯示訊息'));
    await tester.pumpAndSettle();
    expect(find.text('複製'), findsNothing);
    expect(copied, isEmpty);
  });

  testWidgets('reports clipboard failure without showing success', (
    tester,
  ) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'unavailable');
        }
        return null;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatMessageWidget(
            message: message('訊息', ChatMessageSenderType.user),
          ),
        ),
      ),
    );
    await tester.longPress(find.text('訊息'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('複製'));
    await tester.pumpAndSettle();
    expect(find.text('無法複製訊息，請稍後再試。'), findsOneWidget);
    expect(find.text('已複製訊息'), findsNothing);
  });
}
