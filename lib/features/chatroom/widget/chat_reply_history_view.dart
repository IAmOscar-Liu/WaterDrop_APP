import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_ad_ecommerce/constants/colors.dart';
import 'package:flutter_ad_ecommerce/models/chatroom.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/page_status.dart';
import 'package:flutter_ad_ecommerce/utils/app_failure.dart';
import 'chat_message_widget.dart';

/// A bounded, separately paged historical view. Live SSE history stays untouched.
class ChatReplyHistoryView extends StatefulWidget {
  const ChatReplyHistoryView({
    super.key,
    required this.dio,
    required this.roomId,
    required this.targetId,
    required this.isCurrent,
    required this.onClose,
    required this.onReply,
  });
  final Dio dio;
  final String roomId, targetId;
  final bool Function() isCurrent;
  final VoidCallback onClose;
  final ValueChanged<ChatMessage> onReply;
  @override
  State<ChatReplyHistoryView> createState() => _ChatReplyHistoryViewState();
}

class _ChatReplyHistoryViewState extends State<ChatReplyHistoryView> {
  final _scroll = ScrollController();
  final _keys = <String, GlobalKey>{};
  final _messages = <String, ChatMessage>{};
  CancelToken? _request;
  Timer? _highlightTimer;
  int _generation = 0;
  String? _older, _newer, _highlight;
  late String _target;
  bool _loading = true;
  AppFailure? _error;
  String? _failedDirection;

  @override
  void initState() {
    super.initState();
    _target = widget.targetId;
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant ChatReplyHistoryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.targetId != widget.targetId ||
        oldWidget.roomId != widget.roomId) {
      _target = widget.targetId;
      unawaited(_load());
    }
  }

  Future<void> _load({String? direction}) async {
    if (!widget.isCurrent()) return;
    final cursor = direction == 'before' ? _older : _newer;
    if (direction != null && cursor == null) return;
    final generation = ++_generation;
    _request?.cancel();
    final request = _request = CancelToken();
    // Keep a rendered message stationary when adding nearby history.
    String? anchor;
    double? anchorY;
    for (final entry in _keys.entries) {
      final box = entry.value.currentContext?.findRenderObject();
      if (box is RenderBox &&
          box.hasSize &&
          box.localToGlobal(Offset.zero).dy >= 100 &&
          box.localToGlobal(Offset.zero).dy <
              MediaQuery.sizeOf(context).height - 100) {
        anchor = entry.key;
        anchorY = box.localToGlobal(Offset.zero).dy;
        break;
      }
    }
    setState(() {
      _loading = true;
      _error = null;
      _failedDirection = direction;
      if (direction == null) {
        _messages.clear();
        _keys.clear();
      }
    });
    try {
      final response = await widget.dio.get(
        direction == null
            ? '/api/chatroom/sync/history/${widget.roomId}/around/$_target'
            : '/api/chatroom/sync/history/${widget.roomId}',
        queryParameters: {
          'limit': 20,
          if (direction != null) direction: cursor,
        },
        cancelToken: request,
      );
      if (!mounted || !widget.isCurrent() || generation != _generation) return;
      final body = response.data;
      if (body is! Map || body['success'] != true || body['data'] is! Map) {
        throw const FormatException('Invalid history response');
      }
      final data = body['data'] as Map;
      final rows = (data['messages'] as List)
          .map(
            (row) =>
                ChatMessage.fromApiResponseMap(Map<String, dynamic>.from(row)),
          )
          .toList();
      if (rows.any((row) => row.chatRoomId != widget.roomId) ||
          (direction == null && !rows.any((row) => row.id == _target))) {
        throw const FormatException('Invalid target window');
      }
      setState(() {
        for (final row in rows) {
          _messages[row.id] = row;
        }
        if (direction != 'after') _older = data['olderCursor'] as String?;
        if (direction != 'before') _newer = data['newerCursor'] as String?;
        _loading = false;
        if (direction == null) _highlight = _target;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || generation != _generation) return;
        final target =
            _keys[direction == null ? _target : anchor]?.currentContext;
        if (target != null) {
          final box = target.findRenderObject();
          if (direction != null &&
              anchorY != null &&
              box is RenderBox &&
              _scroll.hasClients) {
            final delta = box.localToGlobal(Offset.zero).dy - anchorY;
            _scroll.jumpTo(
              (_scroll.offset + delta).clamp(
                _scroll.position.minScrollExtent,
                _scroll.position.maxScrollExtent,
              ),
            );
          } else if (direction == null) {
            unawaited(Scrollable.ensureVisible(target, alignment: 0.35));
          }
        }
      });
      if (direction == null) {
        _highlightTimer?.cancel();
        _highlightTimer = Timer(const Duration(seconds: 2), () {
          if (mounted) setState(() => _highlight = null);
        });
      }
    } catch (error) {
      if (mounted &&
          widget.isCurrent() &&
          generation == _generation &&
          !request.isCancelled) {
        setState(() {
          _loading = false;
          _error = AppFailure.from(error);
        });
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    _request?.cancel();
    _highlightTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final messages = _messages.values.toList()
      ..sort((a, b) {
        final time = a.createdAt.compareTo(b.createdAt);
        return time != 0 ? time : a.id.compareTo(b.id);
      });
    return Column(
      children: [
        TextButton.icon(
          onPressed: widget.onClose,
          icon: const Icon(Icons.arrow_downward),
          label: const Text('回到最新訊息'),
        ),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(8),
            child: TextButton(
              onPressed: () => _load(direction: _failedDirection),
              child: const Text('無法載入原訊息，點此重試'),
            ),
          ),
        Expanded(
          child: _messages.isEmpty && _error != null
              ? PageError(_error!, message: '原訊息無法顯示', onRetry: () => _load())
              : SingleChildScrollView(
                  controller: _scroll,
                  child: Column(
                    children: [
                      if (_older != null)
                        TextButton(
                          onPressed: _loading
                              ? null
                              : () => _load(direction: 'before'),
                          child: const Text('載入較舊訊息'),
                        ),
                      for (final message in messages)
                        Container(
                          key: _keys.putIfAbsent(message.id, GlobalKey.new),
                          color: _highlight == message.id
                              ? AppColors.warningColor.withValues(alpha: 0.15)
                              : null,
                          child: ChatMessageWidget(
                            message: message,
                            highlighted: _highlight == message.id,
                            onReply: widget.onReply,
                            onQuoteTap: (id) {
                              _target = id;
                              unawaited(_load());
                            },
                          ),
                        ),
                      if (_newer != null)
                        TextButton(
                          onPressed: _loading
                              ? null
                              : () => _load(direction: 'after'),
                          child: const Text('載入較新訊息'),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}
