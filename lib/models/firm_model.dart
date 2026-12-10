class FirmModel {
  final String id;
  final DateTime createdAt;
  final String firmName;
  final String? email;
  final String? phone;
  final String? website;
  final DateTime? establishmentDate;
  final String? landmark;
  final String? city;
  final String? pincode;
  final String? state;
  final bool gstOrNonGst;
  final String? gstNumber;
  final String? pancardNumber;
  final DateTime? gstRegDate;
  final String? firmLogo;
  final String ownerId;
  final double? usedStorage;
  final double? allocatedStorage;
  final double? firmLogoSize;
  final String? subscriptionId;
  final DateTime? paidUptoDate;
  /// End of the firm's 7-day free trial (an instant, UTC). Only meaningful
  /// while [paidUptoDate] is null. See services/plan_access.dart.
  final DateTime? trialEndsAt;
  /// Month the financial year starts in (1 = January … 12 = December).
  /// See Global/functions/financial_year.dart.
  final int fyStartMonth;
  /// End-to-end encryption state: 'off', 'migrating' or 'on'. Set only by
  /// the server (see docs/e2ee/DESIGN.md).
  final String e2eeState;
  /// Current firm key version, null before the firm key exists.
  final int? e2eeKeyVersion;

  FirmModel({
    required this.id,
    required this.createdAt,
    required this.firmName,
    this.email,
    this.phone,
    this.website,
    this.establishmentDate,
    this.landmark,
    this.city,
    this.pincode,
    this.state,
    this.gstOrNonGst = false,
    this.gstNumber,
    this.pancardNumber,
    this.gstRegDate,
    this.firmLogo,
    required this.ownerId,
    this.usedStorage,
    this.allocatedStorage,
    this.firmLogoSize,
    this.subscriptionId,
    this.paidUptoDate,
    this.trialEndsAt,
    this.fyStartMonth = 4,
    this.e2eeState = 'off',
    this.e2eeKeyVersion,
  });

  FirmModel copyWith({
    String? id,
    DateTime? createdAt,
    String? firmName,
    String? email,
    String? phone,
    String? website,
    DateTime? establishmentDate,
    String? landmark,
    String? city,
    String? pincode,
    String? state,
    bool? gstOrNonGst,
    String? gstNumber,
    String? pancardNumber,
    DateTime? gstRegDate,
    String? firmLogo,
    String? ownerId,
    double? usedStorage,
    double? allocatedStorage,
    double? firmLogoSize,
    String? subscriptionId,
    DateTime? paidUptoDate,
    DateTime? trialEndsAt,
    int? fyStartMonth,
    String? e2eeState,
    int? e2eeKeyVersion,
  }) {
    return FirmModel(
      id: id ?? this.id,
      createdAt: createdAt ?? this.createdAt,
      firmName: firmName ?? this.firmName,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      website: website ?? this.website,
      establishmentDate: establishmentDate ?? this.establishmentDate,
      landmark: landmark ?? this.landmark,
      city: city ?? this.city,
      pincode: pincode ?? this.pincode,
      state: state ?? this.state,
      gstOrNonGst: gstOrNonGst ?? this.gstOrNonGst,
      gstNumber: gstNumber ?? this.gstNumber,
      pancardNumber: pancardNumber ?? this.pancardNumber,
      gstRegDate: gstRegDate ?? this.gstRegDate,
      firmLogo: firmLogo ?? this.firmLogo,
      ownerId: ownerId ?? this.ownerId,
      usedStorage: usedStorage ?? this.usedStorage,
      allocatedStorage: allocatedStorage ?? this.allocatedStorage,
      firmLogoSize: firmLogoSize ?? this.firmLogoSize,
      subscriptionId: subscriptionId ?? this.subscriptionId,
      paidUptoDate: paidUptoDate ?? this.paidUptoDate,
      trialEndsAt: trialEndsAt ?? this.trialEndsAt,
      fyStartMonth: fyStartMonth ?? this.fyStartMonth,
      e2eeState: e2eeState ?? this.e2eeState,
      e2eeKeyVersion: e2eeKeyVersion ?? this.e2eeKeyVersion,
    );
  }

  factory FirmModel.fromJson(Map<String, dynamic> json) {
    return FirmModel(
      id: json['id'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      firmName: json['firm_name'] as String,
      email: json['email'] as String?,
      phone: json['phone'] as String?,
      website: json['website'] as String?,
      establishmentDate: json['establishment_date'] != null
          ? DateTime.parse(json['establishment_date'] as String)
          : null,
      landmark: json['landmark'] as String?,
      city: json['city'] as String?,
      pincode: json['pincode'] as String?,
      state: json['state'] as String?,
      gstOrNonGst: json['gst_or_non_gst'] as bool? ?? false,
      gstNumber: json['gst_number'] as String?,
      pancardNumber: json['pancard_number'] as String?,
      gstRegDate: json['gst_reg_date'] != null
          ? DateTime.parse(json['gst_reg_date'] as String)
          : null,
      firmLogo: json['firm_logo'] as String?,
      ownerId: json['owner_id'] as String,
      usedStorage: json['used_storage'] != null
          ? (json['used_storage'] as num).toDouble()
          : null,
      allocatedStorage: json['allocated_storage'] != null
          ? (json['allocated_storage'] as num).toDouble()
          : null,
      firmLogoSize: json['firm_logo_size'] != null
          ? (json['firm_logo_size'] as num).toDouble()
          : null,
      subscriptionId: json['subscription_id'] as String?,
      paidUptoDate: json['paid_upto_date'] != null
          ? DateTime.parse(json['paid_upto_date'] as String)
          : null,
      trialEndsAt: json['trial_ends_at'] != null
          ? DateTime.tryParse(json['trial_ends_at'] as String)?.toUtc()
          : null,
      fyStartMonth: _month(json['fy_start_month']),
      e2eeState: switch (json['e2ee_state']) {
        'migrating' => 'migrating',
        'on' => 'on',
        _ => 'off',
      },
      e2eeKeyVersion: (json['e2ee_key_version'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'created_at': createdAt.toIso8601String(),
      'firm_name': firmName,
      'email': email,
      'phone': phone,
      'website': website,
      'establishment_date': establishmentDate?.toIso8601String(),
      'landmark': landmark,
      'city': city,
      'pincode': pincode,
      'state': state,
      'gst_or_non_gst': gstOrNonGst,
      'gst_number': gstNumber,
      'pancard_number': pancardNumber,
      'gst_reg_date': gstRegDate?.toIso8601String(),
      'firm_logo': firmLogo,
      'owner_id': ownerId,
      'used_storage': usedStorage,
      'allocated_storage': allocatedStorage,
      'firm_logo_size': firmLogoSize,
      'subscription_id': subscriptionId,
      'paid_upto_date': paidUptoDate?.toIso8601String().split('T').first,
      'trial_ends_at': trialEndsAt?.toUtc().toIso8601String(),
      'fy_start_month': fyStartMonth,
      'e2ee_state': e2eeState,
      'e2ee_key_version': e2eeKeyVersion,
    };
  }

  static int _month(Object? v) {
    final m = (v as num?)?.toInt();
    return (m != null && m >= 1 && m <= 12) ? m : 4;
  }
}
