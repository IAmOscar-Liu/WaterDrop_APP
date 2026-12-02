import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/app_snackbar.dart';
import 'package:flutter_ad_ecommerce/constants/colors.dart';
import 'package:flutter_ad_ecommerce/models/api_enums.dart';
import 'package:flutter_ad_ecommerce/models/chatroom.dart';
import 'package:flutter_ad_ecommerce/router/routes.dart';
import 'package:flutter_ad_ecommerce/utils/file_utils.dart';
import 'package:flutter_ad_ecommerce/utils/formatter.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

class ChatMessageWidget extends StatelessWidget {
  final ChatMessage message;
  const ChatMessageWidget({
    super.key,
    required this.message,
    this.deliveryStatus,
    this.onReply,
    this.onQuoteTap,
    this.highlighted = false,
  });
  final String? deliveryStatus;
  final ValueChanged<ChatMessage>? onReply;
  final ValueChanged<String>? onQuoteTap;
  final bool highlighted;
  bool get _canReply =>
      onReply != null && message.id != 'pending' && message.supportsReplies;

  Future<void> _showActions(BuildContext context, Offset position) async {
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
    final point = overlay.globalToLocal(position);
    final copy = await showMenu<String>(
      context: context,
      color: AppColors.dialogBgColor,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(point.dx, point.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: [
        if (_canReply)
          const PopupMenuItem(
            value: "reply",
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.reply, size: 20, color: AppColors.primaryTextColor),
                SizedBox(width: 12),
                Text("回覆", style: TextStyle(color: AppColors.primaryTextColor)),
              ],
            ),
          ),
        if (message.content.isNotEmpty)
          PopupMenuItem(
            value: "copy",
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.copy_outlined,
                  size: 20,
                  color: AppColors.primaryTextColor,
                ),
                SizedBox(width: 12),
                Text('複製', style: TextStyle(color: AppColors.primaryTextColor)),
              ],
            ),
          ),
      ],
    );
    if (!context.mounted) return;
    if (copy == "reply") {
      onReply?.call(message);
      return;
    }
    if (copy != "copy") return;
    try {
      await Clipboard.setData(ClipboardData(text: message.content));
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        AppSnackBar(
          content: const Text('已複製訊息'),
          kind: AppSnackBarKind.success,
          duration: const Duration(seconds: 2),
        ),
      );
    } on PlatformException {
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        AppSnackBar(
          content: const Text('無法複製訊息，請稍後再試。'),
          kind: AppSnackBarKind.error,
        ),
      );
    }
  }

  List<ChatMessageAttachment> _getValidAttachments() {
    return message.attachments
            ?.where((a) => isAttachmentImage(a) || isAttachmentVideo(a))
            .toList() ??
        [];
  }

  List<ChatMessageAttachment> _getImageAttachments() {
    return message.attachments?.where((a) => isAttachmentImage(a)).toList() ??
        [];
  }

  Widget _buildAttachment(
    BuildContext context,
    ChatMessageAttachment attachment,
    double size,
  ) {
    final imageAttachments = _getImageAttachments();
    if (isAttachmentImage(attachment)) {
      return GestureDetector(
        onTap: () {
          context.push(
            Routes.photoView,
            extra: {
              "urlImages": imageAttachments.map((a) => a.url).toList(),
              "index": imageAttachments.indexWhere(
                (a) => a.id == attachment.id,
              ),
            },
          );
        },
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: size,
            height: size,
            child: CachedNetworkImage(
              imageUrl: attachment.url,
              placeholder: (context, url) =>
                  const Center(child: CircularProgressIndicator()),
              errorWidget: (context, url, error) => const Icon(Icons.error),
              fit: BoxFit.cover,
            ),
          ),
        ),
      );
    } else if (isAttachmentVideo(attachment)) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: size,
          height: size,
          color: Colors.black,
          child: _VideoAttachment(url: attachment.url),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final validAttachments = _getValidAttachments();
    final hasContent = message.content.isNotEmpty;
    final hasAttachments = validAttachments.isNotEmpty;

    // Adjust size based on length of attachment
    final double attachmentSize = validAttachments.length > 1 ? 120.0 : 200.0;

    return ColoredBox(
      color: highlighted
          ? AppColors.warningColor.withValues(alpha: 0.12)
          : Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
        child: Column(
          crossAxisAlignment: message.senderType != ChatMessageSenderType.user
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.end,
          children: [
            Padding(
              padding: EdgeInsetsGeometry.symmetric(vertical: 4, horizontal: 4),
              child: Text(
                Formatter.formatDateTime(message.createdAt),
                style: TextStyle(color: AppColors.mutedTextColor, fontSize: 14),
              ),
            ),
            if (message.replyTo != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: ChatQuoteWidget(
                  reply: message.replyTo!,
                  onTap: message.replyTo!.available
                      ? () => onQuoteTap?.call(message.replyTo!.id)
                      : null,
                ),
              ),
            if (hasContent || (!hasContent && !hasAttachments))
              GestureDetector(
                onLongPressStart: hasContent || _canReply
                    ? (details) => _showActions(context, details.globalPosition)
                    : null,
                child: Container(
                  margin: hasAttachments
                      ? const EdgeInsets.only(bottom: 4)
                      : null,
                  padding: const EdgeInsets.all(12),
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.of(context).size.width * 0.85,
                  ),
                  decoration: BoxDecoration(
                    border: highlighted
                        ? Border.all(color: AppColors.warningColor, width: 2)
                        : null,
                    color:
                        (message.senderType == ChatMessageSenderType.admin ||
                            message.senderType == ChatMessageSenderType.seller)
                        ? AppColors.mutedTextColor
                        : AppColors.infoColor,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    hasContent ? message.content : "無法顯示訊息",
                    style: const TextStyle(color: AppColors.primaryTextColor),
                  ),
                ),
              ),
            if (hasAttachments)
              GestureDetector(
                onLongPressStart: !_canReply
                    ? null
                    : (details) =>
                          _showActions(context, details.globalPosition),
                child: Container(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.of(context).size.width * 0.85,
                  ),
                  child: Wrap(
                    spacing: 2,
                    runSpacing: 2,
                    children: validAttachments
                        .map(
                          (a) => KeyedSubtree(
                            key: ValueKey('${a.id}:${a.url}'),
                            child: _buildAttachment(context, a, attachmentSize),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ),
            if (message.senderType != ChatMessageSenderType.admin &&
                message.senderType != ChatMessageSenderType.seller &&
                (message.id == "pending" || message.isRead))
              Padding(
                padding: EdgeInsetsGeometry.only(top: 4, right: 8),
                child: Text(
                  deliveryStatus ?? (message.id == "pending" ? "發送中" : "已讀"),
                  style: TextStyle(
                    color: AppColors.mutedTextColor,
                    fontSize: 14,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class ChatQuoteWidget extends StatelessWidget {
  const ChatQuoteWidget({
    super.key,
    required this.reply,
    this.onTap,
    this.onCancel,
  });
  final ChatReply reply;
  final VoidCallback? onTap, onCancel;
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.8,
      ),
      margin: const EdgeInsets.only(bottom: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 6, bottom: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.reply_rounded,
                  size: 16,
                  color: AppColors.secondaryTextColor,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    '回覆 ${reply.senderLabel}',
                    style: const TextStyle(
                      color: AppColors.secondaryTextColor,
                      fontSize: 13,
                    ),
                  ),
                ),
                if (onCancel != null)
                  IconButton(
                    onPressed: onCancel,
                    tooltip: '取消回覆',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(
                      Icons.close,
                      size: 18,
                      color: AppColors.primaryTextColor,
                    ),
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.containerBgColor,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              reply.preview,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.secondaryTextColor,
                fontSize: 14,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _VideoAttachment extends StatefulWidget {
  final String url;
  const _VideoAttachment({required this.url});

  @override
  State<_VideoAttachment> createState() => _VideoAttachmentState();
}

class _VideoAttachmentState extends State<_VideoAttachment>
    with AutomaticKeepAliveClientMixin {
  late VideoPlayerController _videoPlayerController;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _initializePlayer();
  }

  Future<void> _initializePlayer() async {
    _videoPlayerController = VideoPlayerController.networkUrl(
      Uri.parse(widget.url),
    );
    await _videoPlayerController.initialize();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _videoPlayerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_videoPlayerController.value.isInitialized) {
      return GestureDetector(
        onTap: () {
          context.push(Routes.fullScreenVideoPlayerPage, extra: widget.url);
        },
        child: Stack(
          alignment: Alignment.center,
          children: [
            FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: _videoPlayerController.value.size.width,
                height: _videoPlayerController.value.size.height,
                child: VideoPlayer(_videoPlayerController),
              ),
            ),
            Container(
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.5),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.play_arrow,
                color: Colors.white,
                size: 50,
              ),
            ),
          ],
        ),
      );
    } else {
      return const SizedBox(
        height: 150,
        child: Center(child: CircularProgressIndicator()),
      );
    }
  }
}
