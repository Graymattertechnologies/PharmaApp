class MedicineOption {
  const MedicineOption({
    required this.id,
    required this.name,
    required this.unit,
  });

  final String id;
  final String name;
  final String unit;

  factory MedicineOption.fromJson(Map<String, dynamic> json) => MedicineOption(
    id: json['medicine_id'] as String,
    name: json['name'] as String,
    unit: json['unit'] as String? ?? 'strip',
  );
}

class Customer {
  final String id;
  final String name;
  final bool honorific;
  final String? mobileMasked;
  final String? mobile;
  final bool whatsappSame;
  final String reminderLanguage;
  final bool whatsappConsent;
  final bool deliversToHome;
  final String? address;
  final String? landmark;
  final String? notes;
  final double openingUdhaarBalance;
  final double outstandingBalance;
  final bool archived;
  final String createdAt;
  final String updatedAt;

  const Customer({
    required this.id,
    required this.name,
    required this.honorific,
    required this.mobileMasked,
    this.mobile,
    required this.whatsappSame,
    required this.reminderLanguage,
    required this.whatsappConsent,
    required this.deliversToHome,
    required this.address,
    required this.landmark,
    required this.notes,
    required this.openingUdhaarBalance,
    required this.outstandingBalance,
    required this.archived,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Customer.fromJson(Map<String, dynamic> json) => Customer(
    id: json['id'] as String,
    name: json['name'] as String,
    honorific: json['honorific'] as bool? ?? true,
    mobileMasked: json['mobile_masked'] as String?,
    mobile: json['mobile'] as String?,
    whatsappSame: json['whatsapp_same'] as bool? ?? false,
    reminderLanguage: json['reminder_language'] as String? ?? 'en',
    whatsappConsent: json['whatsapp_consent'] as bool? ?? false,
    deliversToHome: json['delivers_to_home'] as bool? ?? false,
    address: json['address'] as String?,
    landmark: json['landmark'] as String?,
    notes: json['notes'] as String?,
    openingUdhaarBalance:
        (json['opening_udhaar_balance'] as num?)?.toDouble() ?? 0,
    outstandingBalance: (json['outstanding_balance'] as num?)?.toDouble() ?? 0,
    archived: json['archived'] as bool? ?? false,
    createdAt: json['created_at'] as String? ?? '',
    updatedAt: json['updated_at'] as String? ?? '',
  );
}

class PrescriptionRecord {
  const PrescriptionRecord({
    required this.id,
    required this.customerId,
    required this.photoRef,
    required this.photoUploadEnabled,
    required this.status,
    required this.updatedAt,
  });

  final String id;
  final String customerId;
  final String? photoRef;
  final bool photoUploadEnabled;
  final String status;
  final String updatedAt;

  factory PrescriptionRecord.fromJson(Map<String, dynamic> json) =>
      PrescriptionRecord(
        id: json['id'] as String,
        customerId: json['customer_id'] as String,
        photoRef: json['photo_ref'] as String?,
        photoUploadEnabled: json['photo_upload_enabled'] as bool? ?? false,
        status: json['status'] as String? ?? 'unknown',
        updatedAt: json['updated_at'] as String? ?? '',
      );
}

class CustomerListItem {
  final String id;
  final String name;
  final bool honorific;
  final String? mobileMasked;
  final String reminderLanguage;
  final bool whatsappConsent;
  final double outstandingBalance;
  final String? address;
  final String? houseNo;
  final String? streetArea;
  final String? villageTown;
  final String? city;
  final String? pinCode;
  final String? nextDueDate;
  final String refillStatus;
  final List<String> medicines;

  const CustomerListItem({
    required this.id,
    required this.name,
    required this.honorific,
    required this.mobileMasked,
    required this.reminderLanguage,
    required this.whatsappConsent,
    required this.outstandingBalance,
    this.address,
    this.houseNo,
    this.streetArea,
    this.villageTown,
    this.city,
    this.pinCode,
    required this.nextDueDate,
    required this.refillStatus,
    required this.medicines,
  });

  factory CustomerListItem.fromJson(Map<String, dynamic> json) =>
      CustomerListItem(
        id: json['id'] as String,
        name: json['name'] as String,
        honorific: json['honorific'] as bool? ?? true,
        mobileMasked: json['mobile_masked'] as String?,
        reminderLanguage: json['reminder_language'] as String? ?? 'en',
        whatsappConsent: json['whatsapp_consent'] as bool? ?? false,
        outstandingBalance:
            (json['outstanding_balance'] as num?)?.toDouble() ?? 0,
        address: json['address'] as String?,
        houseNo: json['house_no'] as String?,
        streetArea: json['street_area'] as String?,
        villageTown: json['village_town'] as String?,
        city: json['city'] as String?,
        pinCode: json['pin_code'] as String?,
        nextDueDate: json['next_due_date'] as String?,
        refillStatus: json['refill_status'] as String? ?? 'none',
        medicines: ((json['medicines'] as List?) ?? const []).cast<String>(),
      );
}

class CustomerListResult {
  final List<CustomerListItem> items;
  final Map<String, int> counts;

  const CustomerListResult({required this.items, required this.counts});

  factory CustomerListResult.fromJson(Map<String, dynamic> json) =>
      CustomerListResult(
        items: ((json['items'] as List?) ?? const [])
            .map((e) => CustomerListItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        counts: ((json['counts'] as Map?) ?? const {}).map(
          (key, value) => MapEntry(key.toString(), (value as num).toInt()),
        ),
      );
}

class Refill {
  final String id;
  final String customerId;
  final String customerName;
  final bool customerHonorific;
  final String medicineId;
  final String medicineName;
  final double quantity;
  final String unit;
  final int repeatDays;
  final String firstDueDate;
  final String nextDueDate;
  final int remindOffset;
  final String status;
  final int reminderSendCount;
  final String? reminderLastSentAt;
  final String? reminderNextSendAt;
  final int deliveryCount;
  final String? dueStatus;

  const Refill({
    required this.id,
    required this.customerId,
    required this.customerName,
    required this.customerHonorific,
    required this.medicineId,
    required this.medicineName,
    required this.quantity,
    required this.unit,
    required this.repeatDays,
    required this.firstDueDate,
    required this.nextDueDate,
    required this.remindOffset,
    required this.status,
    required this.reminderSendCount,
    required this.reminderLastSentAt,
    required this.reminderNextSendAt,
    required this.deliveryCount,
    required this.dueStatus,
  });

  factory Refill.fromJson(Map<String, dynamic> json) => Refill(
    id: json['id'] as String,
    customerId: json['customer_id'] as String,
    customerName: json['customer_name'] as String? ?? '',
    customerHonorific: json['customer_honorific'] as bool? ?? true,
    medicineId: json['medicine_id'] as String,
    medicineName: json['medicine_name'] as String? ?? '',
    quantity: (json['quantity'] as num?)?.toDouble() ?? 1,
    unit: json['unit'] as String? ?? 'strip',
    repeatDays: (json['repeat_days'] as num?)?.toInt() ?? 30,
    firstDueDate: json['first_due_date'] as String? ?? '',
    nextDueDate: json['next_due_date'] as String? ?? '',
    remindOffset: (json['remind_offset'] as num?)?.toInt() ?? 0,
    status: json['status'] as String? ?? 'active',
    reminderSendCount: (json['reminder_send_count'] as num?)?.toInt() ?? 0,
    reminderLastSentAt: json['reminder_last_sent_at'] as String?,
    reminderNextSendAt: json['reminder_next_send_at'] as String?,
    deliveryCount: (json['delivery_count'] as num?)?.toInt() ?? 0,
    dueStatus: json['due_status'] as String?,
  );
}

class ReminderEvent {
  final String id;
  final String refillId;
  final String sentAt;
  final String channel;
  final String language;
  final String? messageId;
  final String status;

  const ReminderEvent({
    required this.id,
    required this.refillId,
    required this.sentAt,
    required this.channel,
    required this.language,
    required this.messageId,
    required this.status,
  });

  factory ReminderEvent.fromJson(Map<String, dynamic> json) => ReminderEvent(
    id: json['id'] as String,
    refillId: json['refill_id'] as String,
    sentAt: json['sent_at'] as String? ?? '',
    channel: json['channel'] as String? ?? 'whatsapp',
    language: json['language'] as String? ?? 'en',
    messageId: json['message_id'] as String?,
    status: json['status'] as String? ?? '',
  );
}

class UdhaarCustomer {
  const UdhaarCustomer({
    required this.customerId,
    required this.customerName,
    required this.honorific,
    required this.mobile,
    this.address,
    this.houseNo,
    this.streetArea,
    this.villageTown,
    this.city,
    this.pinCode,
    required this.reminderLanguage,
    required this.whatsappConsent,
    required this.archived,
    required this.outstandingBalance,
    this.originalUdhaarTotal = 0,
    this.totalPaid = 0,
    this.remainingBalance = 0,
    required this.pendingSince,
    required this.pendingDays,
    required this.createdAt,
  });

  final String customerId;
  final String customerName;
  final bool honorific;
  final String? mobile;
  final String? address;
  final String? houseNo;
  final String? streetArea;
  final String? villageTown;
  final String? city;
  final String? pinCode;
  final String reminderLanguage;
  final bool whatsappConsent;
  final bool archived;
  final double outstandingBalance;
  final double originalUdhaarTotal;
  final double totalPaid;
  final double remainingBalance;
  final String? pendingSince;
  final int pendingDays;
  final String createdAt;

  factory UdhaarCustomer.fromJson(Map<String, dynamic> json) => UdhaarCustomer(
    customerId: json['customer_id'] as String,
    customerName: json['customer_name'] as String? ?? '',
    honorific: json['honorific'] as bool? ?? true,
    mobile: json['mobile'] as String?,
    address: json['address'] as String?,
    houseNo: json['house_no'] as String?,
    streetArea: json['street_area'] as String?,
    villageTown: json['village_town'] as String?,
    city: json['city'] as String?,
    pinCode: json['pin_code'] as String?,
    reminderLanguage: json['reminder_language'] as String? ?? 'en',
    whatsappConsent: json['whatsapp_consent'] as bool? ?? false,
    archived: json['archived'] as bool? ?? false,
    outstandingBalance: (json['outstanding_balance'] as num?)?.toDouble() ?? 0,
    originalUdhaarTotal: (json['original_udhaar_total'] as num?)?.toDouble() ?? 0,
    totalPaid: (json['total_paid'] as num?)?.toDouble() ?? 0,
    remainingBalance: (json['remaining_balance'] as num?)?.toDouble() ??
        (json['outstanding_balance'] as num?)?.toDouble() ??
        0,
    pendingSince: json['pending_since'] as String?,
    pendingDays: (json['pending_days'] as num?)?.toInt() ?? 0,
    createdAt: json['created_at'] as String? ?? '',
  );
}

class UdhaarListResult {
  const UdhaarListResult({
    required this.items,
    required this.totalOutstanding,
    required this.customerCount,
    required this.overdueCount,
    required this.overdueAfterDays,
  });

  final List<UdhaarCustomer> items;
  final double totalOutstanding;
  final int customerCount;
  final int overdueCount;
  final int overdueAfterDays;

  factory UdhaarListResult.fromJson(Map<String, dynamic> json) =>
      UdhaarListResult(
        items: ((json['items'] as List?) ?? const [])
            .map(
              (item) => UdhaarCustomer.fromJson(item as Map<String, dynamic>),
            )
            .toList(growable: false),
        totalOutstanding: (json['total_outstanding'] as num?)?.toDouble() ?? 0,
        customerCount: (json['customer_count'] as num?)?.toInt() ?? 0,
        overdueCount: (json['overdue_count'] as num?)?.toInt() ?? 0,
        overdueAfterDays: (json['overdue_after_days'] as num?)?.toInt() ?? 30,
      );
}

class UdhaarTransaction {
  const UdhaarTransaction({
    required this.id,
    required this.customerId,
    required this.amount,
    required this.transactionType,
    required this.date,
    required this.note,
    this.paymentMode,
    required this.createdAt,
  });

  final String id;
  final String customerId;
  final double amount;
  final String transactionType;
  final String date;
  final String? note;
  final String? paymentMode;
  final String createdAt;

  bool get isPayment => transactionType == 'PAYMENT';

  factory UdhaarTransaction.fromJson(Map<String, dynamic> json) =>
      UdhaarTransaction(
        id: json['id'] as String,
        customerId: json['customer_id'] as String,
        amount: (json['amount'] as num?)?.toDouble() ?? 0,
        transactionType: json['transaction_type'] as String? ?? 'CREDIT',
        date: json['date'] as String? ?? '',
        note: json['note'] as String?,
        paymentMode: json['payment_mode'] as String?,
        createdAt: json['created_at'] as String? ?? '',
      );
}

class UdhaarLedger {
  const UdhaarLedger({
    required this.customer,
    required this.outstandingBalance,
    this.originalUdhaarTotal = 0,
    this.totalPaid = 0,
    this.remainingBalance = 0,
    required this.transactions,
  });

  final UdhaarCustomer? customer;
  final double outstandingBalance;
  final double originalUdhaarTotal;
  final double totalPaid;
  final double remainingBalance;
  final List<UdhaarTransaction> transactions;

  factory UdhaarLedger.fromJson(Map<String, dynamic> json) => UdhaarLedger(
    customer: json['customer'] is Map<String, dynamic>
        ? UdhaarCustomer.fromJson(json['customer'] as Map<String, dynamic>)
        : null,
    outstandingBalance: (json['outstanding_balance'] as num?)?.toDouble() ?? 0,
    originalUdhaarTotal: (json['original_udhaar_total'] as num?)?.toDouble() ?? 0,
    totalPaid: (json['total_paid'] as num?)?.toDouble() ?? 0,
    remainingBalance: (json['remaining_balance'] as num?)?.toDouble() ??
        (json['outstanding_balance'] as num?)?.toDouble() ??
        0,
    transactions: ((json['transactions'] as List?) ?? const [])
        .map(
          (entry) => UdhaarTransaction.fromJson(entry as Map<String, dynamic>),
        )
        .toList(growable: false),
  );
}

class UdhaarMutation {
  const UdhaarMutation({
    required this.transaction,
    required this.outstandingBalance,
  });

  final UdhaarTransaction transaction;
  final double outstandingBalance;

  factory UdhaarMutation.fromJson(Map<String, dynamic> json) => UdhaarMutation(
    transaction: UdhaarTransaction.fromJson(
      json['transaction'] as Map<String, dynamic>,
    ),
    outstandingBalance: (json['outstanding_balance'] as num?)?.toDouble() ?? 0,
  );
}
