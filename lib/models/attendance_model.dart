class AttendanceModel {
  final String id;
  final DateTime createdAt;
  final DateTime? updatedAt;
  final bool rowDeleted;
  final String? employeeId;
  final String? firmId;
  final DateTime? date;
  final double? longitude;
  final double? latitude;
  final String? locationAddress;
  final String? message;

  AttendanceModel({
    required this.id,
    required this.createdAt,
    this.updatedAt,
    this.rowDeleted = false,
    this.employeeId,
    this.firmId,
    this.date,
    this.longitude,
    this.latitude,
    this.locationAddress,
    this.message,
  });

  AttendanceModel copyWith({
    String? id,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool? rowDeleted,
    String? employeeId,
    String? firmId,
    DateTime? date,
    double? longitude,
    double? latitude,
    String? locationAddress,
    String? message,
  }) {
    return AttendanceModel(
      id: id ?? this.id,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowDeleted: rowDeleted ?? this.rowDeleted,
      employeeId: employeeId ?? this.employeeId,
      firmId: firmId ?? this.firmId,
      date: date ?? this.date,
      longitude: longitude ?? this.longitude,
      latitude: latitude ?? this.latitude,
      locationAddress: locationAddress ?? this.locationAddress,
      message: message ?? this.message,
    );
  }

  factory AttendanceModel.fromJson(Map<String, dynamic> json) {
    return AttendanceModel(
      id: json['id'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      updatedAt: json['updated_at'] != null
          ? DateTime.parse(json['updated_at'] as String)
          : null,
      rowDeleted: json['row_deleted'] as bool? ?? false,
      employeeId: json['employee_id'] as String?,
      firmId: json['firm_id'] as String?,
      date: json['date'] != null ? DateTime.parse(json['date'] as String) : null,
      longitude: json['longitude'] != null
          ? (json['longitude'] as num).toDouble()
          : null,
      latitude: json['latitude'] != null
          ? (json['latitude'] as num).toDouble()
          : null,
      locationAddress: json['location_address'] as String?,
      message: json['message'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt?.toIso8601String(),
      'row_deleted': rowDeleted,
      'employee_id': employeeId,
      'firm_id': firmId,
      'date': date?.toIso8601String(),
      'longitude': longitude,
      'latitude': latitude,
      'location_address': locationAddress,
      'message': message,
    };
  }
}
