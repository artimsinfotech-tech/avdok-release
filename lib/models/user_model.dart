import 'package:avdok/services/hierarchy.dart';

class UserModel {
  final String id;
  final DateTime createdAt;
  final String? email;
  final String? name;
  final bool? user;
  final bool? admin;
  final String? designationId;
  final DateTime? dob;
  final String? landmark;
  final String? city;
  final String? state;
  final String? pincode;
  final String? enrolementNumber;
  final String? enrolementFilePath;
  final double? enrolementFilePathSize;
  final String? adharNumber;
  final String? adharFilePath;
  final double? adharFilePathSize;
  final String? phoneNumber;
  final String? emargencyPhoneNumber;
  final String? emargencyRelation;
  final String? gender;
  final String? employeeId;
  final bool hasEnrolementNo;
  final String? firmId;
  final bool terminated;
  /// Employees this user reports to (`users.assigned_to`, uuid[]).
  final List<String> managerIds;
  final bool adminAdvocate;
  final String? userImage;
  final double? userImageSize;
  final DateTime? joiningDate;
  final bool employeeFirstLogin;
  final DateTime? terminatedAt;
  final String? userId;
  final bool firmCreated;
  final bool userDetailsCreated;
  final bool emailVerifiedForEmp;
  /// Legacy plain-text PIN. Always null since the PIN moved server-side
  /// (migration 20261207200000_server_side_pin.sql); only an old local cache
  /// can still hold a value. Use [hasPin], never compare against this.
  final int? pin;
  final int? screenTimeout;

  /// Whether the user has a PIN. Set by the server from its hashed copy;
  /// the PIN itself never reaches the app.
  final bool pinEnabled;

  /// Whether the PIN lock applies to this user.
  bool get hasPin => pinEnabled || pin != null;

  UserModel({
    required this.id,
    required this.createdAt,
    this.email,
    this.name,
    this.user,
    this.admin,
    this.designationId,
    this.dob,
    this.landmark,
    this.city,
    this.state,
    this.pincode,
    this.enrolementNumber,
    this.enrolementFilePath,
    this.enrolementFilePathSize,
    this.adharNumber,
    this.adharFilePath,
    this.adharFilePathSize,
    this.phoneNumber,
    this.emargencyPhoneNumber,
    this.emargencyRelation,
    this.gender,
    this.employeeId,
    this.hasEnrolementNo = false,
    this.firmId,
    this.terminated = false,
    this.managerIds = const [],
    this.adminAdvocate = false,
    this.userImage,
    this.userImageSize,
    this.joiningDate,
    this.employeeFirstLogin = false,
    this.terminatedAt,
    this.userId,
    this.firmCreated = false,
    this.userDetailsCreated = false,
    this.emailVerifiedForEmp = false,
    this.pin,
    this.screenTimeout,
    this.pinEnabled = false,
  });

  UserModel copyWith({
    String? id,
    DateTime? createdAt,
    String? email,
    String? name,
    bool? user,
    bool? admin,
    String? designationId,
    DateTime? dob,
    String? landmark,
    String? city,
    String? state,
    String? pincode,
    String? enrolementNumber,
    String? enrolementFilePath,
    double? enrolementFilePathSize,
    String? adharNumber,
    String? adharFilePath,
    double? adharFilePathSize,
    String? phoneNumber,
    String? emargencyPhoneNumber,
    String? emargencyRelation,
    String? gender,
    String? employeeId,
    bool? hasEnrolementNo,
    String? firmId,
    bool? terminated,
    List<String>? managerIds,
    bool? adminAdvocate,
    String? userImage,
    double? userImageSize,
    DateTime? joiningDate,
    bool? employeeFirstLogin,
    DateTime? terminatedAt,
    String? userId,
    bool? firmCreated,
    bool? userDetailsCreated,
    bool? emailVerifiedForEmp,
    int? pin,
    int? screenTimeout,
    bool? pinEnabled,
  }) {
    return UserModel(
      id: id ?? this.id,
      createdAt: createdAt ?? this.createdAt,
      email: email ?? this.email,
      name: name ?? this.name,
      user: user ?? this.user,
      admin: admin ?? this.admin,
      designationId: designationId ?? this.designationId,
      dob: dob ?? this.dob,
      landmark: landmark ?? this.landmark,
      city: city ?? this.city,
      state: state ?? this.state,
      pincode: pincode ?? this.pincode,
      enrolementNumber: enrolementNumber ?? this.enrolementNumber,
      enrolementFilePath: enrolementFilePath ?? this.enrolementFilePath,
      enrolementFilePathSize: enrolementFilePathSize ?? this.enrolementFilePathSize,
      adharNumber: adharNumber ?? this.adharNumber,
      adharFilePath: adharFilePath ?? this.adharFilePath,
      adharFilePathSize: adharFilePathSize ?? this.adharFilePathSize,
      phoneNumber: phoneNumber ?? this.phoneNumber,
      emargencyPhoneNumber: emargencyPhoneNumber ?? this.emargencyPhoneNumber,
      emargencyRelation: emargencyRelation ?? this.emargencyRelation,
      gender: gender ?? this.gender,
      employeeId: employeeId ?? this.employeeId,
      hasEnrolementNo: hasEnrolementNo ?? this.hasEnrolementNo,
      firmId: firmId ?? this.firmId,
      terminated: terminated ?? this.terminated,
      managerIds: managerIds ?? this.managerIds,
      adminAdvocate: adminAdvocate ?? this.adminAdvocate,
      userImage: userImage ?? this.userImage,
      userImageSize: userImageSize ?? this.userImageSize,
      joiningDate: joiningDate ?? this.joiningDate,
      employeeFirstLogin: employeeFirstLogin ?? this.employeeFirstLogin,
      terminatedAt: terminatedAt ?? this.terminatedAt,
      userId: userId ?? this.userId,
      firmCreated: firmCreated ?? this.firmCreated,
      userDetailsCreated: userDetailsCreated ?? this.userDetailsCreated,
      emailVerifiedForEmp: emailVerifiedForEmp ?? this.emailVerifiedForEmp,
      pin: pin ?? this.pin,
      screenTimeout: screenTimeout ?? this.screenTimeout,
      pinEnabled: pinEnabled ?? this.pinEnabled,
    );
  }

  /// `assigned_to` from the server (List), a cached JSON string, or a bare id
  /// cached before the multi-parent change.
  static List<String> _parseIdList(dynamic v) {
    if (v is List) return v.whereType<String>().toList();
    if (v is String) return decodeIdList(v);
    return const [];
  }

  factory UserModel.fromJson(Map<String, dynamic> json) {
    return UserModel(
      id: json['id'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      email: json['email'] as String?,
      name: json['name'] as String?,
      user: json['user'] as bool?,
      admin: json['admin'] as bool?,
      designationId: json['designation_id'] as String?,
      dob: json['dob'] != null ? DateTime.parse(json['dob'] as String) : null,
      landmark: json['landmark'] as String?,
      city: json['city'] as String?,
      state: json['state'] as String?,
      pincode: json['pincode'] as String?,
      enrolementNumber: json['enrolement_number'] as String?,
      enrolementFilePath: json['enrolement_file_path'] as String?,
      enrolementFilePathSize: json['enrolement_file_path_size'] != null ? (json['enrolement_file_path_size'] as num).toDouble() : null,
      adharNumber: json['adhar_number'] as String?,
      adharFilePath: json['adhar_file_path'] as String?,
      adharFilePathSize: json['adhar_file_path_size'] != null ? (json['adhar_file_path_size'] as num).toDouble() : null,
      phoneNumber: json['phone_number'] as String?,
      emargencyPhoneNumber: json['emargency_phone_number'] as String?,
      emargencyRelation: json['emargency_relation'] as String?,
      gender: json['gender'] as String?,
      employeeId: json['employee_id'] as String?,
      hasEnrolementNo: json['has_enrolement_no'] as bool? ?? false,
      firmId: json['firm_id'] as String?,
      terminated: json['terminated'] as bool? ?? false,
      managerIds: _parseIdList(json['assigned_to']),
      adminAdvocate: json['admin_advocate'] as bool? ?? false,
      userImage: json['user_image'] as String?,
      userImageSize: json['user_image_size'] != null ? (json['user_image_size'] as num).toDouble() : null,
      joiningDate: json['joining_date'] != null
          ? DateTime.parse(json['joining_date'] as String)
          : null,
      employeeFirstLogin: json['employee_first_login'] as bool? ?? false,
      terminatedAt: json['terminated_at'] != null
          ? DateTime.parse(json['terminated_at'] as String)
          : null,
      userId: json['user_id'] as String?,
      firmCreated: json['firm_created'] as bool? ?? false,
      userDetailsCreated: json['user_details_created'] as bool? ?? false,
      emailVerifiedForEmp: json['email_verified_for_emp'] as bool? ?? false,
      pin: json['pin'] as int?,
      screenTimeout: json['screen_timeout'] as int?,
      pinEnabled: json['pin_enabled'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'created_at': createdAt.toIso8601String(),
      'email': email,
      'name': name,
      'user': user,
      'admin': admin,
      'designation_id': designationId,
      'dob': dob?.toIso8601String(),
      'landmark': landmark,
      'city': city,
      'state': state,
      'pincode': pincode,
      'enrolement_number': enrolementNumber,
      'enrolement_file_path': enrolementFilePath,
      'enrolement_file_path_size': enrolementFilePathSize,
      'adhar_number': adharNumber,
      'adhar_file_path': adharFilePath,
      'adhar_file_path_size': adharFilePathSize,
      'phone_number': phoneNumber,
      'emargency_phone_number': emargencyPhoneNumber,
      'emargency_relation': emargencyRelation,
      'gender': gender,
      'employee_id': employeeId,
      'has_enrolement_no': hasEnrolementNo,
      'firm_id': firmId,
      'terminated': terminated,
      'assigned_to': managerIds,
      'admin_advocate': adminAdvocate,
      'user_image': userImage,
      'user_image_size': userImageSize,
      'joining_date': joiningDate?.toIso8601String(),
      'employee_first_login': employeeFirstLogin,
      'terminated_at': terminatedAt?.toIso8601String(),
      'user_id': userId,
      'firm_created': firmCreated,
      'user_details_created': userDetailsCreated,
      'email_verified_for_emp': emailVerifiedForEmp,
      'pin': pin,
      'screen_timeout': screenTimeout,
      'pin_enabled': pinEnabled,
    };
  }
}
