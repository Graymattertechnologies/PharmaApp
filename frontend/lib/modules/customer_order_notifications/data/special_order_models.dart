/// DTOs for `/stores/{store_id}/special-orders` (backend module
/// `customer_order_notifications`). Same style as `lib/api/models.dart`:
/// immutable classes with `fromJson`, snake_case JSON keys.
library;

enum MessageKind {
  orderPlaced('order_placed'),
  etaUpdate('eta_update'),
  readyToCollect('ready_to_collect');

  const MessageKind(this.wire);
  final String wire;

  static MessageKind? fromWire(String? value) {
    for (final kind in MessageKind.values) {
      if (kind.wire == value) return kind;
    }
    return null;
  }
}

/// Order lifecycle: ordered -> eta_shared -> ready -> collected (or cancelled).
const orderStatuses = ['ordered', 'eta_shared', 'ready', 'collected', 'cancelled'];

/// Medicine lifecycle on an order.
const itemStatuses = ['ordered', 'arrived', 'verified', 'delayed', 'collected', 'cancelled'];

/// Medicines that need nothing more: handed over, or no longer wanted.
bool isDoneItemStatus(String status) => status == 'collected' || status == 'cancelled';

bool isClosedStatus(String status) => status == 'collected' || status == 'cancelled';

class SpecialOrderItem {
  const SpecialOrderItem({
    required this.id,
    required this.medicineId,
    required this.medicineName,
    required this.quantity,
    required this.unit,
    required this.status,
    required this.etaDays,
    required this.expectedDate,
    required this.delayNote,
  });

  final String id;
  final String? medicineId;
  final String medicineName;
  final int quantity;
  final String unit;
  final String status;
  final int? etaDays;
  final String? expectedDate;
  final String? delayNote;

  factory SpecialOrderItem.fromJson(Map<String, dynamic> json) => SpecialOrderItem(
    id: json['id'] as String,
    medicineId: json['medicine_id'] as String?,
    medicineName: json['medicine_name'] as String,
    quantity: (json['quantity'] as num).toInt(),
    unit: json['unit'] as String? ?? 'strip',
    status: json['status'] as String? ?? 'ordered',
    etaDays: (json['eta_days'] as num?)?.toInt(),
    expectedDate: json['expected_date'] as String?,
    delayNote: json['delay_note'] as String?,
  );
}

class SpecialOrder {
  const SpecialOrder({
    required this.id,
    required this.customerId,
    required this.status,
    required this.poRef,
    required this.note,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
    required this.items,
    required this.lastMessageKind,
    required this.lastMessageAt,
  });

  final String id;
  final String customerId;
  final String status;
  final String? poRef;
  final String? note;
  final String createdBy;
  final String createdAt;
  final String updatedAt;
  final List<SpecialOrderItem> items;
  final MessageKind? lastMessageKind;
  final String? lastMessageAt;

  bool get isClosed => isClosedStatus(status);

  factory SpecialOrder.fromJson(Map<String, dynamic> json) => SpecialOrder(
    id: json['id'] as String,
    customerId: json['customer_id'] as String,
    status: json['status'] as String,
    poRef: json['po_ref'] as String?,
    note: json['note'] as String?,
    createdBy: json['created_by'] as String? ?? '',
    createdAt: json['created_at'] as String? ?? '',
    updatedAt: json['updated_at'] as String? ?? '',
    items: ((json['items'] as List?) ?? const [])
        .map((item) => SpecialOrderItem.fromJson(item as Map<String, dynamic>))
        .toList(growable: false),
    lastMessageKind: MessageKind.fromWire(json['last_message_kind'] as String?),
    lastMessageAt: json['last_message_at'] as String?,
  );
}

class MessagePreview {
  const MessagePreview({
    required this.kind,
    required this.language,
    required this.text,
    required this.recipientMobile,
    required this.canSend,
    required this.blockedReason,
  });

  final MessageKind kind;
  final String language;
  final String text;
  final String? recipientMobile;
  final bool canSend;

  /// One of ORDER_CLOSED, REMINDER_OPTED_OUT, REMINDER_INVALID_PHONE,
  /// NO_ETA_SET, NO_VERIFIED_ITEMS, or null when the message can be sent.
  final String? blockedReason;

  factory MessagePreview.fromJson(Map<String, dynamic> json) => MessagePreview(
    kind: MessageKind.fromWire(json['kind'] as String?) ?? MessageKind.orderPlaced,
    language: json['language'] as String? ?? 'en',
    text: json['text'] as String? ?? '',
    recipientMobile: json['recipient_mobile'] as String?,
    canSend: json['can_send'] as bool? ?? false,
    blockedReason: json['blocked_reason'] as String?,
  );
}

class SpecialOrderMessage {
  const SpecialOrderMessage({
    required this.id,
    required this.kind,
    required this.language,
    required this.message,
    required this.status,
    required this.sentBy,
    required this.sentAt,
  });

  final String id;
  final MessageKind kind;
  final String language;
  final String message;
  final String status;
  final String sentBy;
  final String sentAt;

  factory SpecialOrderMessage.fromJson(Map<String, dynamic> json) => SpecialOrderMessage(
    id: json['id'] as String,
    kind: MessageKind.fromWire(json['kind'] as String?) ?? MessageKind.orderPlaced,
    language: json['language'] as String? ?? 'en',
    message: json['message'] as String? ?? '',
    status: json['status'] as String? ?? 'sent_manual',
    sentBy: json['sent_by'] as String? ?? '',
    sentAt: json['sent_at'] as String? ?? '',
  );
}

/// One medicine line on the create form.
class SpecialOrderItemDraft {
  SpecialOrderItemDraft({this.medicineId, required this.medicineName, required this.quantity, this.unit = 'strip'});

  final String? medicineId;
  final String medicineName;
  final int quantity;
  final String unit;

  Map<String, dynamic> toJson() => {
    if (medicineId != null) 'medicine_id': medicineId,
    'medicine_name': medicineName,
    'quantity': quantity,
    'unit': unit,
  };
}
