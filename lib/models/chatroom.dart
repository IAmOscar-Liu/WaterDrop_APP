import 'package:flutter_ad_ecommerce/models/api_enums.dart';
import 'package:flutter_ad_ecommerce/models/product.dart';
import 'package:flutter_ad_ecommerce/utils/parse_utils.dart';

// ignore_for_file: public_member_api_docs, sort_constructors_first
class Chatroom {
  final int version;
  final bool listVisible;
  final DateTime? lastActivityAt;
  final String id;
  final String userId;
  final String? accountId;
  final String? productId;
  final String? productVariantId;
  final String? orderId;
  final ChatRoomStatus status;

  final Product? product;
  final ProductVariant? variant;
  final int? totalUnread;
  final ChatMessage? lastMessage;
  final ChatRoomOrder? order;

  final DateTime? createdAt;
  final DateTime? updatedAt;

  Chatroom({
    this.version = 0,
    this.listVisible = true,
    this.lastActivityAt,
    required this.id,
    required this.userId,
    this.accountId,
    this.productId,
    this.productVariantId,
    this.orderId,
    this.status = ChatRoomStatus.inactive,
    this.product,
    this.variant,
    this.totalUnread,
    this.lastMessage,
    this.order,
    this.createdAt,
    this.updatedAt,
  });

  String? get variantDisplayName {
    String? label(ProductVariant? value) {
      final name = value?.name?.trim();
      if (name != null && name.isNotEmpty) return name;
      final options = value?.optionValues.values
          .map((entry) => entry?.toString().trim() ?? '')
          .where((entry) => entry.isNotEmpty)
          .join(' / ');
      return options == null || options.isEmpty ? null : options;
    }

    final candidates = [
      product?.variantName,
      label(variant),
      label(product?.variant),
    ];
    for (final value in candidates) {
      if (value != null && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  Chatroom copyWith({
    String? id,
    String? userId,
    String? accountId,
    String? productId,
    String? productVariantId,
    String? orderId,
    ChatRoomStatus? status,
    Product? product,
    ProductVariant? variant,
    int? totalUnread,
    ChatMessage? lastMessage,
    ChatRoomOrder? order,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Chatroom(
      version: version,
      listVisible: listVisible,
      lastActivityAt: lastActivityAt,
      id: id ?? this.id,
      userId: userId ?? this.userId,
      accountId: accountId ?? this.accountId,
      productId: productId ?? this.productId,
      productVariantId: productVariantId ?? this.productVariantId,
      orderId: orderId ?? this.orderId,
      status: status ?? this.status,
      product: product ?? this.product,
      variant: variant ?? this.variant,
      totalUnread: totalUnread ?? this.totalUnread,
      lastMessage: lastMessage ?? this.lastMessage,
      order: order ?? this.order,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'userId': userId,
      'accountId': accountId,
      'productId': productId,
      'productVariantId': productVariantId,
      'orderId': orderId,
      'status': status.wireValue,
      'createdAt': createdAt?.millisecondsSinceEpoch,
      'updatedAt': updatedAt?.millisecondsSinceEpoch,
    };
  }

  factory Chatroom.fromApiResponseMap(Map<String, dynamic> map) {
    return Chatroom(
      version: ParseUtils.parseInt(map['version']) ?? 0,
      listVisible: map['listVisible'] != false,
      lastActivityAt: ParseUtils.parseDateTime(map['lastActivityAt']),
      id: ParseUtils.parseString(map['id']) ?? "",
      userId: ParseUtils.parseString(map['userId']) ?? "",
      accountId: ParseUtils.parseString(map['accountId']),
      productId: ParseUtils.parseString(map['productId']),
      productVariantId: ParseUtils.parseString(map['productVariantId']),
      orderId: ParseUtils.parseString(map['orderId']),
      status: ChatRoomStatus.fromWire(ParseUtils.parseString(map['status'])),
      product: map['product'] is Map
          ? Product.fromApiResponseMap(map['product'])
          : null,
      variant: map['variant'] is Map
          ? ProductVariant.fromApiResponseMap(map['variant'])
          : null,
      totalUnread: ParseUtils.parseInt(map['totalUnread']),
      lastMessage: map['lastMessage'] is Map
          ? ChatMessage.fromApiResponseMap(map['lastMessage'])
          : null,
      order: map['order'] is Map
          ? ChatRoomOrder.fromApiResponseMap(map['order'])
          : null,
      createdAt: ParseUtils.parseDateTime(map['createdAt']),
      updatedAt: ParseUtils.parseDateTime(map['updatedAt']),
    );
  }
}

class ChatReply {
  const ChatReply({
    required this.id,
    this.senderType,
    this.contentPreview = '',
    this.attachmentCount = 0,
    this.attachmentKind,
    this.available = true,
  });
  final String id;
  final ChatMessageSenderType? senderType;
  final String contentPreview;
  final int attachmentCount;
  final String? attachmentKind;
  final bool available;
  String get senderLabel => senderType == ChatMessageSenderType.user
      ? '你'
      : senderType == ChatMessageSenderType.seller
      ? '賣家'
      : '客服';
  String get preview => !available
      ? '原訊息無法顯示'
      : contentPreview.isNotEmpty
      ? contentPreview
      : attachmentKind == 'image'
      ? '圖片'
      : attachmentKind == 'video'
      ? '影片'
      : '附件';
  factory ChatReply.fromMap(Map<String, dynamic> map) => ChatReply(
    id: map['id'] as String? ?? '',
    senderType: map['senderType'] == null
        ? null
        : ChatMessageSenderType.fromWire(map['senderType']),
    contentPreview: map['contentPreview'] as String? ?? '',
    attachmentCount: ParseUtils.parseInt(map['attachmentCount']) ?? 0,
    attachmentKind: map['attachmentKind'] as String?,
    available: map['available'] == true,
  );
  factory ChatReply.fromMessage(ChatMessage message) {
    final attachments = message.attachments ?? [];
    final mime = attachments.isEmpty ? '' : attachments.first.mimeType ?? '';
    return ChatReply(
      id: message.id,
      senderType: message.senderType,
      contentPreview: String.fromCharCodes(message.content.runes.take(200)),
      attachmentCount: attachments.length,
      attachmentKind: attachments.isEmpty
          ? null
          : mime.startsWith('image/')
          ? 'image'
          : mime.startsWith('video/')
          ? 'video'
          : 'file',
    );
  }
  Map<String, dynamic> toMap() => {
    'id': id,
    'senderType': senderType?.wireValue,
    'contentPreview': contentPreview,
    'attachmentCount': attachmentCount,
    'attachmentKind': attachmentKind,
    'available': available,
  };
}

class ChatMessage {
  final String? clientMessageId;
  final int version;
  final String id;
  final String chatRoomId;
  final ChatMessageSenderType senderType;
  final String content;
  final String? replyToMessageId;
  final ChatReply? replyTo;
  final bool supportsReplies;
  final List<ChatMessageAttachment>? attachments;
  final bool isRead;
  final DateTime createdAt;

  ChatMessage({
    this.clientMessageId,
    this.replyToMessageId,
    this.replyTo,
    this.supportsReplies = true,
    this.version = 0,
    required this.id,
    required this.chatRoomId,
    required this.senderType,
    required this.content,
    this.attachments,
    required this.isRead,
    required this.createdAt,
  });

  ChatMessage copyWith({
    int? version,
    String? id,
    String? chatRoomId,
    ChatMessageSenderType? senderType,
    String? content,
    List<ChatMessageAttachment>? attachments,
    bool? isRead,
    DateTime? createdAt,
  }) {
    return ChatMessage(
      clientMessageId: clientMessageId,
      version: version ?? this.version,
      id: id ?? this.id,
      chatRoomId: chatRoomId ?? this.chatRoomId,
      senderType: senderType ?? this.senderType,
      content: content ?? this.content,
      replyToMessageId: replyToMessageId,
      replyTo: replyTo,
      supportsReplies: supportsReplies,
      attachments: attachments ?? this.attachments,
      isRead: isRead ?? this.isRead,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'chatRoomId': chatRoomId,
      'senderType': senderType.wireValue,
      'content': content,
      if (supportsReplies) 'replyToMessageId': replyToMessageId,
      if (supportsReplies) 'replyTo': replyTo?.toMap(),
      'isRead': isRead,
      'createdAt': createdAt.millisecondsSinceEpoch,
    };
  }

  factory ChatMessage.pending({required String content, ChatReply? replyTo}) {
    return ChatMessage(
      id: "pending",
      replyToMessageId: replyTo?.id,
      replyTo: replyTo,
      chatRoomId: "",
      senderType: ChatMessageSenderType.user,
      content: content,
      isRead: false,
      createdAt: DateTime.now(),
    );
  }

  factory ChatMessage.fromApiResponseMap(Map<String, dynamic> map) {
    return ChatMessage(
      clientMessageId: ParseUtils.parseString(map['clientMessageId']),
      version: ParseUtils.parseInt(map['version']) ?? 0,
      id: ParseUtils.parseString(map['id']) ?? "",
      chatRoomId: ParseUtils.parseString(map['chatRoomId']) ?? "",
      senderType: ChatMessageSenderType.fromWire(
        ParseUtils.parseString(map['senderType']),
      ),
      content: ParseUtils.parseString(map['content']) ?? "",
      replyToMessageId: map['replyToMessageId'] as String?,
      supportsReplies: map.containsKey('replyToMessageId'),
      replyTo: map['replyTo'] is Map
          ? ChatReply.fromMap(Map<String, dynamic>.from(map['replyTo']))
          : null,
      attachments: map["attachments"] is List
          ? List.generate(
              map["attachments"].length,
              (index) => ChatMessageAttachment.fromApiResponseMap(
                map["attachments"][index],
              ),
            )
          : null,
      isRead: map['isRead'] == true,
      createdAt: ParseUtils.parseDateTime(map['createdAt']) ?? DateTime.now(),
    );
  }
}

// "id": "3fa85f64-5717-4562-b3fc-2c963f66afa6",
// "name": "string",
// "createdAt": "2026-01-09T08:54:23.884Z",
// "updatedAt": "2026-01-09T08:54:23.884Z",
// "size": 0,
// "chatMessageId": "3fa85f64-5717-4562-b3fc-2c963f66afa6",
// "url": "string",
// "type": "string"

class ChatMessageAttachment {
  final String id;
  final String url;
  final String? name;
  final String? mimeType;
  final double? size;
  final DateTime createdAt;
  final DateTime updatedAt;

  ChatMessageAttachment({
    required this.id,
    required this.url,
    this.name,
    this.mimeType,
    this.size,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ChatMessageAttachment.fromApiResponseMap(Map<String, dynamic> map) {
    return ChatMessageAttachment(
      id: ParseUtils.parseString(map['id']) ?? "",
      url: ParseUtils.parseString(map['url']) ?? "",
      name: ParseUtils.parseString(map['name']),
      mimeType: ParseUtils.parseString(map['mimeType']),
      size: ParseUtils.parseDouble(map['size']),
      createdAt: ParseUtils.parseDateTime(map['createdAt']) ?? DateTime.now(),
      updatedAt: ParseUtils.parseDateTime(map['updatedAt']) ?? DateTime.now(),
    );
  }
}

class ChatMessagePagination {
  List<ChatMessage> chatMessages;
  int total;
  int page;
  int limit;
  int totalPages;

  ChatMessagePagination({
    required this.chatMessages,
    required this.total,
    required this.page,
    required this.limit,
    required this.totalPages,
  });

  ChatMessagePagination copyWith({
    List<ChatMessage>? chatMessages,
    int? total,
    int? page,
    int? limit,
    int? totalPages,
  }) {
    return ChatMessagePagination(
      chatMessages: chatMessages ?? this.chatMessages,
      total: total ?? this.total,
      page: page ?? this.page,
      limit: limit ?? this.limit,
      totalPages: totalPages ?? this.totalPages,
    );
  }
}

// "order": {
//   "id": "0357ef7d-8e8a-47ee-8b64-b8450d32db3a",
//   "orderStatus": "paid",
//   "merchantTradeNo": "ed337ebb175c8518e3fd",
//   "totalAmount": 3000,
//   "discountCoin": 0,
//   "delivery": {
//     "RtnCode": "300",
//     "RtnMsg": "訂單處理中(綠界已收到訂單資料)"
//   }
// }

class ChatRoomOrder {
  final String id;
  final OrderStatus orderStatus;
  final String merchantTradeNo;
  final double totalAmount;
  final double discountCoin;
  final ChatRoomOrderDelivery? delivery;

  ChatRoomOrder({
    required this.id,
    required this.orderStatus,
    required this.merchantTradeNo,
    required this.totalAmount,
    required this.discountCoin,
    this.delivery,
  });

  factory ChatRoomOrder.fromApiResponseMap(Map<String, dynamic> map) {
    return ChatRoomOrder(
      id: ParseUtils.parseString(map['id']) ?? "",
      orderStatus: OrderStatus.fromWire(
        ParseUtils.parseString(map['orderStatus']),
      ),
      merchantTradeNo: ParseUtils.parseString(map['merchantTradeNo']) ?? "",
      totalAmount: ParseUtils.parseDouble(map['totalAmount']) ?? 0,
      discountCoin: ParseUtils.parseDouble(map['discountCoin']) ?? 0,
      delivery: map['delivery'] is Map
          ? ChatRoomOrderDelivery.fromApiResponseMap(map['delivery'])
          : null,
    );
  }
}

class ChatRoomOrderDelivery {
  final String id;
  final String merchantTradeNo;
  final DeliveryLogisticsType logisticsType;
  final String? logisticsSubType;
  final DeliveryStatus status;
  final String rtnCode;
  final String rtnMsg;

  ChatRoomOrderDelivery({
    required this.id,
    required this.merchantTradeNo,
    required this.logisticsType,
    this.logisticsSubType,
    required this.status,
    required this.rtnCode,
    required this.rtnMsg,
  });

  factory ChatRoomOrderDelivery.fromApiResponseMap(Map<String, dynamic> map) {
    return ChatRoomOrderDelivery(
      id: ParseUtils.parseString(map['id']) ?? "",
      merchantTradeNo: ParseUtils.parseString(map['merchantTradeNo']) ?? "",
      logisticsType: DeliveryLogisticsType.fromWire(
        ParseUtils.parseString(map['LogisticsType']),
      ),
      logisticsSubType: ParseUtils.parseString(map['LogisticsSubType']),
      status: DeliveryStatus.fromWire(ParseUtils.parseString(map['status'])),
      rtnCode: ParseUtils.parseString(map['RtnCode']) ?? "",
      rtnMsg: ParseUtils.parseString(map['RtnMsg']) ?? "",
    );
  }
}
