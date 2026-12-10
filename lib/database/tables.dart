import 'package:drift/drift.dart';

// ─── 1. Firms ───────────────────────────────────────────────
class Firms extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get firmName => text().nullable()();
  TextColumn get email => text().nullable()();
  TextColumn get phone => text().nullable()();
  TextColumn get website => text().nullable()();
  TextColumn get landmark => text().nullable()();
  TextColumn get city => text().nullable()();
  TextColumn get pincode => text().nullable()();
  TextColumn get state => text().nullable()();
  DateTimeColumn get establishmentDate => dateTime().nullable()();
  BoolColumn get gstOrNonGst => boolean().withDefault(const Constant(false))();
  TextColumn get gstNumber => text().nullable()();
  TextColumn get firmLogo => text().nullable()();
  DateTimeColumn get gstRegDate => dateTime().nullable()();
  TextColumn get pancardNumber => text().nullable()();
  TextColumn get ownerId => text().nullable()();
  RealColumn get usedStorage =>
      real().withDefault(const Constant(0)).nullable()();
  RealColumn get allocatedStorage =>
      real().withDefault(const Constant(0)).nullable()();
  RealColumn get firmLogoSize =>
      real().withDefault(const Constant(0)).nullable()();
  TextColumn get subscriptionId => text().nullable()();
  DateTimeColumn get paidUptoDate => dateTime().nullable()();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

// ─── 2. Designation ────────────────────────────────────────
class Designation extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get designationName => text().nullable()();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  /// Parent designations (JSON list of ids; server: uuid[]). Read through
  /// `DesignationData.parentIds` (services/hierarchy.dart).
  TextColumn get reportsToIds => text().named('reports_to').nullable()();
  BoolColumn get showToAll => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

// ─── 3. AppUsers ────────────────────────────────────────────
// Named "AppUsers" to avoid conflict with Dart's built-in `User`.
class AppUsers extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get email => text().nullable()();
  TextColumn get name => text().nullable()();
  BoolColumn get isUser => boolean().named('user').nullable()();
  BoolColumn get admin => boolean().nullable()();
  TextColumn get designationId =>
      text().nullable().references(Designation, #id)();
  DateTimeColumn get dob => dateTime().nullable()();
  TextColumn get landmark => text().nullable()();
  TextColumn get city => text().nullable()();
  TextColumn get state => text().nullable()();
  TextColumn get pincode => text().nullable()();
  TextColumn get enrolementNumber => text().nullable()();
  TextColumn get enrolementFilePath => text().nullable()();
  RealColumn get enrolementFilePathSize =>
      real().withDefault(const Constant(0)).nullable()();
  TextColumn get adharNumber => text().nullable()();
  TextColumn get adharFilePath => text().nullable()();
  RealColumn get adharFilePathSize =>
      real().withDefault(const Constant(0)).nullable()();
  TextColumn get phoneNumber => text().nullable()();
  TextColumn get emargencyPhoneNumber => text().nullable()();
  TextColumn get emargencyRelation => text().nullable()();
  TextColumn get gender => text().nullable()();
  TextColumn get employeeId => text().nullable()();
  BoolColumn get hasEnrolementNo =>
      boolean().withDefault(const Constant(false))();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  BoolColumn get terminated => boolean().withDefault(const Constant(false))();
  /// Employees this employee reports to (JSON list of users.id; server:
  /// uuid[]). Read through `AppUser.managerIdList` (services/hierarchy.dart).
  TextColumn get managerIds => text().named('assigned_to').nullable()();
  BoolColumn get adminAdvocate =>
      boolean().withDefault(const Constant(false))();
  TextColumn get userImage => text().nullable()();
  RealColumn get userImageSize =>
      real().withDefault(const Constant(0)).nullable()();
  DateTimeColumn get joiningDate => dateTime().nullable()();
  DateTimeColumn get terminatedAt => dateTime().nullable()();
  // Last day actually worked (date-only). Final payroll runs up to it.
  DateTimeColumn get lastWorkingDate => dateTime().nullable()();
  TextColumn get userId => text().nullable()();
  BoolColumn get firmCreated => boolean().withDefault(const Constant(false))();
  BoolColumn get userDetailsCreated =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get employeeFirstLogin =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get emailVerifiedForEmp =>
      boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  IntColumn get pin => integer().nullable()();
  IntColumn get screenTimeout => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'users';
}

// ─── 4. Districts ───────────────────────────────────────────
class Districts extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get districtName => text().nullable()();
  TextColumn get state => text().nullable()();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'district';
}

// ─── 10. AppNotifications ───────────────────────────────────
class AppNotifications extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get title => text().nullable()();
  TextColumn get body => text().named('text').nullable()();
  TextColumn get routePage => text().nullable()();
  BoolColumn get withSound => boolean().withDefault(const Constant(true))();
  TextColumn get imageUrl => text().nullable()();
  TextColumn get sendTo => text().nullable()(); // JSON-encoded UUID array

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'notifications';
}

// ─── 11. Cases ──────────────────────────────────────────────
class Cases extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get state => text().nullable()();
  TextColumn get district => text().nullable()();
  TextColumn get districtId => text().nullable().references(Districts, #id)();
  DateTimeColumn get caseFillingDate => dateTime().nullable()();
  TextColumn get court => text().nullable()();
  TextColumn get highCourt => text().nullable().named('high_court')();
  TextColumn get bench => text().nullable()();
  TextColumn get tribunal => text().nullable()();
  TextColumn get subBench => text().nullable().named('sub_bench')();
  TextColumn get tribunalLocation =>
      text().nullable().named('tribunal_location')();
  TextColumn get courtComplex => text().nullable().named('court_complex')();
  TextColumn get courtComplexId => text().nullable()();
  TextColumn get caseNumber => text().nullable()();
  TextColumn get caseType => text().nullable()();
  TextColumn get cnrNumber => text().nullable()();
  TextColumn get courtProceeding => text().nullable()();
  TextColumn get caseStatus => text().nullable()();
  DateTimeColumn get decisionDate => dateTime().nullable()();
  TextColumn get verdict => text().nullable()();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get applicantAdvocateId => text().nullable()();
  TextColumn get applicantAdvocateName => text().nullable()();
  TextColumn get respondentAdvocateId => text().nullable()();
  TextColumn get respondentAdvocateName => text().nullable()();
  TextColumn get courtNumber => text().nullable()();
  TextColumn get judge => text().nullable()();
  TextColumn get caseFillingType => text().nullable()();
  TextColumn get finalOrderJudgementFile => text().nullable()();
  RealColumn get finalOrderJudgementFileSize =>
      real().withDefault(const Constant(0)).nullable()();
  TextColumn get diaryNo => text().nullable()();
  TextColumn get applicantClientId => text().nullable()();
  TextColumn get respondentClientId => text().nullable()();
  TextColumn get applicantName => text().nullable()();
  TextColumn get respondentName => text().nullable()();
  TextColumn get applicantAddress => text().nullable()();
  TextColumn get respondentAddress => text().nullable()();
  TextColumn get applicantContactNumber => text().nullable()();
  TextColumn get respondentContactNumber => text().nullable()();
  TextColumn get applicantAdvocateLogs => text().nullable()();
  TextColumn get respondentAdvocateLogs => text().nullable()();
  TextColumn get policeStation => text().nullable()();
  TextColumn get investigationOfficer => text().nullable()();
  TextColumn get underSection => text().nullable()();
  TextColumn get firNumber => text().nullable()();
  TextColumn get investigationOfficerContactNumber => text().nullable()();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

// ─── 12. HearingDates ───────────────────────────────────────
class HearingDates extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get date => dateTime().nullable()();
  TextColumn get caseId => text().nullable().references(Cases, #id)();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get summary => text().nullable()();
  TextColumn get assignedTo => text().nullable().references(AppUsers, #id)();
  TextColumn get hearingMode => text().nullable()();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'hearing_date';
}

// ─── 13. AppTasks ───────────────────────────────────────────
class AppTasks extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get caseId => text().nullable().references(Cases, #id)();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get taskType => text().named('task_type').nullable()();
  BoolColumn get pending => boolean().withDefault(const Constant(false))();
  TextColumn get taskDetails => text().named('task_details').nullable()();
  TextColumn get taskCreatedBy => text().nullable().references(AppUsers, #id)();
  TextColumn get taskPriority => text().named('task_priority').nullable()();
  DateTimeColumn get dueDate => dateTime().nullable().named('due_date')();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'tasks';
}

// ─── 14. [REMOVED] CaseApprovals ───────────────────────────
// CaseApprovals table was removed in schema version 7.

// ─── 15. AssignedTasks ──────────────────────────────────────
class AssignedTasks extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  DateTimeColumn get actualSubmittedDate => dateTime().nullable()();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  DateTimeColumn get expectedSubmissionDate => dateTime().nullable()();
  TextColumn get redoReason => text().nullable()();
  BoolColumn get pending => boolean().withDefault(const Constant(false))();
  BoolColumn get redo => boolean().withDefault(const Constant(false))();
  BoolColumn get submitted => boolean().withDefault(const Constant(false))();
  TextColumn get assignedTo => text().nullable().references(AppUsers, #id)();
  TextColumn get taskId => text().nullable().references(AppTasks, #id)();
  TextColumn get submissionMessage => text().nullable()();
  TextColumn get logs =>
      text().nullable()(); // JSON-encoded list of log entries

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'assigned_task';
}

// ─── 16. Appointments ───────────────────────────────────────
class Appointments extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get customerName => text().nullable()();
  DateTimeColumn get appointmentDate => dateTime().nullable()();
  TextColumn get customerPhoneNumber => text().nullable()();
  TextColumn get customerEmail => text().nullable()();
  TextColumn get customerType => text().nullable()();
  TextColumn get message => text().nullable()();
  TextColumn get createdBy => text().nullable().references(AppUsers, #id)();
  TextColumn get clientId => text().nullable().references(Clients, #id)();
  DateTimeColumn get fromTime => dateTime().nullable()();
  DateTimeColumn get toTime => dateTime().nullable()();
  BoolColumn get resheduled => boolean().withDefault(const Constant(false))();
  TextColumn get appointmentFor =>
      text().nullable().references(AppUsers, #id)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

// ─── 17. Profiles ───────────────────────────────────────────
class Profiles extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get userId => text().nullable()();
  TextColumn get fcmToken => text().nullable()();
  TextColumn get platform => text().nullable()();
  TextColumn get deviceCode => text().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

// ─── 18. LastNotificationUpdatedAt ──────────────────────────
class LastNotificationUpdatedAts extends Table {
  TextColumn get id => text()();
  DateTimeColumn get lastUpdatedAt =>
      dateTime().withDefault(currentDateAndTime)();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'last_notification_updated_at';
}

// ─── 19. Clients ───────────────────────────────────────────
class Clients extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get name => text().nullable()();
  TextColumn get contactNumber1 =>
      text().named('contact_number_1').nullable()();
  TextColumn get contactNumber2 =>
      text().named('contact_number_2').nullable()();
  TextColumn get email => text().nullable()();
  TextColumn get address => text().nullable()();
  TextColumn get state => text().nullable()();
  TextColumn get pincode => text().nullable()();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get fathersName => text().nullable()();
  TextColumn get spouseName => text().nullable()();
  BoolColumn get org => boolean().withDefault(const Constant(false))();
  TextColumn get contactPersonNameForOrg => text().nullable()();
  TextColumn get contactPersonDesignationForOrg =>
      text().nullable().named('contact_person_designation_for_org')();
  TextColumn get clientSource => text().nullable()();
  TextColumn get refFirmName => text().nullable()();
  TextColumn get firmContactNumber => text().nullable()();
  TextColumn get refFirmContactPersonName => text().nullable()();
  TextColumn get refFirmAddress => text().nullable()();
  TextColumn get balance => text().nullable()();
  TextColumn get refFirmEmail => text().nullable().named('ref_firm_email')();

  /// The client's 15-character GSTIN when it is GST-registered. Drives the
  /// GSTR-1 split between B2B (registered) and B2C (unregistered) and the
  /// reverse-charge treatment of legal services. Null = unregistered.
  TextColumn get gstNumber => text().nullable().named('gst_number')();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'clients';
}

// ─── 22. Permissions ────────────────────────────────────────
// Each text column stores a JSON-encoded list of tab IDs that have that
// permission enabled, e.g. '["cases","calendar"]'.
class Permissions extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get dsgId => text().nullable().references(Designation, #id)();
  TextColumn get empId => text().nullable()();
  // tab_id removed — permissions are now per dsg/emp, with arrays of tab IDs.
  TextColumn get managesApproval => text().withDefault(const Constant('[]'))();
  TextColumn get canView => text().withDefault(const Constant('[]'))();
  TextColumn get canViewAll => text().withDefault(const Constant('[]'))();
  TextColumn get canCreate => text().withDefault(const Constant('[]'))();
  TextColumn get createNeedsApproval =>
      text().withDefault(const Constant('[]'))();
  TextColumn get canUpdate => text().withDefault(const Constant('[]'))();
  TextColumn get updateNeedsApproval =>
      text().withDefault(const Constant('[]'))();
  TextColumn get canDelete => text().withDefault(const Constant('[]'))();
  TextColumn get deleteNeedsApproval =>
      text().withDefault(const Constant('[]'))();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

// ─── 23. GlobalApproval ──────────────────────────────────────
class GlobalApprovals extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get description => text().nullable()();
  TextColumn get approvalType => text().nullable()();
  TextColumn get status => text().nullable()();
  TextColumn get approvedBy => text().nullable().references(AppUsers, #id)();
  DateTimeColumn get approvedDate => dateTime().nullable()();
  TextColumn get actionBy => text().nullable().references(AppUsers, #id)();
  TextColumn get deniedBy => text().nullable().references(AppUsers, #id)();
  DateTimeColumn get deniedDate => dateTime().nullable()();
  TextColumn get deniedReason => text().nullable()();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get relatedTableName => text().named('table_name').nullable()();
  TextColumn get newData => text().named('new_data').nullable()();
  TextColumn get oldData => text().named('old_data').nullable()();
  TextColumn get updateOrDeleteRowId =>
      text().named('update_or_delete_row_id').nullable()();
  RealColumn get totalFileUploadedSize =>
      real().withDefault(const Constant(0)).nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'global_approval';
}

// ─── 24. Logs ─────────────────────────────────────────────
class Logs extends Table {
  TextColumn get id => text()(); // UUID
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get userId => text().nullable().references(AppUsers, #id)();
  TextColumn get action => text().nullable()();
  TextColumn get affectedTable => text().nullable().named('table_name')();
  TextColumn get rowId => text().nullable()();
  TextColumn get description => text().nullable()();
  TextColumn get source => text().nullable()();
  TextColumn get status => text().nullable()();
  TextColumn get errorMessage => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

// ─── 25. AppointmentAccess ────────────────────────────────
class AppointmentAccess extends Table {
  TextColumn get id => text()(); // UUID
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get ownerId => text().nullable().references(AppUsers, #id)();
  TextColumn get accessGivenTo => text().nullable().references(AppUsers, #id)();
  BoolColumn get create => boolean().withDefault(const Constant(false))();
  BoolColumn get update => boolean().withDefault(const Constant(false))();
  BoolColumn get delete => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'appointment_access';
}

// ─── 26. Services ───────────────────────────────────────────
class Services extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get serviceName => text().nullable()();
  RealColumn get amount => real().nullable()();
  IntColumn get gst => integer().nullable().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

// ─── 27. Invoices ───────────────────────────────────────────
class Invoices extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get invoiceNumber => text().nullable()();
  DateTimeColumn get invoiceDate => dateTime().nullable()();
  TextColumn get clientId => text().nullable().references(Clients, #id)();
  TextColumn get items => text().nullable()(); // Stores JSON-encoded string
  RealColumn get grandTotal => real().nullable()();
  IntColumn get tdsPercentage => integer().nullable()();
  RealColumn get receiptAmount => real().nullable()();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get saleType =>
      text().nullable().withDefault(const Constant('Credit'))();
  // Frozen copy (JSON) of the bank account this invoice was saved with, so
  // editing or deleting an account later never changes an issued bill.
  TextColumn get bankDetails => text().nullable()();
  // Whether the PAN number is printed on THIS invoice. Only set when the
  // layout asks "show PAN on this bill?" at save time; null = follow the
  // layout's Show PAN Number setting.
  BoolColumn get showPanNumber => boolean().nullable()();
  // Reference details typed on the bill and printed in a card above the
  // items table. See Accounts/Invoice/Common/invoice_reference_details.dart.
  TextColumn get fileNumber => text().nullable()();
  TextColumn get sourcingPersonName => text().nullable()();
  TextColumn get loanAccountNumber => text().nullable()();
  TextColumn get customerPhoneNumber => text().nullable()();
  TextColumn get sourcingPersonPhoneNumber => text().nullable()();
  // Free-text subject line (2+ lines in the bill form), printed below the
  // reference details only when filled in.
  TextColumn get subject => text().nullable()();
  // Optional case the bill is tagged to. No Drift reference: under partial
  // sync the case may not be on this device.
  TextColumn get caseId => text().nullable()();
  // JSON list of the reference cards after the first one (the first lives in
  // fileNumber .. sourcingPersonPhoneNumber). See InvoiceReferenceControllers.
  TextColumn get referenceDetails => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'invoice';
}

// ─── 28. InvoiceTemplates ───────────────────────────────────
class InvoiceTemplates extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get templateType => text().nullable()();
  TextColumn get color => text().nullable()();
  TextColumn get font => text().nullable()();
  BoolColumn get showFirmLogo => boolean().nullable()();
  TextColumn get logoSource => text().nullable()();
  TextColumn get customLogoUrl => text().nullable()();
  TextColumn get firmNameSource => text().nullable()();
  TextColumn get customFirmName => text().nullable()();
  TextColumn get firmAddressSource => text().nullable()();
  TextColumn get customFirmAddress => text().nullable()();
  TextColumn get firmEmailSource => text().nullable()();
  TextColumn get customFirmEmail => text().nullable()();
  TextColumn get firmPhoneNumberSource => text().nullable()();
  TextColumn get customFirmPhoneNumber => text().nullable()();
  BoolColumn get showTermsAndCondition => boolean().nullable()();
  TextColumn get termsAndConditionData => text().nullable()();
  BoolColumn get showBankDetails => boolean().nullable()();
  TextColumn get bankName => text().nullable()();
  TextColumn get accountHolderName => text().nullable()();
  TextColumn get accountNumber => text().nullable()();
  TextColumn get ifscCode => text().nullable()();
  TextColumn get upiId => text().nullable()();
  BoolColumn get showSignatureArea => boolean().nullable()();
  TextColumn get signatoryTitel => text().nullable()();
  BoolColumn get showImageSignature => boolean().nullable()();
  TextColumn get signatureUrl => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'invoice_templates';
}

// ─── 29. InvoiceSettings ────────────────────────────────────
class InvoiceSettings extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get templateType => text().nullable()();
  TextColumn get color => text().nullable()();
  TextColumn get font => text().nullable()();
  BoolColumn get showFirmLogo => boolean().nullable()();
  TextColumn get logoSource => text().nullable()();
  TextColumn get customLogoUrl => text().nullable()();
  TextColumn get firmNameSource => text().nullable()();
  TextColumn get customFirmName => text().nullable()();
  TextColumn get firmAddressSource => text().nullable()();
  TextColumn get customFirmAddress => text().nullable()();
  TextColumn get firmEmailSource => text().nullable()();
  TextColumn get customFirmEmail => text().nullable()();
  TextColumn get firmPhoneNumberSource => text().nullable()();
  TextColumn get customFirmPhoneNumber => text().nullable()();
  BoolColumn get showTermsAndCondition => boolean().nullable()();
  TextColumn get termsAndConditionData => text().nullable()();
  BoolColumn get showBankDetails => boolean().nullable()();
  TextColumn get bankName => text().nullable()();
  TextColumn get accountHolderName => text().nullable()();
  TextColumn get accountNumber => text().nullable()();
  TextColumn get ifscCode => text().nullable()();
  TextColumn get upiId => text().nullable()();
  BoolColumn get showSignatureArea => boolean().nullable()();
  TextColumn get signatoryTitel => text().nullable()();
  BoolColumn get showImageSignature => boolean().nullable()();
  TextColumn get signatureUrl => text().nullable()();
  BoolColumn get showAdvokAdd =>
      boolean().withDefault(const Constant(true)).nullable()();
  TextColumn get gstNumber => text().nullable()();
  TextColumn get panNumber => text().nullable()();
  BoolColumn get showPanNumber =>
      boolean().withDefault(const Constant(false)).nullable()();
  // When true (and the PAN is shown), saving an invoice asks whether to print
  // the PAN on that bill; false = every bill follows showPanNumber.
  BoolColumn get askPanOnInvoice =>
      boolean().withDefault(const Constant(false)).nullable()();
  TextColumn get gstNumberSource => text().nullable()();
  TextColumn get panNoSource => text().nullable()();
  BoolColumn get showQtyColumn =>
      boolean().withDefault(const Constant(true)).nullable()();
  BoolColumn get showDiscountColumn =>
      boolean().withDefault(const Constant(true)).nullable()();
  // Payment QR / UPI section (shown beside the bank details). The UPI ID
  // itself lives in the existing `upiId` column.
  BoolColumn get showPaymentQr =>
      boolean().withDefault(const Constant(false)).nullable()();
  TextColumn get paymentQrUrl => text().nullable()();
  BoolColumn get showPaymentUpi =>
      boolean().withDefault(const Constant(false)).nullable()();
  // Display size of the firm logo / signature / payment QR, as a percentage of
  // the default size (100 = default).
  IntColumn get logoSizePercent =>
      integer().withDefault(const Constant(100)).nullable()();
  IntColumn get signatureSizePercent =>
      integer().withDefault(const Constant(100)).nullable()();
  IntColumn get paymentQrSizePercent =>
      integer().withDefault(const Constant(100)).nullable()();
  // All bank accounts of the firm (JSON list, one flagged is_default) and
  // whether the user picks one each time an invoice is saved. The single
  // bankName / accountNumber / ... columns above mirror the default account.
  TextColumn get bankAccounts => text().nullable()();
  BoolColumn get selectBankOnInvoice =>
      boolean().withDefault(const Constant(false)).nullable()();
  // Invoice number format: <prefix><sep>[<FY><sep>]<4-digit running number>.
  // See Invoice_Layout/Common/invoice_number_format.dart.
  TextColumn get invoiceNumberPrefix =>
      text().withDefault(const Constant('INV')).nullable()();
  TextColumn get invoiceNumberSeparator =>
      text().withDefault(const Constant('-')).nullable()();
  BoolColumn get invoiceNumberShowFy =>
      boolean().withDefault(const Constant(true)).nullable()();
  TextColumn get invoiceNumberFyFormat =>
      text().withDefault(const Constant('YY-YY')).nullable()();
  // Reference details card on the invoice (file number, loan account, ...).
  // `referenceDetailFields` is a comma-separated list of the field keys to
  // print; null/empty means every field.
  BoolColumn get showReferenceDetails =>
      boolean().withDefault(const Constant(true)).nullable()();
  TextColumn get referenceDetailFields => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'invoice_settings';
}

// ─── 30. RecurringExpenseHeaders ───────────────────────────────────
class RecurringExpenseHeaders extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get recuringName => text().nullable()();
  IntColumn get recuringExpenceRenewDayOfMonth => integer().nullable()();
  DateTimeColumn get recuringExpenceStopDate => dateTime().nullable()();
  TextColumn get recuringExpenceDetails => text().nullable()();
  RealColumn get recuringAmount => real().nullable()();
  TextColumn get fileUploadUrl => text().nullable()();
  RealColumn get fileUploadUrlSize =>
      real().withDefault(const Constant(0)).nullable()();
  TextColumn get recurringType => text().nullable()();
  TextColumn get recuringExpenceRenewDayOfWeek => text().nullable()();
  TextColumn get transactionType => text().nullable()();
  // UPI app used (e.g. 'Google Pay'); only set when transactionType == 'UPI'.
  TextColumn get upiApp => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'recurring_expense_header';
}

// ─── 31. Expenses ───────────────────────────────────────────
class Expenses extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get expenceDetails => text().nullable()();
  RealColumn get expenceAmount => real().nullable()();
  TextColumn get expenceNumber => text().nullable()();
  DateTimeColumn get date => dateTime().nullable()();
  TextColumn get purchaseType => text().nullable()();
  TextColumn get recurringExpenseHeaderId =>
      text().nullable().references(RecurringExpenseHeaders, #id)();
  RealColumn get paymentAmount => real().nullable()();
  TextColumn get transactionType => text().nullable()();
  // Optional bank / UPI reference number entered by the user.
  TextColumn get transactionId => text().nullable()();
  // UPI app used (e.g. 'Google Pay'); only set when transactionType == 'UPI'.
  TextColumn get upiApp => text().nullable()();
  TextColumn get expenceFileUrl => text().nullable()();
  RealColumn get expenceFileUrlSize =>
      real().withDefault(const Constant(0)).nullable()();
  // JSON-encoded list of credit payments: [{date, amount, mode, note, created_at}]
  TextColumn get creditPaymentHistory => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'expenses';
}

// ─── 32. ReceiptPayment ─────────────────────────────────────
class ReceiptPayment extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  DateTimeColumn get paymentDate => dateTime().nullable()();
  TextColumn get transactionType => text().nullable()();
  TextColumn get summary => text().nullable()();
  RealColumn get paymentAmount => real().nullable()();
  TextColumn get paymentNumber => text().nullable()();
  TextColumn get clientId => text().nullable().references(Clients, #id)();
  TextColumn get perInvoicePayment => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'receipt_payment';
}

// ─── 33. FileManager ──────────────────────────────────────────
class FileManager extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get folderOrFile => text().nullable()();
  TextColumn get folderName => text().nullable()();
  TextColumn get fileName => text().nullable()();
  TextColumn get fileType => text().nullable()();
  TextColumn get folderId => text().nullable()();
  RealColumn get fileSize => real().nullable()();
  TextColumn get fileUrl => text().nullable()();
  BoolColumn get trash => boolean().withDefault(const Constant(false))();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get permission =>
      text().nullable()(); // JSONB – stores arbitrary permission JSON

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'file_manager';
}

// ─── 34. Attendance ──────────────────────────────────────────
class Attendance extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get employeeId => text().nullable().references(AppUsers, #id)();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  DateTimeColumn get date => dateTime().nullable()();
  RealColumn get checkInLongitude => real().nullable()();
  RealColumn get checkInLatitude => real().nullable()();
  TextColumn get checkInLocationAddress => text().nullable()();
  TextColumn get checkInQrOrCodeOrNone =>
      text().withDefault(const Constant('none'))();
  RealColumn get checkOutLongitude => real().nullable()();
  RealColumn get checkOutLatitude => real().nullable()();
  TextColumn get checkOutLocationAddress => text().nullable()();
  TextColumn get checkOutQrOrCodeOrNone => text().nullable()();
  TextColumn get message => text().nullable()();
  DateTimeColumn get startsAt => dateTime().nullable()();
  DateTimeColumn get endsAt => dateTime().nullable()();
  TextColumn get officeOrField => text().nullable()();
  RealColumn get checkinDistanceFromOffice => real().nullable()();
  RealColumn get checkoutDistanceFromOffice => real().nullable()();
  TextColumn get markedById => text().nullable().references(AppUsers, #id)();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'attendance';
}

// ─── 35. AttendanceConfiguration ──────────────────────────────
class AttendanceConfigurations extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  BoolColumn get selfServiceAttendance =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get setCheckinTimeGlobal =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get setCheckoutTimeGlobal =>
      boolean().withDefault(const Constant(false))();
  IntColumn get checkinGraceMinutes =>
      integer().withDefault(const Constant(0))();
  BoolColumn get needLocation => boolean().withDefault(const Constant(false))();
  TextColumn get firmLocationLatLon => text().nullable()();
  IntColumn get maxDistanceAllowed =>
      integer().withDefault(const Constant(100)).nullable()();
  BoolColumn get useQr => boolean().withDefault(const Constant(false))();
  BoolColumn get otpAttendance =>
      boolean().withDefault(const Constant(false))();
  TextColumn get otpRecepentType => text().nullable()();
  TextColumn get customUsersForOtp => text().nullable()();
  IntColumn get otpValidityDuration =>
      integer().withDefault(const Constant(5)).nullable()();
  BoolColumn get fieldAttendance =>
      boolean().withDefault(const Constant(false))();
  TextColumn get eligableUserForField => text().nullable()();
  TextColumn get selectedFirmAddress => text().nullable()();
  BoolColumn get allowOutsideMaxDistance =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get allowCheckin => boolean().withDefault(const Constant(true))();
  BoolColumn get deductOnAbsent =>
      boolean().withDefault(const Constant(false))();
  TextColumn get absentDeductionType =>
      text().withDefault(const Constant('per_day_salary'))();
  RealColumn get absentCustomDeductionAmount => real().nullable()();
  TextColumn get absentDeductionCustomAssignedTo =>
      text().withDefault(const Constant('[]'))();
  TextColumn get absentDeductionAssignmentType =>
      text().withDefault(const Constant('all'))();
  TextColumn get workingDays => text().withDefault(const Constant('[]'))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'attendance_configuration';
}

// ─── 36. Leaves ──────────────────────────────────────────────
class Leaves extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get leaveDetails => text().named('leave_details').nullable()();
  TextColumn get appliedById => text().nullable().references(AppUsers, #id)();
  TextColumn get status => text().nullable()();
  TextColumn get leaveTypeId =>
      text().named('leave_type_id').nullable().references(LeaveTypes, #id)();
  TextColumn get leavePackageId => text()
      .named('leave_package_id')
      .nullable()
      .references(LeavePackages, #id)();
  RealColumn get numberOfDays => real().nullable()();
  DateTimeColumn get fromDate => dateTime().nullable()();
  DateTimeColumn get uptoDate => dateTime().nullable()();
  TextColumn get approvedOrDeniedById =>
      text().nullable().references(AppUsers, #id)();
  TextColumn get deniedReason => text().nullable()();
  TextColumn get firmId =>
      text().named('firm_id').nullable().references(Firms, #id)();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'leaves';
}

// ─── 37. LeaveType ───────────────────────────────────────────
class LeaveTypes extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get leaveName => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'leave_type';
}

// ─── 38. LeavePackages ────────────────────────────────────────
class LeavePackages extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId =>
      text().named('firm_id').nullable().references(Firms, #id)();
  TextColumn get leaveTypeId =>
      text().named('leave_type_id').nullable().references(LeaveTypes, #id)();
  TextColumn get fyYear => text().named('fy_year').nullable()();
  RealColumn get numberOfDays => real().named('number_of_days').nullable()();
  BoolColumn get monthlyCap =>
      boolean().named('monthly_cap').withDefault(const Constant(false))();
  TextColumn get maxMonthlyCap => text().named('max_monthly_cap').nullable()();
  BoolColumn get assignedToAll =>
      boolean().named('assigned_to_all').withDefault(const Constant(true))();
  // JSON-encoded UUID array
  TextColumn get customAssignedTo =>
      text().named('custom_assigned_to').withDefault(const Constant('[]'))();
  BoolColumn get deductMoney =>
      boolean().named('deduct_money').withDefault(const Constant(false))();
  TextColumn get amountDeductionType =>
      text().named('amount_deduction_type').nullable()();
  RealColumn get customDeductionAmount =>
      real().named('custom_deduction_amount').nullable()();
  TextColumn get unusedLeaveType =>
      text().named('unused_leave_type').nullable()();
  IntColumn get carryForwardYears =>
      integer().named('carry_forward_years').nullable()();
  BoolColumn get allowPastDate =>
      boolean().named('allow_past_date').withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'leave_package';
}

// ─── 39. HolidayLists ─────────────────────────────────────────
class HolidayLists extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId =>
      text().named('firm_id').nullable().references(Firms, #id)();
  DateTimeColumn get holidayDate =>
      dateTime().named('holiday_date').nullable()();
  TextColumn get holidayDetails => text().named('holiday_details').nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'holiday_list';
}

// ─── 40. Gst ──────────────────────────────────────────────────
class Gst extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId =>
      text().named('firm_id').nullable().references(Firms, #id)();
  BoolColumn get applyToAll => boolean().named('apply_to_all').nullable()();
  IntColumn get gstPercentage => integer().named('gst_percentage').nullable()();
  TextColumn get hsnCode => text().named('hsn_code').nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'gst';
}

// ─── 41. PerEmpSalary ────────────────────────────────────────
class PerEmpSalary extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId =>
      text().named('firm_id').nullable().references(Firms, #id)();
  TextColumn get employeeId =>
      text().named('employee_id').nullable().references(AppUsers, #id)();
  // JSONB on Supabase — stored as a JSON-encoded string locally.
  TextColumn get activeSalaryBreakup =>
      text().named('active_salary_breakup').nullable()();
  RealColumn get totalSalary => real().named('total_salary').nullable()();
  TextColumn get payoutType => text().named('payout_type').nullable()();
  // JSONB on Supabase — list of previous salary breakups. On every edit the
  // old active breakup is appended here and the new one becomes active.
  TextColumn get salaryBreakupHistory =>
      text().named('salary_breakup_history').nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'per_emp_salary';
}

// ─── 42. EmpBankDetails ──────────────────────────────────────
class EmpBankDetails extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId =>
      text().named('firm_id').nullable().references(Firms, #id)();
  TextColumn get employeeId =>
      text().named('employee_id').nullable().references(AppUsers, #id)();
  TextColumn get bankName => text().named('bank_name').nullable()();
  TextColumn get ifscCode => text().named('ifsc_code').nullable()();
  TextColumn get accountNumber => text().named('account_number').nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'emp_bank_details';
}

// ─── 43. LoanConfigurations ──────────────────────────────────
class LoanConfigurations extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  IntColumn get eligibilityValue => integer().withDefault(const Constant(1))();
  TextColumn get eligibilityUnit =>
      text().withDefault(const Constant('months'))();
  IntColumn get minLoanAmount => integer().nullable()();
  IntColumn get maxLoanAmount =>
      integer().withDefault(const Constant(10000)).nullable()();

  /// Repayment tenure limits in months: the shortest and longest period an
  /// employee can take to repay a loan. Nullable — empty means no limit.
  IntColumn get minTenureMonths =>
      integer().withDefault(const Constant(1)).nullable()();
  IntColumn get maxTenureMonths =>
      integer().withDefault(const Constant(12)).nullable()();
  BoolColumn get multipleLoansAllowed =>
      boolean().withDefault(const Constant(false))();

  /// Auto-deny switch: when on, loan requests that stay 'Pending' with no
  /// admin action are denied automatically after [autoDenyDays] days of
  /// submission. [autoDenyDays] is ignored while this is off.
  BoolColumn get autoDenyEnabled =>
      boolean().withDefault(const Constant(false))();

  /// Grace period (in days after submission) before a pending loan request
  /// is auto denied. Nullable — falls back to a default of 7 when unset.
  IntColumn get autoDenyDays =>
      integer().withDefault(const Constant(7)).nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'loan_configuration';
}

// ─── 44. Loans ───────────────────────────────────────────────

/// Employee loans: applications, approvals and the repayment lifecycle.
///
/// One row per loan request. The [status] lifecycle mirrors the Loan page's
/// UI states: 'Pending' → 'Approved' → 'Active' → 'Settled', or
/// 'Pending' → 'Rejected'. Amounts are stored as doubles (double precision
/// on Supabase) to match the Expenses/PerEmpSalary convention.
class Loans extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId =>
      text().named('firm_id').nullable().references(Firms, #id)();
  TextColumn get employeeId =>
      text().named('employee_id').nullable().references(AppUsers, #id)();

  /// Display title of the loan, e.g. 'Vehicle Loan'.
  TextColumn get loanTitle => text().named('loan_title').nullable()();

  /// Sanctioned principal amount.
  RealColumn get loanAmount => real().named('loan_amount').nullable()();

  /// Outstanding amount still to be repaid; equals [loanAmount] until
  /// repayment starts and reaches 0 when the loan is settled.
  RealColumn get balanceAmount => real().named('balance_amount').nullable()();

  /// Fixed monthly instalment; null when the repayment is not per-month.
  RealColumn get emiAmount => real().named('emi_amount').nullable()();

  /// Approved repayment tenure in months.
  IntColumn get tenureMonths => integer().named('tenure_months').nullable()();

  /// 'Pending' | 'Approved' | 'Rejected' | 'Active' | 'Settled'.
  TextColumn get status => text().withDefault(const Constant('Pending'))();

  /// Employee's stated reason/purpose for requesting the loan.
  TextColumn get reason => text().nullable()();

  /// First month the EMI is deducted, stored as 'yyyy-MM' (e.g. '2026-10').
  /// Only the year and month are recorded — the deduction happens on a
  /// payroll date inside that month, so no day is stored. The schedule
  /// starts the month after the application is submitted.
  TextColumn get emiStartMonthYear =>
      text().named('emi_start_month_year').nullable()();

  /// Last month the EMI is deducted, stored as 'yyyy-MM'. Equals
  /// [emiStartMonthYear] + [tenureMonths] − 1, so a loan has exactly
  /// [tenureMonths] instalment months.
  TextColumn get emiEndMonthYear =>
      text().named('emi_end_month_year').nullable()();

  /// Month the loan was fully repaid (status 'Settled'), stored as 'yyyy-MM'
  /// like the EMI window — a settlement is recorded within a payroll month,
  /// not on a specific day.
  TextColumn get settledOn => text().named('settled_on').nullable()();

  /// Admin who approved or denied the request (Leaves' convention:
  /// a single approver column for both actions).
  TextColumn get approvedOrDeniedById => text()
      .named('approved_or_denied_by_id')
      .nullable()
      .references(AppUsers, #id)();
  DateTimeColumn get approvedOrDeniedDate =>
      dateTime().named('approved_or_denied_date').nullable()();

  /// Reason entered when denying the request.
  TextColumn get deniedReason => text().named('denied_reason').nullable()();

  /// Repayment schedule / statement entries stored as JSONB on Supabase,
  /// e.g. `[{"month": "...", "amount": 1000, "is_paid": true, "balance_after": 5000}, ...]`.
  TextColumn get statement =>
      text().named('statement').nullable().withDefault(const Constant('[]'))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'loan';
}

// ─── 45. PayrollConfigurations ───────────────────────────────

/// Firm-wide payroll settings: the Provident Fund (PF) setup.
///
/// Payslips are generated on demand from the employee's Payslips tab, with
/// the salary payment date picked in the generation dialog — there is no
/// per-firm generation/payment mode or day anymore (the columns were
/// dropped from both Supabase and the local schema).
///
/// Single configuration row per firm, mirroring attendance_configuration
/// and loan_configuration.
class PayrollConfigurations extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId => text().nullable().references(Firms, #id)();

  /// Whether Provident Fund (PF) is enabled for the firm. Can only be true
  /// when [epfoEstablishmentId] is set.
  BoolColumn get pfEnabled => boolean().withDefault(const Constant(false))();

  /// EPFO Establishment ID required when PF is enabled; null/empty means
  /// PF cannot stay enabled.
  TextColumn get epfoEstablishmentId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'payroll_configuration';
}

// ─── 46. PerEmployeePfConfigs ────────────────────────────────

/// Per-employee Provident Fund (PF) configuration, mirroring the EPF rules:
/// the employee contributes 12% of the PF wage, the employer contributes
/// another 12% which is split into EPS (8.33%) and EPF (3.67%).
///
/// One row per (firm, employee). The wage configuration lives in the
/// [activePf] JSON snapshot (`pf_wage_type` decides where the PF wage comes
/// from: 'basic_salary' resolves it live from the employee's per_emp_salary
/// breakup "Basic Salary" component, while 'custom' uses the snapshotted
/// amount). Every wage change archives the previous snapshot into
/// [pfHistory].
class PerEmployeePfConfigs extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId => text().nullable().references(Firms, #id)();
  TextColumn get employeeId =>
      text().named('employee_id').nullable().references(AppUsers, #id)();

  /// Universal Account Number (UAN), 12 digits.
  TextColumn get uanNumber => text().named('uan_number').nullable()();

  /// PF Member ID, e.g. 'WB/CAL/0012345/000/0001234'.
  TextColumn get pfMemberId => text().named('pf_member_id').nullable()();

  /// Date the employee joined the PF scheme.
  DateTimeColumn get pfJoiningDate =>
      dateTime().named('pf_joining_date').nullable()();

  /// JSONB on Supabase — snapshot of the active PF calculation:
  /// `{id, pf_wage_for_calculation, pf_wage_type, employee_pf_percentage,
  /// employeer_eps_percentage, employeer_epf_percentage}`. The `id` is a
  /// UUID regenerated every time the wage amount changes.
  TextColumn get activePf => text().named('active_pf').nullable()();

  /// JSONB on Supabase — list of previous [activePf] snapshots (oldest
  /// first), appended every time the wage configuration changes.
  TextColumn get pfHistory => text().named('pf_history').nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'per_employee_pf_config';
}

// ─── 47. PayslipLists ────────────────────────────────────────

/// One payslip record per payroll month: which additions and deductions
/// made up the salary, which PF calculation snapshot it was computed with,
/// when the payslip was generated and when the salary was paid.
///
/// [monthYear] identifies the payroll month (e.g. '2026-09'), the
/// salary additions / deductions are stored as JSONB on Supabase, and
/// [pfJsonId] points at the PF snapshot id inside
/// per_employee_pf_config.active_pf.
class PayslipLists extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId => text().nullable().references(Firms, #id)();

  /// Employee this payslip belongs to.
  TextColumn get employeeId =>
      text().named('employee_id').nullable().references(AppUsers, #id)();

  /// Payroll month this payslip belongs to, e.g. '2026-09'.
  TextColumn get monthYear => text().nullable()();

  /// JSONB on Supabase — salary additions applied on this payslip.
  TextColumn get salaryAddition => text().nullable()();

  /// JSONB on Supabase — salary deductions applied on this payslip.
  TextColumn get salaryDeduction => text().nullable()();

  /// Id of the PF calculation JSON snapshot used for this payslip (matches
  /// the `id` inside per_employee_pf_config.active_pf).
  TextColumn get pfJsonId => text().nullable()();

  /// Date the payslip was generated.
  DateTimeColumn get payslipGeneratedDate => dateTime().nullable()();

  /// Date the salary was marked as paid.
  DateTimeColumn get salaryPaidDate => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'payslip_list';
}

// ─── 48. EmpPayrollAdditions ────────────────────────────────────
class EmpPayrollAdditions extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId =>
      text().named('firm_id').nullable().references(Firms, #id)();
  TextColumn get employeeId =>
      text().named('employee_id').nullable().references(AppUsers, #id)();

  /// Addition title/name, e.g. 'Internet & Work-From-Home Allowance'.
  TextColumn get name => text()();

  /// Monthly recurring amount in INR.
  RealColumn get amount => real()();

  /// Category e.g. 'Allowance', 'Incentive', 'Reimbursement', 'Special Pay', 'Bonus', 'Other'.
  TextColumn get category => text().nullable()();

  /// Frequency e.g. 'Monthly'.
  TextColumn get frequency => text().withDefault(const Constant('Monthly'))();

  /// First payroll month this addition applies from in 'yyyy-MM' format (e.g. '2026-04').
  TextColumn get startMonth => text().named('start_month')();

  /// Last payroll month this addition applies until in 'yyyy-MM' format (e.g. '2026-10'); null if ongoing.
  TextColumn get endMonth => text().named('end_month').nullable()();

  /// True when this addition has no fixed end date.
  BoolColumn get isOngoing =>
      boolean().named('is_ongoing').withDefault(const Constant(false))();

  /// Status: 'Active', 'Paused', 'Completed'.
  TextColumn get status => text().withDefault(const Constant('Active'))();

  /// The day the item was last paused on — a date-only value whose local
  /// calendar day mirrors the `date` column in Postgres. Stamped the moment
  /// the item transitions to 'Paused'; paused items are auto-deleted 14 days
  /// after this date. Null while the item has never been paused or is
  /// currently not paused.
  DateTimeColumn get pausedDate => dateTime().named('paused_date').nullable()();

  /// Optional remarks or purpose description.
  TextColumn get description => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'emp_payroll_addition';
}

// ─── 49. EmpPayrollDeductions ───────────────────────────────────
class EmpPayrollDeductions extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId =>
      text().named('firm_id').nullable().references(Firms, #id)();
  TextColumn get employeeId =>
      text().named('employee_id').nullable().references(AppUsers, #id)();

  /// Deduction title/name, e.g. 'Salary Advance Recovery'.
  TextColumn get name => text()();

  /// Monthly recurring deduction amount in INR.
  RealColumn get amount => real()();

  /// Category e.g. 'Advance Recovery', 'Asset Recovery', 'Insurance Premium', 'Loan Recovery', 'Penalty', 'Other'.
  TextColumn get category => text().nullable()();

  /// Frequency e.g. 'Monthly'.
  TextColumn get frequency => text().withDefault(const Constant('Monthly'))();

  /// First payroll month this deduction applies from in 'yyyy-MM' format (e.g. '2026-04').
  TextColumn get startMonth => text().named('start_month')();

  /// Last payroll month this deduction applies until in 'yyyy-MM' format (e.g. '2026-10'); null if ongoing.
  TextColumn get endMonth => text().named('end_month').nullable()();

  /// True when this deduction has no fixed end date.
  BoolColumn get isOngoing =>
      boolean().named('is_ongoing').withDefault(const Constant(false))();

  /// Status: 'Active', 'Paused', 'Completed'.
  TextColumn get status => text().withDefault(const Constant('Active'))();

  /// The day the item was last paused on — a date-only value whose local
  /// calendar day mirrors the `date` column in Postgres. Stamped the moment
  /// the item transitions to 'Paused'; paused items are auto-deleted 14 days
  /// after this date. Null while the item has never been paused or is
  /// currently not paused.
  DateTimeColumn get pausedDate => dateTime().named('paused_date').nullable()();

  /// Optional remarks or purpose description.
  TextColumn get description => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'emp_payroll_deduction';
}

// ─── 50. AttendanceOrLeaveDeductionAmounts ───────────────────

/// Monthly salary deduction amounts derived from attendance and leave: one
/// row per (firm, employee, payroll month) holding how much was deducted for
/// absences and for paid leaves in that month.
///
/// [yearMonth] identifies the payroll month (e.g. '2026-09'), mirroring the
/// month-granularity convention of Loans / PayslipLists. Amounts are stored
/// as doubles (double precision on Supabase) to match the
/// Expenses / PerEmpSalary convention.
class AttendanceOrLeaveDeductionAmounts extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  BoolColumn get rowDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get firmId =>
      text().named('firm_id').nullable().references(Firms, #id)();
  TextColumn get employeeId =>
      text().named('employee_id').nullable().references(AppUsers, #id)();

  /// Payroll month this deduction belongs to, e.g. '2026-09'.
  TextColumn get yearMonth => text().named('year_month').nullable()();

  /// Amount deducted for absent days in [yearMonth].
  RealColumn get absentDeductionAmount =>
      real().named('absent_deduction_amount').nullable()();

  /// Amount deducted for paid leaves in [yearMonth].
  RealColumn get paidLeaveDeductionAmount =>
      real().named('paid_leave_deduction_amount').nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'attendance_or_leave_deduction_amount';
}

// ─── 51. SyncCoverages (local only) ──────────────────────────

/// Local bookkeeping for partial sync; never sent to or read from Supabase.
///
/// The large tables are only partly downloaded (see `public.sync_scope_ids`).
/// When a screen needs rows outside that scope - an old month in the
/// calendar, last year's report period, one client's whole ledger - it
/// fetches them once through `SyncOnDemand` and records the [key] here. From
/// then on the rows stay complete without another fetch: nothing is evicted,
/// and every later change, insert or delete is recent, so realtime and the
/// incremental pull deliver it. `clearAllTables` wipes this table together
/// with the data it describes.
class SyncCoverages extends Table {
  TextColumn get key => text()();
  DateTimeColumn get fetchedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {key};

  @override
  String get tableName => 'sync_coverage';
}
