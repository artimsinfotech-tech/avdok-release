class PaymentHistoryModel {
  final String id;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String firmId;
  final String? paidBy;
  final String? subscriptionId;
  final String? razorpayOrderId;
  final String? razorpayPaymentId;
  final String? razorpaySignature;
  final double amount;
  final String currency;
  final String? method;
  final String status;
  final String? billingCycle;
  final DateTime? billingStart;
  final DateTime? billingEnd;
  final String? description;
  final String? receipt;
  final double? fees;
  final double? tax;
  final String? errorCode;
  final String? errorDescription;
  final String? errorReason;
  final String? email;
  final String? contact;
  final bool rowDeleted;
  final int? appliedCoupon;
  final double? originalAmount;

  PaymentHistoryModel({
    required this.id,
    required this.createdAt,
    required this.updatedAt,
    required this.firmId,
    this.paidBy,
    this.subscriptionId,
    this.razorpayOrderId,
    this.razorpayPaymentId,
    this.razorpaySignature,
    required this.amount,
    this.currency = 'INR',
    this.method,
    required this.status,
    this.billingCycle,
    this.billingStart,
    this.billingEnd,
    this.description,
    this.receipt,
    this.fees,
    this.tax,
    this.errorCode,
    this.errorDescription,
    this.errorReason,
    this.email,
    this.contact,
    this.rowDeleted = false,
    this.appliedCoupon,
    this.originalAmount,
  });

  PaymentHistoryModel copyWith({
    String? id,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? firmId,
    String? paidBy,
    String? subscriptionId,
    String? razorpayOrderId,
    String? razorpayPaymentId,
    String? razorpaySignature,
    double? amount,
    String? currency,
    String? method,
    String? status,
    String? billingCycle,
    DateTime? billingStart,
    DateTime? billingEnd,
    String? description,
    String? receipt,
    double? fees,
    double? tax,
    String? errorCode,
    String? errorDescription,
    String? errorReason,
    String? email,
    String? contact,
    bool? rowDeleted,
    int? appliedCoupon,
    double? originalAmount,
  }) {
    return PaymentHistoryModel(
      id: id ?? this.id,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      firmId: firmId ?? this.firmId,
      paidBy: paidBy ?? this.paidBy,
      subscriptionId: subscriptionId ?? this.subscriptionId,
      razorpayOrderId: razorpayOrderId ?? this.razorpayOrderId,
      razorpayPaymentId: razorpayPaymentId ?? this.razorpayPaymentId,
      razorpaySignature: razorpaySignature ?? this.razorpaySignature,
      amount: amount ?? this.amount,
      currency: currency ?? this.currency,
      method: method ?? this.method,
      status: status ?? this.status,
      billingCycle: billingCycle ?? this.billingCycle,
      billingStart: billingStart ?? this.billingStart,
      billingEnd: billingEnd ?? this.billingEnd,
      description: description ?? this.description,
      receipt: receipt ?? this.receipt,
      fees: fees ?? this.fees,
      tax: tax ?? this.tax,
      errorCode: errorCode ?? this.errorCode,
      errorDescription: errorDescription ?? this.errorDescription,
      errorReason: errorReason ?? this.errorReason,
      email: email ?? this.email,
      contact: contact ?? this.contact,
      rowDeleted: rowDeleted ?? this.rowDeleted,
      appliedCoupon: appliedCoupon ?? this.appliedCoupon,
      originalAmount: originalAmount ?? this.originalAmount,
    );
  }

  factory PaymentHistoryModel.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(dynamic v) {
      if (v == null) return null;
      if (v is DateTime) return v;
      final s = v.toString();
      if (s.length >= 10) {
        final datePart = s.substring(0, 10);
        final parts = datePart.split('-');
        if (parts.length == 3) {
          final y = int.tryParse(parts[0]);
          final m = int.tryParse(parts[1]);
          final d = int.tryParse(parts[2]);
          if (y != null && m != null && d != null) {
            return DateTime(y, m, d);
          }
        }
      }
      return DateTime.tryParse(s);
    }

    DateTime parseTs(dynamic v) {
      if (v == null) return DateTime.now().toUtc();
      if (v is DateTime) return v;
      return DateTime.tryParse(v.toString()) ?? DateTime.now().toUtc();
    }

    return PaymentHistoryModel(
      id: json['id'] as String,
      createdAt: parseTs(json['created_at']),
      updatedAt: parseTs(json['updated_at']),
      firmId: json['firm_id'] as String,
      paidBy: json['paid_by'] as String?,
      subscriptionId: json['subscription_id'] as String?,
      razorpayOrderId: json['razorpay_order_id'] as String?,
      razorpayPaymentId: json['razorpay_payment_id'] as String?,
      razorpaySignature: json['razorpay_signature'] as String?,
      amount: json['amount'] != null ? (json['amount'] as num).toDouble() : 0.0,
      currency: (json['currency'] as String?) ?? 'INR',
      method: json['method'] as String?,
      status: (json['status'] as String?) ?? 'created',
      billingCycle: json['billing_cycle'] as String?,
      billingStart: parseDate(json['billing_start']),
      billingEnd: parseDate(json['billing_end']),
      description: json['description'] as String?,
      receipt: json['receipt'] as String?,
      fees: json['fees'] != null ? (json['fees'] as num).toDouble() : null,
      tax: json['tax'] != null ? (json['tax'] as num).toDouble() : null,
      errorCode: json['error_code'] as String?,
      errorDescription: json['error_description'] as String?,
      errorReason: json['error_reason'] as String?,
      email: json['email'] as String?,
      contact: json['contact'] as String?,
      rowDeleted: json['row_deleted'] as bool? ?? false,
      appliedCoupon: json['applied_coupon'] != null ? (json['applied_coupon'] as num).toInt() : null,
      originalAmount: json['original_amount'] != null ? (json['original_amount'] as num).toDouble() : null,
    );
  }

  Map<String, dynamic> toJson() {
    String? iso(DateTime? d) => d?.toIso8601String();
    String? dateOnly(DateTime? d) {
      if (d == null) return null;
      final y = d.year.toString().padLeft(4, '0');
      final m = d.month.toString().padLeft(2, '0');
      final da = d.day.toString().padLeft(2, '0');
      return '$y-$m-$da';
    }

    return {
      'id': id,
      'created_at': iso(createdAt),
      'updated_at': iso(updatedAt),
      'firm_id': firmId,
      'paid_by': paidBy,
      'subscription_id': subscriptionId,
      'razorpay_order_id': razorpayOrderId,
      'razorpay_payment_id': razorpayPaymentId,
      'razorpay_signature': razorpaySignature,
      'amount': amount,
      'currency': currency,
      'method': method,
      'status': status,
      'billing_cycle': billingCycle,
      'billing_start': dateOnly(billingStart),
      'billing_end': dateOnly(billingEnd),
      'description': description,
      'receipt': receipt,
      'fees': fees,
      'tax': tax,
      'error_code': errorCode,
      'error_description': errorDescription,
      'error_reason': errorReason,
      'email': email,
      'contact': contact,
      'row_deleted': rowDeleted,
      'applied_coupon': appliedCoupon,
      'original_amount': originalAmount,
    };
  }
}
