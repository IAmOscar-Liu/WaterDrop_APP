import 'package:flutter_ad_ecommerce/provider/account_provider.dart';
import 'package:flutter_ad_ecommerce/features/chatroom/widget/chat_reply_history_view.dart';
import 'package:flutter_ad_ecommerce/provider/dio_provider.dart';
import 'dart:async';
import 'package:flutter_ad_ecommerce/constants/app_constants.dart';
import 'package:flutter_ad_ecommerce/pages/sync_chatroom_page.dart';
import 'dart:developer';

import 'package:flutter/material.dart';
import 'package:flutter_ad_ecommerce/features/chatroom/widget/chat_input_widget.dart';
import 'package:flutter_ad_ecommerce/features/chatroom/widget/chat_message_widget.dart';
import 'package:flutter_ad_ecommerce/models/api_enums.dart';
import 'package:flutter_ad_ecommerce/models/chatroom.dart';
import 'package:flutter_ad_ecommerce/provider/chat_message_provider.dart';
import 'package:flutter_ad_ecommerce/provider/system_provider.dart';
import 'package:flutter_ad_ecommerce/shared/layouts/app_scaffold.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/page_status.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/simple_app_bar.dart';
import 'package:flutter_ad_ecommerce/utils/parse_utils.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

class ChatroomPage extends StatelessWidget {
  const ChatroomPage({super.key, required this.extra});
  final dynamic extra;
  @override
  Widget build(BuildContext context) => AppConstants.chatSseEnabled
      ? SyncChatroomPage(extra: extra)
      : LegacyChatroomPage(extra: extra);
}

class LegacyChatroomPage extends ConsumerStatefulWidget {
  const LegacyChatroomPage({super.key, required this.extra});
  final dynamic extra;

  @override
  ConsumerState<LegacyChatroomPage> createState() => _ChatroomPageState();
}

class _ChatroomPageState extends ConsumerState<LegacyChatroomPage> {
  String? _errorMsg;
  Chatroom? _chatroom;
  ChatReply? _replyTo;
  String? _contextTarget;
  String? _ownerId;

  Timer? _periodicMessagePoolingTimer;

  @override
  void initState() {
    super.initState();
    _ownerId = ref.read(accountNotifierProvider).id;

    if (widget.extra["chatRoom"] != null) {
      Future.delayed(Duration.zero, () async {
        setState(() {
          _chatroom = widget.extra["chatRoom"];
        });
        ref.read(chatMessageNotifierProvider.notifier).reset();
        _loadChatMessages(chatRoomId: _chatroom!.id);
      });
    } else if (widget.extra['chatRoomId'] != null) {
      _initChatRoomByChatRoomId(widget.extra['chatRoomId']);
    } else if (widget.extra is! Map || widget.extra['userId'] == null) {
      // If data is missing, pop immediately
      WidgetsBinding.instance.addPostFrameCallback((_) => context.pop());
    } else {
      _initChatRoom(
        userId: widget.extra['userId'],
        accountId: widget.extra['accountId'],
        productId: widget.extra['productId'],
        productVariantId: widget.extra['productVariantId'],
        orderId: widget.extra['orderId'],
      );
    }
  }

  Future<void> _initChatRoom({
    required String userId,
    String? accountId,
    String? productId,
    String? productVariantId,
    String? orderId,
  }) async {
    Future.delayed(Duration.zero, () async {
      final result = await ref
          .read(chatMessageNotifierProvider.notifier)
          .initChatroom(
            userId: userId,
            accountId: accountId,
            productId: productId,
            productVariantId: productVariantId,
            orderId: orderId,
          );
      if (result.isFailure) {
        setState(() {
          _errorMsg = result.error;
        });
        return;
      }
      setState(() {
        _chatroom = result.data;
      });
      _loadChatMessages(chatRoomId: result.data!.id);
    });
  }

  Future<void> _initChatRoomByChatRoomId(String chatRoomId) async {
    Future.delayed(Duration.zero, () async {
      final result = await ref
          .read(chatMessageNotifierProvider.notifier)
          .getChatroomById(chatRoomId);
      if (result.isFailure) {
        setState(() {
          _errorMsg = result.error;
        });
        return;
      }
      setState(() {
        _chatroom = result.data;
      });
      _loadChatMessages(chatRoomId: result.data!.id);
    });
  }

  void _loadChatMessages({required String chatRoomId}) {
    ref
        .read(chatMessageNotifierProvider.notifier)
        .loadMessages(
          chatRoomId: chatRoomId,
          onSuccess: () {
            _poolLatestMessages(chatRoomId: chatRoomId);
            _markMessageAsRead(chatRoomId: chatRoomId);
          },
        );
    ref.read(systemNotifierProvider.notifier).setCurrentChatRoomId(chatRoomId);
  }

  void _markMessageAsRead({required String chatRoomId}) {
    Future.delayed(Duration.zero, () async {
      if (!mounted || _contextTarget != null) return;
      ref
          .read(chatMessageNotifierProvider.notifier)
          .markMessageAsRead(chatRoomId: chatRoomId);
    });
  }

  void _poolLatestMessages({required String chatRoomId}) {
    Future.delayed(Duration.zero, () async {
      log("start pooling latest messages for roomId: $chatRoomId");
      _periodicMessagePoolingTimer?.cancel();
      _periodicMessagePoolingTimer = Timer.periodic(Duration(seconds: 15), (
        timer,
      ) {
        ref
            .read(chatMessageNotifierProvider.notifier)
            .loadLatestMessages(
              chatRoomId: chatRoomId,
              canMarkRead: () => mounted && _contextTarget == null,
            );
      });
    });
  }

  void _openQuote(String id) {
    setState(() => _contextTarget = id);
    ref.read(systemNotifierProvider.notifier).setCurrentChatRoomId(null);
  }

  void _returnToLatest() {
    setState(() => _contextTarget = null);
    final id = _chatroom?.id;
    if (id != null) {
      ref.read(systemNotifierProvider.notifier).setCurrentChatRoomId(id);
      _markMessageAsRead(chatRoomId: id);
    }
  }

  String get _appBarTitle {
    final extraTitle = widget.extra is Map
        ? ParseUtils.parseString(widget.extra['title'])
        : null;
    return extraTitle ?? _chatroom?.product?.name ?? '聊天室';
  }

  String? get _appBarSubtitle {
    final variantName =
        _chatroom?.variantDisplayName ??
        (widget.extra is Map && widget.extra['chatRoom'] is Chatroom
            ? (widget.extra['chatRoom'] as Chatroom).variantDisplayName
            : null) ??
        (widget.extra is Map
            ? ParseUtils.parseString(widget.extra['variantName'])?.trim()
            : null);
    if (variantName == null || variantName.isEmpty) return null;
    return variantName;
  }

  Widget _buildLayout({required Widget child}) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        ref.read(systemNotifierProvider.notifier).setCurrentChatRoomId(null);
      },
      child: AppScaffold(
        resizeToAvoidBottomInset: true,
        appBar: SimpleAppBar(title: _appBarTitle, subtitle: _appBarSubtitle),
        dismissKeyboardOnTap: true,
        body: child,
      ),
    );
  }

  @override
  void dispose() {
    _periodicMessagePoolingTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chatMessageProvider = ref.watch(chatMessageNotifierProvider);
    final owner = ref.watch(
      accountNotifierProvider.select((account) => account.id),
    );
    if (_ownerId != owner) {
      _ownerId = owner;
      _replyTo = null;
      _contextTarget = null;
    }

    if (_errorMsg != null || chatMessageProvider.hasError) {
      return _buildLayout(
        child: PageError(
          chatMessageProvider.error ?? _errorMsg,
          onRetry: () {
            if (_chatroom != null) {
              setState(() => _errorMsg = null);
              _loadChatMessages(chatRoomId: _chatroom!.id);
            }
          },
        ),
      );
    }

    if (_chatroom == null ||
        chatMessageProvider.isInitial ||
        chatMessageProvider.isLoading) {
      return _buildLayout(child: PageLoading('載入訊息中......'));
    }

    final List<ChatMessage> chatMessages =
        chatMessageProvider.data?.chatMessages ?? [];

    return _buildLayout(
      child: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _contextTarget != null
                  ? ChatReplyHistoryView(
                      dio: ref.read(dioProvider),
                      roomId: _chatroom!.id,
                      targetId: _contextTarget!,
                      isCurrent: () =>
                          mounted &&
                          ref.read(accountNotifierProvider).id == owner,
                      onClose: _returnToLatest,
                      onReply: (message) => setState(
                        () => _replyTo = ChatReply.fromMessage(message),
                      ),
                    )
                  : ListView.builder(
                      padding: EdgeInsets.only(top: 16),
                      reverse: true,
                      itemCount: chatMessages.length,
                      itemBuilder: (context, index) {
                        final message = chatMessages[index];
                        return Align(
                          alignment:
                              message.senderType != ChatMessageSenderType.user
                              ? Alignment.centerLeft
                              : Alignment.centerRight,
                          child: ChatMessageWidget(
                            message: message,
                            onReply: (target) => setState(
                              () => _replyTo = ChatReply.fromMessage(target),
                            ),
                            onQuoteTap: _openQuote,
                          ),
                        );
                      },
                    ),
            ),
            ChatInputWidget(
              key: const ValueKey('chat-composer'),
              replyTo: _replyTo,
              onCancelReply: () => setState(() => _replyTo = null),
              disabled:
                  chatMessageProvider.isProcessing ||
                  chatMessageProvider.isFetching,
              onSubmit: (value, files) {
                final reply = _replyTo;
                if (_contextTarget != null) _returnToLatest();
                setState(() {
                  _replyTo = null;
                  _contextTarget = null;
                });
                _periodicMessagePoolingTimer?.cancel();
                ref
                    .read(chatMessageNotifierProvider.notifier)
                    .sendMessage(
                      chatRoomId: _chatroom!.id,
                      senderType: ChatMessageSenderType.user,
                      content: value,
                      replyTo: reply,
                      files: files,
                      onCompleted: () =>
                          _poolLatestMessages(chatRoomId: _chatroom!.id),
                    );
                FocusScope.of(context).unfocus();
              },
            ),
          ],
        ),
      ),
    );
  }
}
