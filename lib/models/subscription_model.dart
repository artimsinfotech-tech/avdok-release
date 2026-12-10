class SubscriptionModel {
  final String id;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String subscriptionName;
  final double monthlyPriceWithoutGst;
  final double yearlyPriceWithoutGst;
  final int storageSize;
  final int maxActiveEmployeeUser;
  final int maxCases;
  final int maxDaysLog;
  final int maxInvoice;
  final int maxExpenceRecord;
  final int maxDataBackupOfFinantialYear;
  /// Emails to people outside the firm per IST calendar month; 0 = no limit.
  final int maxEmailsPerMonth;

  SubscriptionModel({
    required this.id,
    required this.createdAt,
    required this.updatedAt,
    required this.subscriptionName,
    this.monthlyPriceWithoutGst = 0,
    this.yearlyPriceWithoutGst = 0,
    this.storageSize = 0,
    this.maxActiveEmployeeUser = 0,
    this.maxCases = 0,
    this.maxDaysLog = 0,
    this.maxInvoice = 0,
    this.maxExpenceRecord = 0,
    this.maxDataBackupOfFinantialYear = 0,
    this.maxEmailsPerMonth = 0,
  });

  SubscriptionModel copyWith({
    String? id,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? subscriptionName,
    double? monthlyPriceWithoutGst,
    double? yearlyPriceWithoutGst,
    int? storageSize,
    int? maxActiveEmployeeUser,
    int? maxCases,
    int? maxDaysLog,
    int? maxInvoice,
    int? maxExpenceRecord,
    int? maxDataBackupOfFinantialYear,
    int? maxEmailsPerMonth,
  }) {
    return SubscriptionModel(
      id: id ?? this.id,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      subscriptionName: subscriptionName ?? this.subscriptionName,
      monthlyPriceWithoutGst: monthlyPriceWithoutGst ?? this.monthlyPriceWithoutGst,
      yearlyPriceWithoutGst: yearlyPriceWithoutGst ?? this.yearlyPriceWithoutGst,
      storageSize: storageSize ?? this.storageSize,
      maxActiveEmployeeUser: maxActiveEmployeeUser ?? this.maxActiveEmployeeUser,
      maxCases: maxCases ?? this.maxCases,
      maxDaysLog: maxDaysLog ?? this.maxDaysLog,
      maxInvoice: maxInvoice ?? this.maxInvoice,
      maxExpenceRecord: maxExpenceRecord ?? this.maxExpenceRecord,
      maxDataBackupOfFinantialYear: maxDataBackupOfFinantialYear ?? this.maxDataBackupOfFinantialYear,
      maxEmailsPerMonth: maxEmailsPerMonth ?? this.maxEmailsPerMonth,
    );
  }

  factory SubscriptionModel.fromJson(Map<String, dynamic> json) {
    return SubscriptionModel(
      id: json['id'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      updatedAt: DateTime.parse(json['updated_at'] as String),
      subscriptionName: json['subscription_name'] as String,
      monthlyPriceWithoutGst: (json['monthly_price_without_gst'] as num?)?.toDouble() ?? 0,
      yearlyPriceWithoutGst: (json['yearly_price_without_gst'] as num?)?.toDouble() ?? 0,
      storageSize: (json['storage_size'] as num?)?.toInt() ?? 0,
      maxActiveEmployeeUser: (json['max_active_employee_user'] as num?)?.toInt() ?? 0,
      maxCases: (json['max_cases'] as num?)?.toInt() ?? 0,
      maxDaysLog: (json['max_days_log'] as num?)?.toInt() ?? 0,
      maxInvoice: (json['max_invoice'] as num?)?.toInt() ?? 0,
      maxExpenceRecord: (json['max_expence_record'] as num?)?.toInt() ?? 0,
      maxDataBackupOfFinantialYear: (json['max_data_backup_of_finantial_year'] as num?)?.toInt() ?? 0,
      maxEmailsPerMonth: (json['max_emails_per_month'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'subscription_name': subscriptionName,
      'monthly_price_without_gst': monthlyPriceWithoutGst,
      'yearly_price_without_gst': yearlyPriceWithoutGst,
      'storage_size': storageSize,
      'max_active_employee_user': maxActiveEmployeeUser,
      'max_cases': maxCases,
      'max_days_log': maxDaysLog,
      'max_invoice': maxInvoice,
      'max_expence_record': maxExpenceRecord,
      'max_data_backup_of_finantial_year': maxDataBackupOfFinantialYear,
      'max_emails_per_month': maxEmailsPerMonth,
    };
  }
}
