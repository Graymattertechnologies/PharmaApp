/// Supplier domain model for Module 4.
class Supplier {
  final String id;
  final String storeId;
  final String code;
  final String name;
  final String? contactPerson;
  final String phone;
  final String? email;
  final String? address;
  final String? city;
  final String? gstNumber;
  final String paymentTerms;
  final String? notes;
  final bool active;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final bool isDeleted;

  const Supplier({
    required this.id,
    this.storeId = 'main_store',
    required this.code,
    required this.name,
    this.contactPerson,
    required this.phone,
    this.email,
    this.address,
    this.city,
    this.gstNumber,
    this.paymentTerms = 'Net 30',
    this.notes,
    this.active = true,
    this.createdAt,
    this.updatedAt,
    this.isDeleted = false,
  });

  factory Supplier.fromJson(Map<String, dynamic> json) {
    return Supplier(
      id: json['id'] as String? ?? json['_id'] as String? ?? '',
      storeId: json['store_id'] as String? ?? 'main_store',
      code: json['code'] as String? ?? '',
      name: json['name'] as String? ?? '',
      contactPerson: json['contact_person'] as String?,
      phone: json['phone'] as String? ?? '',
      email: json['email'] as String?,
      address: json['address'] as String?,
      city: json['city'] as String?,
      gstNumber: json['gst_number'] as String?,
      paymentTerms: json['payment_terms'] as String? ?? 'Net 30',
      notes: json['notes'] as String?,
      active: json['active'] as bool? ?? true,
      createdAt: json['created_date'] != null
          ? DateTime.tryParse(json['created_date'].toString())
          : (json['created_at'] != null ? DateTime.tryParse(json['created_at'].toString()) : null),
      updatedAt: json['modified_date'] != null
          ? DateTime.tryParse(json['modified_date'].toString())
          : (json['updated_at'] != null ? DateTime.tryParse(json['updated_at'].toString()) : null),
      isDeleted: json['is_deleted'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'store_id': storeId,
      'code': code,
      'name': name,
      'contact_person': contactPerson,
      'phone': phone,
      'email': email,
      'address': address,
      'city': city,
      'gst_number': gstNumber,
      'payment_terms': paymentTerms,
      'notes': notes,
      'active': active,
      'created_date': createdAt?.toIso8601String(),
      'modified_date': updatedAt?.toIso8601String(),
      'is_deleted': isDeleted,
    };
  }

  Supplier copyWith({
    String? id,
    String? storeId,
    String? code,
    String? name,
    String? contactPerson,
    String? phone,
    String? email,
    String? address,
    String? city,
    String? gstNumber,
    String? paymentTerms,
    String? notes,
    bool? active,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool? isDeleted,
  }) {
    return Supplier(
      id: id ?? this.id,
      storeId: storeId ?? this.storeId,
      code: code ?? this.code,
      name: name ?? this.name,
      contactPerson: contactPerson ?? this.contactPerson,
      phone: phone ?? this.phone,
      email: email ?? this.email,
      address: address ?? this.address,
      city: city ?? this.city,
      gstNumber: gstNumber ?? this.gstNumber,
      paymentTerms: paymentTerms ?? this.paymentTerms,
      notes: notes ?? this.notes,
      active: active ?? this.active,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isDeleted: isDeleted ?? this.isDeleted,
    );
  }
}

