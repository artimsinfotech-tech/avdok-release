import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'db_file_location.dart';
import 'tables.dart';

part 'database.g.dart';

@DriftDatabase(
  tables: [
    Firms,
    Designation,
    AppUsers,
    Districts,
    AppNotifications,
    Cases,
    HearingDates,
    AppTasks,
    AssignedTasks,
    Appointments,
    Profiles,
    LastNotificationUpdatedAts,
    Clients,
    Permissions,
    GlobalApprovals,
    Logs,
    AppointmentAccess,
    Services,
    Invoices,
    InvoiceTemplates,
    InvoiceSettings,
    Expenses,
    RecurringExpenseHeaders,
    ReceiptPayment,
    FileManager,
    Attendance,
    AttendanceConfigurations,
    Leaves,
    LeaveTypes,
    LeavePackages,
    HolidayLists,
    Gst,
    PerEmpSalary,
    EmpBankDetails,
    LoanConfigurations,
    Loans,
    PayrollConfigurations,
    PerEmployeePfConfigs,
    PayslipLists,
    EmpPayrollAdditions,
    EmpPayrollDeductions,
    AttendanceOrLeaveDeductionAmounts,
    SyncCoverages,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase._() : super(_openConnection());

  static final AppDatabase instance = AppDatabase._();

  /// For tests only: the same schema and migrations over any executor.
  @visibleForTesting
  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 145;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    beforeOpen: (details) async {
      // Ensure all tables are created when database is first opened
      if (details.wasCreated) {
        debugPrint(
          'Database created for the first time. All tables will be created automatically.',
        );
      }

      // ── Defensive: ensure recurring_expense_header table exists ──
      // Migrations v43-v46 previously created & renamed this table, but
      // on web (IndexedDB / WASM) they can silently fail, leaving the DB
      // at schema version 46 without the table. Re-check every open.
      try {
        final existingTables = await customSelect(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='recurring_expense_header'",
        ).get();
        if (existingTables.isEmpty) {
          debugPrint(
            'beforeOpen: recurring_expense_header table missing — creating now',
          );
          await customStatement('''
            CREATE TABLE IF NOT EXISTS "recurring_expense_header" (
              "id" TEXT NOT NULL,
              "created_at" INTEGER NOT NULL DEFAULT (strftime('%s','now')),
              "updated_at" INTEGER,
              "row_deleted" INTEGER NOT NULL DEFAULT 0,
              "firm_id" TEXT,
              "recuring_name" TEXT,
              "recuring_expence_renew_day_of_month" INTEGER,
              "recuring_expence_stop_date" INTEGER,
              "recuring_expence_details" TEXT,
              "recuring_amount" REAL,
              "file_upload_url" TEXT,
              "recurring_type" TEXT,
              "recuring_expence_renew_day_of_week" TEXT,
              "transaction_type" TEXT,
              PRIMARY KEY ("id")
            )
          ''');
        }
      } catch (e) {
        debugPrint(
          'beforeOpen: Could not verify/create recurring_expense_header: $e',
        );
      }

      // ── Defensive: ensure expenses has recurring_expense_header_id column ──
      try {
        final expensesCols = await customSelect(
          'PRAGMA table_info(expenses)',
        ).get();
        final hasHeaderId = expensesCols.any(
          (row) => row.data['name'] == 'recurring_expense_header_id',
        );
        if (!hasHeaderId) {
          debugPrint(
            'beforeOpen: expenses missing recurring_expense_header_id — adding now',
          );
          await customStatement(
            'ALTER TABLE expenses ADD COLUMN recurring_expense_header_id TEXT',
          );
        }
      } catch (e) {
        debugPrint(
          'beforeOpen: Could not verify/add recurring_expense_header_id: $e',
        );
      }

      // ── Defensive: ensure expenses has credit_payment_history column ──
      try {
        final expensesCols = await customSelect(
          'PRAGMA table_info(expenses)',
        ).get();
        final hasCreditHistory = expensesCols.any(
          (row) => row.data['name'] == 'credit_payment_history',
        );
        if (!hasCreditHistory) {
          debugPrint(
            'beforeOpen: expenses missing credit_payment_history — adding now',
          );
          await customStatement(
            'ALTER TABLE expenses ADD COLUMN credit_payment_history TEXT',
          );
        }
      } catch (e) {
        debugPrint(
          'beforeOpen: Could not verify/add credit_payment_history: $e',
        );
      }

      // ── Defensive: ensure receipt_payment table exists ──
      try {
        final existingTables = await customSelect(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='receipt_payment'",
        ).get();
        if (existingTables.isEmpty) {
          debugPrint(
            'beforeOpen: receipt_payment table missing — creating now',
          );
          await customStatement('''
            CREATE TABLE IF NOT EXISTS "receipt_payment" (
              "id" TEXT NOT NULL,
              "created_at" INTEGER NOT NULL DEFAULT (strftime('%s','now')),
              "updated_at" INTEGER,
              "row_deleted" INTEGER NOT NULL DEFAULT 0,
              "firm_id" TEXT,
              "payment_date" INTEGER,
              "transaction_type" TEXT,
              "summary" TEXT,
              "payment_amount" REAL,
              "payment_number" TEXT,
              "client_id" TEXT,
              "per_invoice_payment" TEXT,
              PRIMARY KEY ("id")
            )
          ''');
        }
      } catch (e) {
        debugPrint('beforeOpen: Could not verify/create receipt_payment: $e');
      }

      // ── Defensive: ensure receipt_payment has client_id column ──
      try {
        final cols = await customSelect(
          'PRAGMA table_info(receipt_payment)',
        ).get();
        final hasCol = cols.any((row) => row.data['name'] == 'client_id');
        if (!hasCol) {
          debugPrint(
            'beforeOpen: receipt_payment missing client_id — adding now',
          );
          await customStatement(
            'ALTER TABLE receipt_payment ADD COLUMN client_id TEXT REFERENCES clients(id)',
          );
        }
      } catch (e) {
        debugPrint(
          'beforeOpen: Could not verify/add client_id to receipt_payment: $e',
        );
      }

      // ── Defensive: ensure loan has statement column ──
      try {
        final cols = await customSelect("PRAGMA table_info('loan')").get();
        final hasStatement = cols.any((row) => row.data['name'] == 'statement');
        if (!hasStatement) {
          debugPrint('beforeOpen: loan missing statement — adding now');
          await customStatement('ALTER TABLE loan ADD COLUMN statement TEXT');
        }
      } catch (e) {
        debugPrint('beforeOpen: Could not verify/add statement to loan: $e');
      }

      // ── Defensive: ensure receipt_payment has per_invoice_payment column ──
      try {
        final cols = await customSelect(
          'PRAGMA table_info(receipt_payment)',
        ).get();
        final hasCol = cols.any(
          (row) => row.data['name'] == 'per_invoice_payment',
        );
        if (!hasCol) {
          debugPrint(
            'beforeOpen: receipt_payment missing per_invoice_payment — adding now',
          );
          await customStatement(
            'ALTER TABLE receipt_payment ADD COLUMN per_invoice_payment TEXT',
          );
        }
      } catch (e) {
        debugPrint(
          'beforeOpen: Could not verify/add per_invoice_payment to receipt_payment: $e',
        );
      }

      // ── Defensive: ensure receipt_payment has firm_id column ──
      try {
        final cols = await customSelect(
          'PRAGMA table_info(receipt_payment)',
        ).get();
        final hasCol = cols.any((row) => row.data['name'] == 'firm_id');
        if (!hasCol) {
          debugPrint(
            'beforeOpen: receipt_payment missing firm_id — adding now',
          );
          await customStatement(
            'ALTER TABLE receipt_payment ADD COLUMN firm_id TEXT REFERENCES firms(id)',
          );
        }
      } catch (e) {
        debugPrint(
          'beforeOpen: Could not verify/add firm_id to receipt_payment: $e',
        );
      }

      // ── Defensive: ensure file_manager table exists ──
      try {
        final existingTables = await customSelect(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='file_manager'",
        ).get();
        if (existingTables.isEmpty) {
          debugPrint('beforeOpen: file_manager table missing — creating now');
          await customStatement('''
            CREATE TABLE IF NOT EXISTS "file_manager" (
              "id" TEXT NOT NULL,
              "created_at" INTEGER NOT NULL DEFAULT (strftime('%s','now')),
              "updated_at" INTEGER,
              "row_deleted" INTEGER NOT NULL DEFAULT 0,
              "folder_or_file" TEXT,
              "folder_name" TEXT,
              "file_name" TEXT,
              "file_type" TEXT,
              "folder_id" TEXT,
              "file_size" REAL,
              "file_url" TEXT,
              "trash" INTEGER NOT NULL DEFAULT 0,
              "firm_id" TEXT REFERENCES firms(id),
              PRIMARY KEY ("id")
            )
          ''');
        }
      } catch (e) {
        debugPrint('beforeOpen: Could not verify/create file_manager: $e');
      }

      // ── Defensive: ensure file_manager has firm_id column ──
      try {
        final cols = await customSelect(
          'PRAGMA table_info(file_manager)',
        ).get();
        final hasCol = cols.any((row) => row.data['name'] == 'firm_id');
        if (!hasCol) {
          debugPrint('beforeOpen: file_manager missing firm_id — adding now');
          await customStatement(
            'ALTER TABLE file_manager ADD COLUMN firm_id TEXT REFERENCES firms(id)',
          );
        }
      } catch (e) {
        debugPrint(
          'beforeOpen: Could not verify/add firm_id to file_manager: $e',
        );
      }

      // ── Defensive: ensure file_manager has trash column ──
      try {
        final cols = await customSelect(
          'PRAGMA table_info(file_manager)',
        ).get();
        final hasCol = cols.any((row) => row.data['name'] == 'trash');
        if (!hasCol) {
          debugPrint('beforeOpen: file_manager missing trash — adding now');
          await customStatement(
            'ALTER TABLE file_manager ADD COLUMN trash INTEGER NOT NULL DEFAULT 0',
          );
        }
      } catch (e) {
        debugPrint(
          'beforeOpen: Could not verify/add trash to file_manager: $e',
        );
      }

      // ── Defensive: ensure holiday_list table exists ──
      try {
        final existingTables = await customSelect(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='holiday_list'",
        ).get();
        if (existingTables.isEmpty) {
          debugPrint('beforeOpen: holiday_list table missing — creating now');
          await customStatement('''
            CREATE TABLE IF NOT EXISTS "holiday_list" (
              "id" TEXT NOT NULL,
              "created_at" INTEGER NOT NULL DEFAULT (strftime('%s','now')),
              "updated_at" INTEGER,
              "row_deleted" INTEGER NOT NULL DEFAULT 0,
              "firm_id" TEXT REFERENCES firms(id),
              "holiday_date" INTEGER,
              "holiday_details" TEXT,
              PRIMARY KEY ("id")
            )
          ''');
        }
      } catch (e) {
        debugPrint('beforeOpen: Could not verify/create holiday_list: $e');
      }

      // ── Defensive: ensure gst table exists ──
      try {
        final existingTables = await customSelect(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='gst'",
        ).get();
        if (existingTables.isEmpty) {
          debugPrint('beforeOpen: gst table missing — creating now');
          await customStatement('''
            CREATE TABLE IF NOT EXISTS "gst" (
              "id" TEXT NOT NULL,
              "created_at" INTEGER NOT NULL DEFAULT (strftime('%s','now')),
              "updated_at" INTEGER,
              "row_deleted" INTEGER NOT NULL DEFAULT 0,
              "firm_id" TEXT REFERENCES firms(id),
              "apply_to_all" INTEGER,
              "gst_percentage" INTEGER,
              "hsn_code" TEXT,
              PRIMARY KEY ("id")
            )
          ''');
        }
      } catch (e) {
        debugPrint('beforeOpen: Could not verify/create gst: $e');
      }

      // ── Defensive: ensure file_manager has permission column ──
      try {
        final cols = await customSelect(
          'PRAGMA table_info(file_manager)',
        ).get();
        final hasCol = cols.any((row) => row.data['name'] == 'permission');
        if (!hasCol) {
          debugPrint(
            'beforeOpen: file_manager missing permission — adding now',
          );
          await customStatement(
            'ALTER TABLE file_manager ADD COLUMN permission TEXT',
          );
        }
      } catch (e) {
        debugPrint(
          'beforeOpen: Could not verify/add permission to file_manager: $e',
        );
      }

      // ── Defensive: ensure per_emp_salary table exists ──
      try {
        final existingTables = await customSelect(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='per_emp_salary'",
        ).get();
        if (existingTables.isEmpty) {
          debugPrint('beforeOpen: per_emp_salary table missing — creating now');
          await customStatement('''
            CREATE TABLE IF NOT EXISTS "per_emp_salary" (
              "id" TEXT NOT NULL,
              "created_at" INTEGER NOT NULL DEFAULT (strftime('%s','now')),
              "updated_at" INTEGER,
              "row_deleted" INTEGER NOT NULL DEFAULT 0,
              "firm_id" TEXT REFERENCES firms(id),
              "employee_id" TEXT REFERENCES users(id),
              "active_salary_breakup" TEXT,
              "total_salary" REAL,
              "payout_type" TEXT,
              "salary_breakup_history" TEXT,
              PRIMARY KEY ("id")
            )
          ''');
        } else {
          final columns = await customSelect(
            "PRAGMA table_info('per_emp_salary')",
          ).get();
          final colNames = columns.map((r) => r.read<String>('name')).toSet();
          if (colNames.contains('salary_breakup') &&
              !colNames.contains('active_salary_breakup')) {
            await customStatement(
              'ALTER TABLE "per_emp_salary" RENAME COLUMN "salary_breakup" TO "active_salary_breakup"',
            );
          }
          if (!colNames.contains('salary_breakup_history')) {
            await customStatement(
              'ALTER TABLE "per_emp_salary" ADD COLUMN "salary_breakup_history" TEXT',
            );
          }
        }
      } catch (e) {
        debugPrint('beforeOpen: Could not verify/create per_emp_salary: $e');
      }

      // ── Defensive: ensure emp_bank_details table exists ──
      try {
        final existingTables = await customSelect(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='emp_bank_details'",
        ).get();
        if (existingTables.isEmpty) {
          debugPrint(
            'beforeOpen: emp_bank_details table missing — creating now',
          );
          await customStatement('''
            CREATE TABLE IF NOT EXISTS "emp_bank_details" (
              "id" TEXT NOT NULL,
              "created_at" INTEGER NOT NULL DEFAULT (strftime('%s','now')),
              "updated_at" INTEGER,
              "row_deleted" INTEGER NOT NULL DEFAULT 0,
              "firm_id" TEXT REFERENCES firms(id),
              "employee_id" TEXT REFERENCES users(id),
              "bank_name" TEXT,
              "ifsc_code" TEXT,
              "account_number" TEXT,
              PRIMARY KEY ("id")
            )
          ''');
        }
      } catch (e) {
        debugPrint('beforeOpen: Could not verify/create emp_bank_details: $e');
      }

      // ── Defensive: drop removed salary_breakup_heads table if present ──
      try {
        await customStatement('DROP TABLE IF EXISTS "salary_breakup_heads"');
      } catch (e) {
        debugPrint('beforeOpen: Could not drop salary_breakup_heads: $e');
      }

      // ── Defensive: ensure paused_date exists on both recurring payroll
      // tables ──
      // Migration v119 adds paused_date to emp_payroll_addition and
      // emp_payroll_deduction, but each add is wrapped in its own try/catch
      // so a partial failure is swallowed. A database that received the
      // column on only one table still reports schema version 119, so the
      // block never runs again — and every write to the other table then
      // fails with "table ... has no column named paused_date", which the
      // sync retry loop spins on. Re-check both tables on every open.
      for (final table in const [
        'emp_payroll_addition',
        'emp_payroll_deduction',
      ]) {
        try {
          final cols = await customSelect('PRAGMA table_info($table)').get();
          final hasPausedDate = cols.any(
            (row) => row.data['name'] == 'paused_date',
          );
          if (!hasPausedDate) {
            debugPrint('beforeOpen: $table missing paused_date — adding now');
            await customStatement(
              'ALTER TABLE $table ADD COLUMN paused_date INTEGER',
            );
          }
        } catch (e) {
          debugPrint(
            'beforeOpen: Could not verify/add paused_date to $table: $e',
          );
        }
      }
    },
    onUpgrade: (migrator, from, to) => _guardedUpgrade(migrator, from, to, () async {
      if (from < 2) {
        await customStatement(
          'ALTER TABLE users ADD COLUMN emargency_relation TEXT',
        );
      }
      if (from < 3) {
        await customStatement('ALTER TABLE users ADD COLUMN gender TEXT');
      }
      if (from < 4) {
        await migrator.addColumn(appUsers, appUsers.emailVerifiedForEmp);
      }
      if (from < 5) {
        // Permissions schema redesign: drop and recreate the table.
        // The data will be re-synced from Supabase on next syncAll.
        await customStatement('DROP TABLE IF EXISTS permissions');
        await migrator.createTable(permissions);
      }
      if (from < 6) {
        await migrator.createTable(globalApprovals);
      }
      if (from < 7) {
        // Add update_or_delete_row_id to global_approval (safe: ignore if already exists)
        final tableInfo = await customSelect(
          'PRAGMA table_info(global_approval)',
        ).get();
        final hasColumn = tableInfo.any(
          (row) => row.data['name'] == 'update_or_delete_row_id',
        );
        if (!hasColumn) {
          await migrator.addColumn(
            globalApprovals,
            globalApprovals.updateOrDeleteRowId,
          );
        }
        // Drop case_approval table locally
        await customStatement('DROP TABLE IF EXISTS case_approval');
      }
      if (from < 8) {
        await migrator.createTable(logs);
      }
      if (from < 9) {
        // Dropping columns via ALTER TABLE DROP COLUMN (requires SQLite 3.35.0+)
        // If it fails, we handle it gracefully by letting the column stay as a zombie.
        try {
          await customStatement(
            'ALTER TABLE notifications DROP COLUMN updated_at',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not drop updated_at from notifications: $e',
          );
        }
        try {
          await customStatement('ALTER TABLE profiles DROP COLUMN updated_at');
        } catch (e) {
          debugPrint('Migration: Could not drop updated_at from profiles: $e');
        }
        try {
          await customStatement(
            'ALTER TABLE last_notification_updated_at DROP COLUMN updated_at',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not drop updated_at from last_notification_updated_at: $e',
          );
        }
      }
      if (from < 10) {
        await migrator.addColumn(globalApprovals, globalApprovals.deniedReason);
      }
      if (from < 11) {
        await migrator.renameColumn(
          globalApprovals,
          'data',
          globalApprovals.newData,
        );
        await migrator.addColumn(globalApprovals, globalApprovals.oldData);
      }
      if (from < 12) {
        await migrator.createTable(clients);
      }
      if (from < 13) {
        // Rename columns to match Supabase schema
        await migrator.renameColumn(
          clients,
          'contact_number1',
          clients.contactNumber1,
        );
        await migrator.renameColumn(
          clients,
          'contact_number2',
          clients.contactNumber2,
        );
      }
      if (from < 14) {
        // Drop organization, org_details, and org_contact_person tables
        await customStatement('DROP TABLE IF EXISTS organization');
        await customStatement('DROP TABLE IF EXISTS org_details');
        await customStatement('DROP TABLE IF EXISTS org_contact_person');
      }
      if (from < 15) {
        // Remove columns from cases table that were removed from Supabase
        try {
          await customStatement('ALTER TABLE cases DROP COLUMN entry_by');
        } catch (e) {
          debugPrint('Migration: Could not drop entry_by from cases: $e');
        }
        try {
          await customStatement('ALTER TABLE cases DROP COLUMN custom_case_id');
        } catch (e) {
          debugPrint('Migration: Could not drop custom_case_id from cases: $e');
        }
        try {
          await customStatement(
            'ALTER TABLE cases DROP COLUMN respondent_org_id',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not drop respondent_org_id from cases: $e',
          );
        }
        try {
          await customStatement('ALTER TABLE cases DROP COLUMN active_to_show');
        } catch (e) {
          debugPrint('Migration: Could not drop active_to_show from cases: $e');
        }
        try {
          await customStatement(
            'ALTER TABLE cases DROP COLUMN case_status_sent_for_approval',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not drop case_status_sent_for_approval from cases: $e',
          );
        }
        try {
          await customStatement(
            'ALTER TABLE cases DROP COLUMN applicant_org_details_id',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not drop applicant_org_details_id from cases: $e',
          );
        }
        try {
          await customStatement(
            'ALTER TABLE cases DROP COLUMN respondent_org_details_id',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not drop respondent_org_details_id from cases: $e',
          );
        }
      }
      if (from < 16) {
        // Add new fields to cases table for applicant and respondent details
        try {
          await customStatement(
            'ALTER TABLE cases ADD COLUMN applicant_name TEXT',
          );
        } catch (e) {
          debugPrint('Migration: Could not add applicant_name to cases: $e');
        }
        try {
          await customStatement(
            'ALTER TABLE cases ADD COLUMN respondent_name TEXT',
          );
        } catch (e) {
          debugPrint('Migration: Could not add respondent_name to cases: $e');
        }
        try {
          await customStatement(
            'ALTER TABLE cases ADD COLUMN applicant_address TEXT',
          );
        } catch (e) {
          debugPrint('Migration: Could not add applicant_address to cases: $e');
        }
        try {
          await customStatement(
            'ALTER TABLE cases ADD COLUMN respondent_address TEXT',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not add respondent_address to cases: $e',
          );
        }
        try {
          await customStatement(
            'ALTER TABLE cases ADD COLUMN applicant_contact_number TEXT',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not add applicant_contact_number to cases: $e',
          );
        }
        try {
          await customStatement(
            'ALTER TABLE cases ADD COLUMN respondent_contact_number TEXT',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not add respondent_contact_number to cases: $e',
          );
        }
      }
      if (from < 17) {
        // Add client ID fields to cases table
        try {
          await customStatement(
            'ALTER TABLE cases ADD COLUMN applicant_client_id TEXT',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not add applicant_client_id to cases: $e',
          );
        }
        try {
          await customStatement(
            'ALTER TABLE cases ADD COLUMN respondent_client_id TEXT',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not add respondent_client_id to cases: $e',
          );
        }
      }
      if (from < 18) {
        await migrator.addColumn(permissions, permissions.canViewAll);
      }
      if (from < 19) {
        // Redesign appointments table: remove old columns, add new ones
        // Drop removed columns
        try {
          await customStatement(
            'ALTER TABLE appointments DROP COLUMN created_by_admin',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not drop created_by_admin from appointments: $e',
          );
        }
        try {
          await customStatement(
            'ALTER TABLE appointments DROP COLUMN time_slot_text',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not drop time_slot_text from appointments: $e',
          );
        }
        try {
          await customStatement(
            'ALTER TABLE appointments DROP COLUMN starts_at',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not drop starts_at from appointments: $e',
          );
        }
        try {
          await customStatement('ALTER TABLE appointments DROP COLUMN ends_at');
        } catch (e) {
          debugPrint('Migration: Could not drop ends_at from appointments: $e');
        }

        // Rename appointment_date_time to appointment_date
        try {
          await customStatement(
            'ALTER TABLE appointments RENAME COLUMN appointment_date_time TO appointment_date',
          );
        } catch (e) {
          debugPrint('Migration: Could not rename appointment_date_time: $e');
          // If rename fails, try to add the column directly
          try {
            await customStatement(
              'ALTER TABLE appointments ADD COLUMN appointment_date TIMESTAMPTZ',
            );
          } catch (e2) {
            debugPrint('Migration: Could not add appointment_date column: $e2');
          }
        }

        // Add new columns
        try {
          await customStatement(
            'ALTER TABLE appointments ADD COLUMN client_id TEXT',
          );
        } catch (e) {
          debugPrint('Migration: Could not add client_id to appointments: $e');
        }
        try {
          await customStatement(
            'ALTER TABLE appointments ADD COLUMN from_time TIMESTAMPTZ',
          );
        } catch (e) {
          debugPrint('Migration: Could not add from_time to appointments: $e');
        }
        try {
          await customStatement(
            'ALTER TABLE appointments ADD COLUMN to_time TIMESTAMPTZ',
          );
        } catch (e) {
          debugPrint('Migration: Could not add to_time to appointments: $e');
        }

        // Drop old columns
        try {
          await customStatement(
            'ALTER TABLE appointments DROP COLUMN duration',
          );
        } catch (e) {
          debugPrint(
            'Migration: Could not drop duration from appointments: $e',
          );
        }
        try {
          await customStatement('ALTER TABLE appointments DROP COLUMN case_id');
        } catch (e) {
          debugPrint('Migration: Could not drop case_id from appointments: $e');
        }

        // Drop time_slot table
        await customStatement('DROP TABLE IF EXISTS time_slot');
      }
      if (from < 21) {
        // Ensure all appointment columns exist (fallback for failed migration v19)
        final tableInfo = await customSelect(
          'PRAGMA table_info(appointments)',
        ).get();

        final columnNames = tableInfo
            .map((row) => row.data['name'] as String)
            .toList();

        // Check and add appointment_date
        if (!columnNames.contains('appointment_date')) {
          try {
            await customStatement(
              'ALTER TABLE appointments ADD COLUMN appointment_date TIMESTAMPTZ',
            );
            debugPrint('Migration v21: Added appointment_date column');
          } catch (e) {
            debugPrint('Migration v21: Could not add appointment_date: $e');
          }
        }

        // Check and add from_time
        if (!columnNames.contains('from_time')) {
          try {
            await customStatement(
              'ALTER TABLE appointments ADD COLUMN from_time TIMESTAMPTZ',
            );
            debugPrint('Migration v21: Added from_time column');
          } catch (e) {
            debugPrint('Migration v21: Could not add from_time: $e');
          }
        }

        // Check and add to_time
        if (!columnNames.contains('to_time')) {
          try {
            await customStatement(
              'ALTER TABLE appointments ADD COLUMN to_time TIMESTAMPTZ',
            );
            debugPrint('Migration v21: Added to_time column');
          } catch (e) {
            debugPrint('Migration v21: Could not add to_time: $e');
          }
        }

        // Check and add client_id
        if (!columnNames.contains('client_id')) {
          try {
            await customStatement(
              'ALTER TABLE appointments ADD COLUMN client_id TEXT',
            );
            debugPrint('Migration v21: Added client_id column');
          } catch (e) {
            debugPrint('Migration v21: Could not add client_id: $e');
          }
        }

        // Check and add customer_name
        if (!columnNames.contains('customer_name')) {
          try {
            await customStatement(
              'ALTER TABLE appointments ADD COLUMN customer_name TEXT',
            );
            debugPrint('Migration v21: Added customer_name column');
          } catch (e) {
            debugPrint('Migration v21: Could not add customer_name: $e');
          }
        }

        // Check and add customer_email
        if (!columnNames.contains('customer_email')) {
          try {
            await customStatement(
              'ALTER TABLE appointments ADD COLUMN customer_email TEXT',
            );
            debugPrint('Migration v21: Added customer_email column');
          } catch (e) {
            debugPrint('Migration v21: Could not add customer_email: $e');
          }
        }

        // Check and add created_by
        if (!columnNames.contains('created_by')) {
          try {
            await customStatement(
              'ALTER TABLE appointments ADD COLUMN created_by TEXT',
            );
            debugPrint('Migration v21: Added created_by column');
          } catch (e) {
            debugPrint('Migration v21: Could not add created_by: $e');
          }
        }

        // Check and add appointment_for
        if (!columnNames.contains('appointment_for')) {
          try {
            await customStatement(
              'ALTER TABLE appointments ADD COLUMN appointment_for TEXT',
            );
            debugPrint('Migration v21: Added appointment_for column');
          } catch (e) {
            debugPrint('Migration v21: Could not add appointment_for: $e');
          }
        }

        // Check and add resheduled
        if (!columnNames.contains('resheduled')) {
          try {
            await customStatement(
              'ALTER TABLE appointments ADD COLUMN resheduled BOOLEAN DEFAULT FALSE',
            );
            debugPrint('Migration v21: Added resheduled column');
          } catch (e) {
            debugPrint('Migration v21: Could not add resheduled: $e');
          }
        }

        // Check and add row_deleted
        if (!columnNames.contains('row_deleted')) {
          try {
            await customStatement(
              'ALTER TABLE appointments ADD COLUMN row_deleted BOOLEAN DEFAULT FALSE',
            );
            debugPrint('Migration v21: Added row_deleted column');
          } catch (e) {
            debugPrint('Migration v21: Could not add row_deleted: $e');
          }
        }
      }
      if (from < 22) {
        // Re-run v21 migration to ensure all columns exist
        final tableInfo = await customSelect(
          'PRAGMA table_info(appointments)',
        ).get();

        final columnNames = tableInfo
            .map((row) => row.data['name'] as String)
            .toList();

        final columnsToAdd = [
          ('appointment_date', 'TIMESTAMPTZ'),
          ('from_time', 'TIMESTAMPTZ'),
          ('to_time', 'TIMESTAMPTZ'),
          ('client_id', 'TEXT'),
          ('customer_name', 'TEXT'),
          ('customer_email', 'TEXT'),
          ('created_by', 'TEXT'),
          ('appointment_for', 'TEXT'),
          ('resheduled', 'BOOLEAN DEFAULT FALSE'),
          ('row_deleted', 'BOOLEAN DEFAULT FALSE'),
        ];

        for (final (colName, colType) in columnsToAdd) {
          if (!columnNames.contains(colName)) {
            try {
              await customStatement(
                'ALTER TABLE appointments ADD COLUMN $colName $colType',
              );
              debugPrint('Migration v22: Added $colName column');
            } catch (e) {
              debugPrint('Migration v22: Could not add $colName: $e');
            }
          }
        }
      }
      if (from < 23) {
        await migrator.createTable(appointmentAccess);
      }
      if (from < 24) {
        // Remove view column from appointment_access table
        try {
          await customStatement(
            'ALTER TABLE appointment_access DROP COLUMN view',
          );
          debugPrint(
            'Migration v24: Dropped view column from appointment_access',
          );
        } catch (e) {
          debugPrint('Migration v24: Could not drop view column: $e');
        }
      }
      if (from < 25) {
        // Tasks schema redesign
        try {
          await customStatement(
            'ALTER TABLE tasks RENAME COLUMN task_catagory TO task_priority',
          );
        } catch (e) {
          debugPrint('Migration v25: Could not rename task_catagory: $e');
        }
        try {
          await customStatement(
            'ALTER TABLE tasks RENAME COLUMN task_message TO task_details',
          );
        } catch (e) {
          debugPrint('Migration v25: Could not rename task_message: $e');
        }

        const columnsToDrop = [
          'custom_task_id',
          'total_assigned_user',
          'total_submitted_user',
          'urgent',
        ];
        for (final column in columnsToDrop) {
          try {
            await customStatement('ALTER TABLE tasks DROP COLUMN $column');
          } catch (e) {
            debugPrint('Migration v25: Could not drop $column from tasks: $e');
          }
        }
      }
      if (from < 26) {
        const columnsToDrop = [
          'task_instructions',
          'urgent',
          'task_created_by',
        ];
        for (final column in columnsToDrop) {
          try {
            await customStatement(
              'ALTER TABLE assigned_task DROP COLUMN $column',
            );
          } catch (e) {
            debugPrint(
              'Migration v26: Could not drop $column from assigned_task: $e',
            );
          }
        }
      }
      if (from < 27) {
        await migrator.addColumn(appTasks, appTasks.dueDate);
      }
      if (from < 28) {
        // Add logs JSON column to assigned_task table
        try {
          await customStatement(
            'ALTER TABLE assigned_task ADD COLUMN logs TEXT',
          );
          debugPrint('Migration v28: Added logs column to assigned_task');
        } catch (e) {
          debugPrint('Migration v28: Could not add logs to assigned_task: $e');
        }
      }
      if (from < 29) {
        // Add advocate logs columns to cases table
        try {
          await migrator.addColumn(cases, cases.applicantAdvocateLogs);
          debugPrint(
            'Migration v29: Added applicant_advocate_logs column to cases',
          );
        } catch (e) {
          debugPrint(
            'Migration v29: Could not add applicant_advocate_logs to cases: $e',
          );
        }
        try {
          await migrator.addColumn(cases, cases.respondentAdvocateLogs);
          debugPrint(
            'Migration v29: Added respondent_advocate_logs column to cases',
          );
        } catch (e) {
          debugPrint(
            'Migration v29: Could not add respondent_advocate_logs to cases: $e',
          );
        }
      }
      if (from < 31) {
        // Add investigation-related fields to cases table
        final caseColumns = [
          (cases.policeStation, 'police_station'),
          (cases.investigationOfficer, 'investigation_officer'),
          (cases.underSection, 'under_section'),
          (cases.firNumber, 'fir_number'),
          (
            cases.investigationOfficerContactNumber,
            'investigation_officer_contact_number',
          ),
        ];
        for (final (col, colName) in caseColumns) {
          try {
            await migrator.addColumn(cases, col);
            debugPrint('Migration v31: Added $colName to cases');
          } catch (e) {
            debugPrint('Migration v31: Could not add $colName to cases: $e');
          }
        }
      }
      if (from < 32) {
        // Add new referral-related fields to clients table
        final clientColumns = [
          (clients.clientSource, 'client_source'),
          (clients.refFirmName, 'ref_firm_name'),
          (clients.firmContactNumber, 'firm_contact_number'),
          (clients.refFirmContactPersonName, 'ref_firm_contact_person_name'),
          (clients.refFirmAddress, 'ref_firm_address'),
        ];
        for (final (col, colName) in clientColumns) {
          try {
            await migrator.addColumn(clients, col);
            debugPrint('Migration v32: Added $colName to clients');
          } catch (e) {
            debugPrint('Migration v32: Could not add $colName to clients: $e');
          }
        }
      }
      if (from < 33) {
        try {
          await migrator.createTable(services);
          debugPrint('Migration v33: Created services table');
        } catch (e) {
          debugPrint('Migration v33: Could not create services table: $e');
        }
      }
      if (from < 34) {
        try {
          await migrator.createTable(invoices);
          debugPrint('Migration v34: Created invoice table');
        } catch (e) {
          debugPrint('Migration v34: Could not create invoice table: $e');
        }
      }
      if (from < 35) {
        try {
          await migrator.addColumn(clients, clients.balance);
          debugPrint('Migration v35: Added balance to clients');
        } catch (e) {
          debugPrint('Migration v35: Could not add balance to clients: $e');
        }
        try {
          await migrator.addColumn(clients, clients.refFirmEmail);
          debugPrint('Migration v35: Added ref_firm_email to clients');
        } catch (e) {
          debugPrint(
            'Migration v35: Could not add ref_firm_email to clients: $e',
          );
        }
      }
      if (from < 36) {
        try {
          await migrator.addColumn(invoices, invoices.saleType);
          debugPrint('Migration v36: Added saleType to invoices');
        } catch (e) {
          debugPrint('Migration v36: Could not add saleType to invoices: $e');
        }
      }
      if (from < 37) {
        try {
          await migrator.createTable(invoiceTemplates);
          debugPrint('Migration v37: Created invoice_templates table');
        } catch (e) {
          debugPrint(
            'Migration v37: Could not create invoice_templates table: $e',
          );
        }
      }
      if (from < 38) {
        try {
          await migrator.createTable(invoiceSettings);
          debugPrint('Migration v38: Created invoice_settings table');
        } catch (e) {
          debugPrint(
            'Migration v38: Could not create invoice_settings table: $e',
          );
        }
      }
      if (from < 39) {
        try {
          await migrator.addColumn(
            invoiceSettings,
            invoiceSettings.showAdvokAdd,
          );
          debugPrint('Migration v39: Added show_advok_add to invoice_settings');
        } catch (e) {
          debugPrint(
            'Migration v39: Could not add show_advok_add to invoice_settings: $e',
          );
        }
      }
      if (from < 40) {
        try {
          await migrator.createTable(expenses);
          debugPrint('Migration v40: Created expenses table');
        } catch (e) {
          debugPrint('Migration v40: Could not create expenses table: $e');
        }
      }
      if (from < 41) {
        try {
          await customStatement(
            'ALTER TABLE expenses ADD COLUMN recuring_expence_stop_date TEXT;',
          );
          debugPrint(
            'Migration v41: Added recuring_expence_stop_date to expenses',
          );
        } catch (e) {
          debugPrint(
            'Migration v41: Could not add recuring_expence_stop_date to expenses: $e',
          );
        }
      }
      if (from < 42) {
        try {
          await migrator.addColumn(expenses, expenses.transactionType);
          debugPrint('Migration v42: Added transaction_type to expenses');
        } catch (e) {
          debugPrint(
            'Migration v42: Could not add transaction_type to expenses: $e',
          );
        }
        try {
          await migrator.addColumn(expenses, expenses.expenceFileUrl);
          debugPrint('Migration v42: Added expence_file_url to expenses');
        } catch (e) {
          debugPrint(
            'Migration v42: Could not add expence_file_url to expenses: $e',
          );
        }
      }
      if (from < 43) {
        try {
          await migrator.createTable(recurringExpenseHeaders);
          debugPrint('Migration v43: Created recurring_expense_header table');
        } catch (e) {
          debugPrint(
            'Migration v43: Could not create recurring_expense_header table: $e',
          );
        }
        try {
          await migrator.addColumn(expenses, expenses.recurringExpenseHeaderId);
          debugPrint(
            'Migration v43: Added recurring_expense_header_id to expenses',
          );
        } catch (e) {
          debugPrint(
            'Migration v43: Could not add recurring_expense_header_id: $e',
          );
        }
        try {
          await customStatement(
            'ALTER TABLE expenses DROP COLUMN recuring_expence_renew_date;',
          );
        } catch (_) {}
        try {
          await customStatement(
            'ALTER TABLE expenses DROP COLUMN recuring_expence_stop_date;',
          );
        } catch (_) {}
      }
      if (from < 44) {
        try {
          await customStatement(
            'ALTER TABLE expenses DROP COLUMN expence_type;',
          );
          debugPrint(
            'Migration v44: Dropped expence_type column from expenses',
          );
        } catch (_) {}
        try {
          await customStatement(
            'ALTER TABLE expenses DROP COLUMN recuring_expence;',
          );
          debugPrint(
            'Migration v44: Dropped recuring_expence column from expenses',
          );
        } catch (_) {}
      }
      if (from < 45) {
        try {
          await customStatement(
            'ALTER TABLE recuring_expence_header DROP COLUMN recuring_expence_renew_date;',
          );
          debugPrint(
            'Migration v45: Dropped recuring_expence_renew_date column from recuring_expence_header',
          );
        } catch (_) {}
        try {
          await customStatement(
            'ALTER TABLE recuring_expence_header ADD COLUMN recuring_expence_renew_day_of_month INTEGER;',
          );
          debugPrint(
            'Migration v45: Added recuring_expence_renew_day_of_month column to recuring_expence_header',
          );
        } catch (_) {}
      }
      if (from < 46) {
        try {
          await customStatement(
            'ALTER TABLE recuring_expence_header RENAME TO recurring_expense_header;',
          );
          await customStatement(
            'ALTER TABLE expenses RENAME COLUMN recuring_expence_header_id TO recurring_expense_header_id;',
          );
          debugPrint(
            'Migration v46: Renamed recuring_expence_header table to recurring_expense_header in SQLite',
          );
        } catch (e) {
          debugPrint('Migration v46 SQLite Rename Error: $e');
        }
        // Safety net: if the rename target doesn't exist for any reason
        // (e.g. previous typo'd table was never created, or rename silently
        // failed on a web worker that lost state), ensure the table drift
        // expects is present. createTable is a no-op if the table exists.
        try {
          await migrator.createTable(recurringExpenseHeaders);
          debugPrint(
            'Migration v46: Ensured recurring_expense_header table exists',
          );
        } catch (e) {
          debugPrint(
            'Migration v46: createTable fallback failed (likely already exists): $e',
          );
        }
      }
      if (from < 47) {
        // Add credit_payment_history JSON column to expenses table.
        // Drift's TextColumn maps to TEXT in SQLite; on Supabase it lives
        // as jsonb. We store the JSON-encoded list of credit payment entries.
        try {
          await customStatement(
            'ALTER TABLE expenses ADD COLUMN credit_payment_history TEXT',
          );
          debugPrint(
            'Migration v47: Added credit_payment_history column to expenses',
          );
        } catch (e) {
          debugPrint('Migration v47: Could not add credit_payment_history: $e');
        }
      }
      if (from < 48) {
        // Create receipt_payment table
        try {
          await migrator.createTable(receiptPayment);
          debugPrint('Migration v48: Created receipt_payment table');
        } catch (e) {
          debugPrint('Migration v48: Could not create receipt_payment: $e');
        }
      }
      if (from < 49) {
        // Add client_id column to receipt_payment
        try {
          await customStatement(
            'ALTER TABLE receipt_payment ADD COLUMN client_id TEXT REFERENCES clients(id)',
          );
          debugPrint(
            'Migration v49: Added client_id column to receipt_payment',
          );
        } catch (e) {
          debugPrint('Migration v49: Could not add client_id: $e');
        }
      }
      if (from < 50) {
        // Add per_invoice_payment column to receipt_payment
        try {
          await customStatement(
            'ALTER TABLE receipt_payment ADD COLUMN per_invoice_payment TEXT',
          );
          debugPrint(
            'Migration v50: Added per_invoice_payment column to receipt_payment',
          );
        } catch (e) {
          debugPrint('Migration v50: Could not add per_invoice_payment: $e');
        }
      }
      if (from < 51) {
        // Add firm_id column to receipt_payment if missing
        try {
          await customStatement(
            'ALTER TABLE receipt_payment ADD COLUMN firm_id TEXT REFERENCES firms(id)',
          );
          debugPrint('Migration v51: Added firm_id column to receipt_payment');
        } catch (e) {
          debugPrint('Migration v51: Could not add firm_id: $e');
        }
      }
      if (from < 52) {
        // Add firm_id column to receipt_payment if missing (defensive fallback)
        try {
          await customStatement(
            'ALTER TABLE receipt_payment ADD COLUMN firm_id TEXT REFERENCES firms(id)',
          );
          debugPrint('Migration v52: Added firm_id column to receipt_payment');
        } catch (e) {
          debugPrint('Migration v52: Could not add firm_id: $e');
        }
      }
      if (from < 54) {
        // Create file_manager table
        try {
          await customStatement('''
            CREATE TABLE IF NOT EXISTS "file_manager" (
              "id" TEXT NOT NULL,
              "created_at" INTEGER NOT NULL DEFAULT (strftime('%s','now')),
              "updated_at" INTEGER,
              "row_deleted" INTEGER NOT NULL DEFAULT 0,
              "folder_or_file" TEXT,
              "folder_name" TEXT,
              "file_name" TEXT,
              "file_type" TEXT,
              "case_id" TEXT,
              "user_id" TEXT,
              "folder_id" TEXT,
              "client_id" TEXT,
              "file_size" REAL,
              "file_url" TEXT,
              "trash" INTEGER NOT NULL DEFAULT 0,
              "firm_id" TEXT REFERENCES firms(id),
              PRIMARY KEY ("id")
            )
          ''');
          debugPrint('Migration v54: Created file_manager table');
        } catch (e) {
          debugPrint('Migration v54: Could not create file_manager: $e');
        }
      }
      if (from < 53) {
        // Add file/storage size columns to multiple tables
        final sizeColumns = [
          ('firms', 'used_storage', 'REAL DEFAULT 0'),
          ('firms', 'allocated_storage', 'REAL DEFAULT 0'),
          ('firms', 'firm_logo_size', 'REAL DEFAULT 0'),
          ('cases', 'final_order_judgement_file_size', 'REAL DEFAULT 0'),
          (
            'recurring_expense_header',
            'file_upload_url_size',
            'REAL DEFAULT 0',
          ),
          ('expenses', 'expence_file_url_size', 'REAL DEFAULT 0'),
          ('users', 'enrolement_file_path_size', 'REAL DEFAULT 0'),
          ('users', 'adhar_file_path_size', 'REAL DEFAULT 0'),
          ('users', 'user_image_size', 'REAL DEFAULT 0'),
          ('global_approval', 'total_file_uploaded_size', 'REAL DEFAULT 0'),
        ];
        for (final (table, column, type) in sizeColumns) {
          try {
            await customStatement(
              'ALTER TABLE $table ADD COLUMN $column $type',
            );
            debugPrint('Migration v53: Added $column to $table');
          } catch (e) {
            debugPrint('Migration v53: Could not add $column to $table: $e');
          }
        }
      }
      if (from < 55) {
        // Add client_id column to file_manager
        try {
          await customStatement(
            'ALTER TABLE file_manager ADD COLUMN client_id TEXT',
          );
          debugPrint('Migration v55: Added client_id to file_manager');
        } catch (e) {
          debugPrint(
            'Migration v55: Could not add client_id to file_manager: $e',
          );
        }
      }
      if (from < 56) {
        // Add firm_id column to file_manager
        try {
          await customStatement(
            'ALTER TABLE file_manager ADD COLUMN firm_id TEXT REFERENCES firms(id)',
          );
          debugPrint('Migration v56: Added firm_id to file_manager');
        } catch (e) {
          debugPrint(
            'Migration v56: Could not add firm_id to file_manager: $e',
          );
        }
      }
      if (from < 57) {
        // Remove case_id, user_id, client_id from file_manager by recreating the table
        try {
          await customStatement('''
            CREATE TABLE IF NOT EXISTS "file_manager_new" (
              "id" TEXT NOT NULL,
              "created_at" INTEGER NOT NULL DEFAULT (strftime('%s','now')),
              "updated_at" INTEGER,
              "row_deleted" INTEGER NOT NULL DEFAULT 0,
              "folder_or_file" TEXT,
              "folder_name" TEXT,
              "file_name" TEXT,
              "file_type" TEXT,
              "folder_id" TEXT,
              "file_size" REAL,
              "file_url" TEXT,
              "trash" INTEGER NOT NULL DEFAULT 0,
              "firm_id" TEXT REFERENCES firms(id),
              PRIMARY KEY ("id")
            )
          ''');
          await customStatement('''
            INSERT INTO file_manager_new (id, created_at, updated_at, row_deleted, folder_or_file, folder_name, file_name, file_type, folder_id, file_size, file_url, trash, firm_id)
            SELECT id, created_at, updated_at, row_deleted, folder_or_file, folder_name, file_name, file_type, folder_id, file_size, file_url, trash, firm_id
            FROM file_manager
          ''');
          await customStatement('DROP TABLE file_manager');
          await customStatement(
            'ALTER TABLE file_manager_new RENAME TO file_manager',
          );
          debugPrint(
            'Migration v57: Recreated file_manager without case_id, user_id, client_id',
          );
        } catch (e) {
          debugPrint('Migration v57: Could not recreate file_manager: $e');
        }
      }
      if (from < 58) {
        // Add permission JSONB column to file_manager
        try {
          await customStatement(
            'ALTER TABLE file_manager ADD COLUMN permission TEXT',
          );
          debugPrint('Migration v58: Added permission to file_manager');
        } catch (e) {
          debugPrint(
            'Migration v58: Could not add permission to file_manager: $e',
          );
        }
      }
      if (from < 59) {
        try {
          await customStatement(
            'ALTER TABLE firms ADD COLUMN subscription_id TEXT',
          );
          debugPrint('Migration v59: Added subscription_id to firms');
        } catch (e) {
          debugPrint(
            'Migration v59: Could not add subscription_id to firms: $e',
          );
        }
      }
      if (from < 60) {
        try {
          await customStatement(
            "ALTER TABLE firms ADD COLUMN sub_monthly_or_yearly TEXT NOT NULL DEFAULT 'monthly'",
          );
          await customStatement(
            'ALTER TABLE firms ADD COLUMN razorpay_subscription_id TEXT',
          );
          await customStatement('ALTER TABLE firms ADD COLUMN status TEXT');
          await customStatement(
            "ALTER TABLE firms ADD COLUMN auto_pay_enabled INTEGER NOT NULL DEFAULT 0",
          );
          await customStatement(
            "ALTER TABLE firms ADD COLUMN cancel_at_period_end INTEGER NOT NULL DEFAULT 0",
          );
          await customStatement(
            'ALTER TABLE firms ADD COLUMN current_end_at INTEGER',
          );
          await customStatement(
            'ALTER TABLE firms ADD COLUMN next_billing_at INTEGER',
          );
          debugPrint('Migration v60: Added subscription fields to firms');
        } catch (e) {
          debugPrint(
            'Migration v60: Could not add subscription fields to firms: $e',
          );
        }
        try {
          await customStatement('''
            CREATE TABLE IF NOT EXISTS "payment_history" (
              "id" TEXT NOT NULL,
              "created_at" INTEGER NOT NULL DEFAULT (strftime('%s','now')),
              "updated_at" INTEGER NOT NULL DEFAULT (strftime('%s','now')),
              "firm_id" TEXT REFERENCES firms(id),
              "paid_by" TEXT,
              "subscription_id" TEXT,
              "razorpay_order_id" TEXT,
              "razorpay_payment_id" TEXT,
              "razorpay_signature" TEXT,
              "amount" REAL NOT NULL,
              "currency" TEXT NOT NULL DEFAULT 'INR',
              "method" TEXT,
              "status" TEXT NOT NULL DEFAULT 'created',
              "billing_cycle" TEXT,
              "billing_start" INTEGER,
              "billing_end" INTEGER,
              "description" TEXT,
              "receipt" TEXT,
              "fees" REAL,
              "tax" REAL,
              "error_code" TEXT,
              "error_description" TEXT,
              "error_reason" TEXT,
              "email" TEXT,
              "contact" TEXT,
              "row_deleted" INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY ("id")
            )
          ''');
          debugPrint('Migration v60: Created payment_history table');
        } catch (e) {
          debugPrint(
            'Migration v60: Could not create payment_history table: $e',
          );
        }
      }
      if (from < 61) {
        try {
          await migrator.createTable(attendance);
          debugPrint('Migration v61: Created attendance table');
        } catch (e) {
          debugPrint('Migration v61: Could not create attendance table: $e');
        }
      }
      if (from < 62) {
        try {
          await customStatement(
            'ALTER TABLE attendance DROP COLUMN present_or_absent',
          );
          debugPrint(
            'Migration v62: Dropped present_or_absent from attendance',
          );
        } catch (e) {
          debugPrint('Migration v62: Could not drop present_or_absent: $e');
        }
        try {
          await customStatement(
            'ALTER TABLE attendance ADD COLUMN message TEXT',
          );
          debugPrint('Migration v62: Added message to attendance');
        } catch (e) {
          debugPrint('Migration v62: Could not add message: $e');
        }
      }
      if (from < 64) {
        try {
          await migrator.createTable(attendanceConfigurations);
          debugPrint('Migration v64: Created attendance_configuration table');
        } catch (e) {
          debugPrint(
            'Migration v64: Could not create attendance_configuration table: $e',
          );
        }
      }
      if (from < 65) {
        try {
          await customStatement(
            'ALTER TABLE attendance_configuration ADD COLUMN selected_firm_address TEXT',
          );
          await customStatement(
            'ALTER TABLE attendance_configuration ADD COLUMN allow_outside_max_distance INTEGER NOT NULL DEFAULT 0',
          );
          debugPrint(
            'Migration v65: Added selected_firm_address and allow_outside_max_distance',
          );
        } catch (e) {
          debugPrint('Migration v65: $e');
        }
      }
      if (from < 66) {
        // Rename attendance location columns and add checkout location columns
        final renames = [
          ('longitude', 'check_in_longitude'),
          ('latitude', 'check_in_latitude'),
          ('location_address', 'check_in_location_address'),
          ('qr_or_code_or_none', 'check_in_qr_or_code_or_none'),
        ];
        for (final (oldName, newName) in renames) {
          try {
            await customStatement(
              'ALTER TABLE attendance RENAME COLUMN $oldName TO $newName',
            );
            debugPrint(
              'Migration v66: Renamed $oldName to $newName in attendance',
            );
          } catch (e) {
            debugPrint('Migration v66: Could not rename $oldName: $e');
            // Fallback: add new column if rename not supported
            try {
              await customStatement(
                "ALTER TABLE attendance ADD COLUMN $newName TEXT",
              );
              debugPrint('Migration v66: Added $newName as fallback');
            } catch (e2) {
              debugPrint('Migration v66: Fallback add $newName failed: $e2');
            }
          }
        }
        final newCols = [
          ('check_out_longitude', 'REAL'),
          ('check_out_latitude', 'REAL'),
          ('check_out_location_address', 'TEXT'),
          ('check_out_qr_or_code_or_none', 'TEXT'),
          ('checkin_distance_from_office', 'REAL'),
          ('checkout_distance_from_office', 'REAL'),
        ];
        for (final (col, type) in newCols) {
          try {
            await customStatement(
              'ALTER TABLE attendance ADD COLUMN $col $type',
            );
            debugPrint('Migration v66: Added $col to attendance');
          } catch (e) {
            debugPrint('Migration v66: Could not add $col: $e');
          }
        }
      }
      if (from < 67) {
        // Attendance table is too far out of date on some devices — drop and recreate.
        // Data will be re-synced from Supabase on next syncAll.
        await customStatement('DROP TABLE IF EXISTS attendance');
        await migrator.createTable(attendance);
        debugPrint('Migration v67: Recreated attendance table');
      }
      if (from < 68) {
        // Ensure attendance table has all current columns (recreate if still outdated)
        await customStatement('DROP TABLE IF EXISTS attendance');
        await migrator.createTable(attendance);
        debugPrint('Migration v68: Recreated attendance table');
      }
      if (from < 69) {
        try {
          await customStatement(
            "ALTER TABLE attendance ADD COLUMN marked_by TEXT NOT NULL DEFAULT 'admin'",
          );
          debugPrint('Migration v69: Added marked_by to attendance');
        } catch (e) {
          debugPrint(
            'Migration v69: Could not add marked_by to attendance: $e',
          );
        }
      }
      if (from < 70) {
        try {
          await customStatement(
            'ALTER TABLE attendance_configuration ADD COLUMN allow_checkin INTEGER NOT NULL DEFAULT 1',
          );
          debugPrint(
            'Migration v70: Added allow_checkin to attendance_configuration',
          );
        } catch (e) {
          debugPrint('Migration v70: Could not add allow_checkin: $e');
        }
      }
      if (from < 71) {
        try {
          await customStatement(
            "ALTER TABLE attendance ADD COLUMN marked_by_id TEXT",
          );
          debugPrint('Migration v71: Added marked_by_id to attendance');
        } catch (e) {
          debugPrint('Migration v71: Could not add marked_by_id: $e');
        }
        try {
          await customStatement("ALTER TABLE attendance DROP COLUMN marked_by");
          debugPrint('Migration v71: Dropped marked_by column');
        } catch (e) {
          debugPrint(
            'Migration v71: Could not drop marked_by (non-critical): $e',
          );
        }
      }
      if (from < 72) {
        try {
          await migrator.createTable(leaves);
          debugPrint('Migration v72: Created leaves table');
        } catch (e) {
          debugPrint('Migration v72: Could not create leaves table: $e');
        }
      }
      if (from < 73) {
        try {
          await customStatement(
            'CREATE TABLE IF NOT EXISTS leave_configuration (id TEXT NOT NULL PRIMARY KEY, created_at INTEGER NOT NULL DEFAULT (strftime(\'%s\', \'now\')), updated_at INTEGER, row_deleted INTEGER NOT NULL DEFAULT 0, firm_id TEXT, financial_year TEXT, leave_config_details TEXT)',
          );
          debugPrint(
            'Migration v73: Created leave_configuration table (legacy, kept for schema continuity)',
          );
        } catch (e) {
          debugPrint(
            'Migration v73: Could not create leave_configuration table: $e',
          );
        }
      }
      if (from < 74) {
        // Add leave_type_id and firm_id to leaves table (columns added to Drift schema)
        for (final col in ['leave_type_id TEXT', 'firm_id TEXT']) {
          try {
            await customStatement('ALTER TABLE leaves ADD COLUMN $col');
            debugPrint('Migration v74: Added $col to leaves');
          } catch (e) {
            debugPrint('Migration v74: Could not add $col to leaves: $e');
          }
        }
      }
      if (from < 75) {
        await migrator.createTable(leaveTypes);
      }
      if (from < 76) {
        await migrator.addColumn(
          attendanceConfigurations,
          attendanceConfigurations.deductOnAbsent,
        );
        await migrator.addColumn(
          attendanceConfigurations,
          attendanceConfigurations.absentDeductionType,
        );
        await migrator.addColumn(
          attendanceConfigurations,
          attendanceConfigurations.absentCustomDeductionAmount,
        );
      }
      if (from < 78) {
        await customStatement('DROP TABLE IF EXISTS leave_calculations');
      }
      if (from < 79) {
        // Drop removed columns from leave_type
        for (final col in [
          'number_of_days',
          'assigned_for_month_or_year',
          'assigned_to_all',
          'custom_assigned_to',
          'reset_leave_in_monthly_or_yearly',
          'deduct_money',
          'deduction_period',
          'amount_deduction_type',
          'custom_deduction_amount',
          'unused_leave_type',
          'add_money_type',
          'amount_addition_type',
          'custom_addition_amount',
        ]) {
          try {
            await customStatement(
              'ALTER TABLE leave_type DROP COLUMN IF EXISTS $col',
            );
          } catch (_) {}
        }
        await migrator.createTable(leavePackages);
      }
      if (from < 80) {
        // leave_package.leave_type_id: add FK reference (column already exists as TEXT)
        // leave_type.id is stored as TEXT in local Drift, no type change needed.
        // leaves.leave_type_id: column already exists as TEXT, FK is logical only in Drift.
        // leaves.leave_package_id: new nullable FK column.
        try {
          await customStatement(
            'ALTER TABLE leaves ADD COLUMN leave_package_id TEXT REFERENCES leave_package(id)',
          );
          debugPrint('Migration v80: Added leave_package_id to leaves');
        } catch (e) {
          debugPrint(
            'Migration v80: Could not add leave_package_id to leaves: $e',
          );
        }
      }
      if (from < 81) {
        try {
          await customStatement(
            'ALTER TABLE leave_package ADD COLUMN carry_forward_years INTEGER',
          );
          debugPrint(
            'Migration v81: Added carry_forward_years to leave_package',
          );
        } catch (e) {
          debugPrint(
            'Migration v81: Could not add carry_forward_years to leave_package: $e',
          );
        }
      }
      if (from < 82) {
        try {
          await customStatement(
            'ALTER TABLE leave_package ADD COLUMN allow_past_date INTEGER DEFAULT 0',
          );
          debugPrint('Migration v82: Added allow_past_date to leave_package');
        } catch (e) {
          debugPrint(
            'Migration v82: Could not add allow_past_date to leave_package: $e',
          );
        }
      }
      if (from < 83) {
        try {
          await customStatement(
            "ALTER TABLE attendance_configuration ADD COLUMN absent_deduction_custom_assigned_to TEXT NOT NULL DEFAULT '[]'",
          );
          debugPrint(
            'Migration v83: Added absent_deduction_custom_assigned_to to attendance_configuration',
          );
        } catch (e) {
          debugPrint(
            'Migration v83: Could not add absent_deduction_custom_assigned_to: $e',
          );
        }
      }
      if (from < 84) {
        try {
          await customStatement(
            "ALTER TABLE attendance_configuration ADD COLUMN working_days TEXT NOT NULL DEFAULT '[]'",
          );
          debugPrint(
            'Migration v84: Added working_days to attendance_configuration',
          );
        } catch (e) {
          debugPrint('Migration v84: Could not add working_days: $e');
        }
      }
      if (from < 85) {
        try {
          await customStatement(
            "ALTER TABLE attendance_configuration ADD COLUMN checkin_grace_minutes INTEGER NOT NULL DEFAULT 0",
          );
          debugPrint(
            'Migration v85: Added checkin_grace_minutes to attendance_configuration',
          );
        } catch (e) {
          debugPrint('Migration v85: Could not add checkin_grace_minutes: $e');
        }
      }
      if (from < 86) {
        try {
          await customStatement(
            "ALTER TABLE attendance_configuration ADD COLUMN absent_deduction_assignment_type TEXT NOT NULL DEFAULT 'all'",
          );
          debugPrint(
            'Migration v86: Added absent_deduction_assignment_type to attendance_configuration',
          );
        } catch (e) {
          debugPrint(
            'Migration v86: Could not add absent_deduction_assignment_type: $e',
          );
        }
      }
      if (from < 87) {
        try {
          await migrator.createTable(holidayLists);
          debugPrint('Migration v87: Created holiday_list table');
        } catch (e) {
          debugPrint('Migration v87: Could not create holiday_list table: $e');
        }
      }

      if (from < 88) {
        try {
          await customStatement(
            "ALTER TABLE services ADD COLUMN gst INTEGER DEFAULT 0",
          );
          debugPrint('Migration v88: Added gst column to services');
        } catch (e) {
          debugPrint('Migration v88: Could not add gst to services: $e');
        }
      }

      if (from < 89) {
        try {
          await migrator.createTable(gst);
          debugPrint('Migration v89: Created gst table');
        } catch (e) {
          debugPrint('Migration v89: Could not create gst table: $e');
        }
      }

      if (from < 90) {
        try {
          await customStatement('ALTER TABLE users ADD COLUMN pin INTEGER');
          debugPrint('Migration v90: Added pin to users');
        } catch (e) {
          debugPrint('Migration v90: Could not add pin to users: $e');
        }
        try {
          await customStatement(
            'ALTER TABLE users ADD COLUMN screen_timeout INTEGER',
          );
          debugPrint('Migration v90: Added screen_timeout to users');
        } catch (e) {
          debugPrint(
            'Migration v90: Could not add screen_timeout to users: $e',
          );
        }
      }

      if (from < 91) {
        try {
          await migrator.createTable(perEmpSalary);
          debugPrint('Migration v91: Created per_emp_salary table');
        } catch (e) {
          debugPrint(
            'Migration v91: Could not create per_emp_salary table: $e',
          );
        }
        try {
          await migrator.createTable(empBankDetails);
          debugPrint('Migration v91: Created emp_bank_details table');
        } catch (e) {
          debugPrint(
            'Migration v91: Could not create emp_bank_details table: $e',
          );
        }
      }

      if (from < 92) {
        // salary_breakup_heads was removed in v99
      }

      if (from < 93) {
        try {
          await migrator.createTable(loanConfigurations);
          debugPrint('Migration v93: Created loan_configuration table');
        } catch (e) {
          debugPrint(
            'Migration v93: Could not create loan_configuration table: $e',
          );
        }
      }

      if (from < 94) {
        try {
          await migrator.addColumn(
            loanConfigurations,
            loanConfigurations.minLoanAmount,
          );
          debugPrint(
            'Migration v94: Added min_loan_amount to loan_configuration',
          );
        } catch (e) {
          debugPrint(
            'Migration v94: Could not add min_loan_amount to '
            'loan_configuration: $e',
          );
        }
      }

      if (from < 95) {
        try {
          await migrator.addColumn(
            loanConfigurations,
            loanConfigurations.minTenureMonths,
          );
          debugPrint(
            'Migration v95: Added min_tenure_months to loan_configuration',
          );
        } catch (e) {
          debugPrint(
            'Migration v95: Could not add min_tenure_months to '
            'loan_configuration: $e',
          );
        }
        try {
          await migrator.addColumn(
            loanConfigurations,
            loanConfigurations.maxTenureMonths,
          );
          debugPrint(
            'Migration v95: Added max_tenure_months to loan_configuration',
          );
        } catch (e) {
          debugPrint(
            'Migration v95: Could not add max_tenure_months to '
            'loan_configuration: $e',
          );
        }
      }

      if (from < 96) {
        try {
          await migrator.createTable(loans);
          debugPrint('Migration v96: Created loan table');
        } catch (e) {
          debugPrint('Migration v96: Could not create loan table: $e');
        }
      }

      if (from < 97) {
        try {
          await migrator.addColumn(
            loanConfigurations,
            loanConfigurations.autoDenyEnabled,
          );
          debugPrint(
            'Migration v97: Added auto_deny_enabled to loan_configuration',
          );
        } catch (e) {
          debugPrint(
            'Migration v97: Could not add auto_deny_enabled to '
            'loan_configuration: $e',
          );
        }
        try {
          await migrator.addColumn(
            loanConfigurations,
            loanConfigurations.autoDenyDays,
          );
          debugPrint(
            'Migration v97: Added auto_deny_days to loan_configuration',
          );
        } catch (e) {
          debugPrint(
            'Migration v97: Could not add auto_deny_days to '
            'loan_configuration: $e',
          );
        }
      }

      if (from < 98) {
        try {
          await migrator.addColumn(loans, loans.statement);
          debugPrint('Migration v98: Added statement to loan');
        } catch (e) {
          debugPrint('Migration v98: Could not add statement to loan: $e');
        }
      }

      if (from < 99) {
        try {
          await customStatement('DROP TABLE IF EXISTS "salary_breakup_heads"');
          debugPrint('Migration v99: Dropped salary_breakup_heads table');
        } catch (e) {
          debugPrint('Migration v99: Could not drop salary_breakup_heads: $e');
        }
      }

      if (from < 100) {
        try {
          await migrator.addColumn(perEmpSalary, perEmpSalary.payoutType);
          debugPrint('Migration v100: Added payout_type to per_emp_salary');
        } catch (e) {
          debugPrint(
            'Migration v100: Could not add payout_type to per_emp_salary: $e',
          );
        }
      }

      if (from < 101) {
        try {
          await migrator.createTable(payrollConfigurations);
          debugPrint('Migration v101: Created payroll_configuration table');
        } catch (e) {
          debugPrint(
            'Migration v101: Could not create payroll_configuration table: $e',
          );
        }
      }

      if (from < 102) {
        try {
          await migrator.createTable(perEmployeePfConfigs);
          debugPrint('Migration v102: Created per_employee_pf_config table');
        } catch (e) {
          debugPrint(
            'Migration v102: Could not create per_employee_pf_config table: $e',
          );
        }
      }

      if (from < 105) {
        // Scheduled salary updates were removed — the columns
        // upcoming_salary_breakup / salary_update_on_date (v104 previously
        // ensured salary_update_on_date existed) no longer exist in the
        // table definition. Editing a salary now always pushes the old
        // active breakup into salary_breakup_history immediately.
        try {
          final columns = await customSelect(
            "PRAGMA table_info('per_emp_salary')",
          ).get();
          final colNames = columns.map((r) => r.read<String>('name')).toSet();
          if (colNames.contains('upcoming_salary_breakup')) {
            await customStatement(
              'ALTER TABLE "per_emp_salary" DROP COLUMN "upcoming_salary_breakup"',
            );
          }
          if (colNames.contains('salary_update_on_date')) {
            await customStatement(
              'ALTER TABLE "per_emp_salary" DROP COLUMN "salary_update_on_date"',
            );
          }
          debugPrint(
            'Migration v105: Dropped upcoming_salary_breakup / salary_update_on_date from per_emp_salary',
          );
        } catch (e) {
          debugPrint('Migration v105: Could not update per_emp_salary: $e');
        }
      }

      if (from < 106) {
        // PF calculation snapshots moved into JSON: per_employee_pf_config
        // gained active_pf / pf_history and lost the flat wage/amount
        // columns. Existing rows are backfilled into an active_pf snapshot
        // (fresh UUID id) before the legacy columns are dropped.
        try {
          final columns = await customSelect(
            "PRAGMA table_info('per_employee_pf_config')",
          ).get();
          final colNames = columns.map((r) => r.read<String>('name')).toSet();

          if (!colNames.contains('active_pf')) {
            await customStatement(
              'ALTER TABLE "per_employee_pf_config" ADD COLUMN "active_pf" TEXT',
            );
          }
          if (!colNames.contains('pf_history')) {
            await customStatement(
              'ALTER TABLE "per_employee_pf_config" ADD COLUMN "pf_history" TEXT',
            );
          }

          if (colNames.contains('pf_wage_type') ||
              colNames.contains('pf_wage_for_calculation')) {
            final rows = await customSelect(
              'SELECT "id", "pf_wage_type", "pf_wage_for_calculation", '
              '"employee_pf_percentage" FROM "per_employee_pf_config"',
            ).get();
            for (final row in rows) {
              final snapshot = jsonEncode({
                'id': const Uuid().v4(),
                'pf_wage_for_calculation':
                    (row.data['pf_wage_for_calculation'] as num?)?.toDouble() ??
                    0,
                // Statutory EPF rates (see AddOrEditPf constants).
                'pf_wage_type':
                    row.data['pf_wage_type'] as String? ?? 'basic_salary',
                'employee_pf_percentage':
                    (row.data['employee_pf_percentage'] as num?)?.toDouble() ??
                    12.0,
                'employeer_eps_percentage': 8.33,
                'employeer_epf_percentage': 3.67,
              });
              await customStatement(
                'UPDATE "per_employee_pf_config" SET "active_pf" = ? WHERE "id" = ?',
                [snapshot, row.data['id'] as String],
              );
            }
          }

          for (final legacyCol in [
            'pf_wage_for_calculation',
            'pf_wage_type',
            'employee_pf_percentage',
            'employee_pf_amount',
            'eps_amount',
            'epf_amount',
          ]) {
            if (colNames.contains(legacyCol)) {
              await customStatement(
                'ALTER TABLE "per_employee_pf_config" DROP COLUMN "$legacyCol"',
              );
            }
          }
          debugPrint(
            'Migration v106: Migrated per_employee_pf_config to active_pf / pf_history',
          );
        } catch (e) {
          debugPrint(
            'Migration v106: Could not update per_employee_pf_config: $e',
          );
        }
      }

      if (from < 107) {
        // The payroll period start day concept was removed — the UI no longer
        // shows it and payroll_configuration no longer persists it.
        try {
          final columns = await customSelect(
            "PRAGMA table_info('payroll_configuration')",
          ).get();
          final colNames = columns.map((r) => r.read<String>('name')).toSet();
          if (colNames.contains('payroll_period_start_day')) {
            await customStatement(
              'ALTER TABLE "payroll_configuration" DROP COLUMN '
              '"payroll_period_start_day"',
            );
          }
          debugPrint(
            'Migration v107: Dropped payroll_period_start_day from '
            'payroll_configuration',
          );
        } catch (e) {
          debugPrint(
            'Migration v107: Could not drop payroll_period_start_day: $e',
          );
        }
      }

      if (from < 108) {
        try {
          await migrator.createTable(payslipLists);
          debugPrint('Migration v108: Created payslip_list table');
        } catch (e) {
          debugPrint('Migration v108: Could not create payslip_list table: $e');
        }
      }

      if (from < 109) {
        try {
          await migrator.addColumn(payslipLists, payslipLists.employeeId);
          debugPrint('Migration v109: Added employee_id to payslip_list');
        } catch (e) {
          debugPrint(
            'Migration v109: Could not add employee_id to payslip_list: $e',
          );
        }
      }

      if (from < 110) {
        try {
          await migrator.createTable(empPayrollAdditions);
          debugPrint('Migration v110: Created emp_payroll_addition table');
        } catch (e) {
          debugPrint(
            'Migration v110: Could not create emp_payroll_addition table: $e',
          );
        }
        try {
          await migrator.createTable(empPayrollDeductions);
          debugPrint('Migration v110: Created emp_payroll_deduction table');
        } catch (e) {
          debugPrint(
            'Migration v110: Could not create emp_payroll_deduction table: $e',
          );
        }
      }

      if (from < 111) {
        // Loan repayment schedule was stored as two full timestamps
        // (loan_date / due_date). It is now month-granularity text
        // (emi_start_month_year / emi_end_month_year, 'yyyy-MM'), because an
        // EMI is deducted in a payroll month, not on a specific day.
        try {
          final existing = await customSelect(
            "SELECT name FROM sqlite_master WHERE type='table' AND name='loan'",
          ).get();
          if (existing.isEmpty) {
            // The table itself never landed (stale IndexedDB / aborted
            // migration) — create it with the new schema instead of renaming.
            await migrator.createTable(loans);
            debugPrint('Migration v111: Created missing loan table');
          } else {
            await customStatement(
              'ALTER TABLE loan RENAME COLUMN loan_date TO emi_start_month_year',
            );
            await customStatement(
              'ALTER TABLE loan RENAME COLUMN due_date TO emi_end_month_year',
            );
            // Normalise the leftover timestamp values to 'yyyy-MM' and re-base
            // them onto the new rule: the first instalment moves from the
            // application month to the month after it, so the final month
            // (start + tenure − 1) stays exactly where it was. Drift stores
            // DateTime as Unix seconds, but older rows may hold ISO strings,
            // so each row is converted in Dart.
            final rows = await customSelect(
              'SELECT id, emi_start_month_year, emi_end_month_year, '
              'tenure_months FROM loan',
            ).get();
            for (final row in rows) {
              final schedule = _rebasedLoanSchedule(
                legacyStart: row.data['emi_start_month_year'],
                legacyEnd: row.data['emi_end_month_year'],
                legacyTenure: row.data['tenure_months'],
              );
              await customStatement(
                'UPDATE loan SET emi_start_month_year = ?, '
                'emi_end_month_year = ? WHERE id = ?',
                [schedule.start, schedule.end, row.data['id']],
              );
            }
            debugPrint(
              'Migration v111: Loan EMI columns converted to month-year '
              '(${rows.length} row(s))',
            );
          }
        } catch (e) {
          debugPrint(
            'Migration v111: Could not convert the loan EMI columns: $e',
          );
        }
      }

      if (from < 112) {
        // `settled_on` follows the EMI columns to month granularity: a loan is
        // settled within a payroll month, so only 'yyyy-MM' is retained. Kept
        // as its own step (rather than folded into v111) so databases that
        // already ran v111 are converted too.
        try {
          final rows = await customSelect(
            'SELECT id, settled_on FROM loan WHERE settled_on IS NOT NULL',
          ).get();
          for (final row in rows) {
            await customStatement(
              'UPDATE loan SET settled_on = ? WHERE id = ?',
              [_monthYearFromLegacy(row.data['settled_on']), row.data['id']],
            );
          }
          debugPrint(
            'Migration v112: Loan settled_on converted to month-year '
            '(${rows.length} row(s))',
          );
        } catch (e) {
          debugPrint(
            'Migration v112: Could not convert the loan settled_on column: $e',
          );
        }
      }

      if (from < 113) {
        // `absent_deduction_assignment_type` (v86) superseded the boolean
        // `absent_deduction_assigned_to_all` (v83): the boolean was only ever
        // written as a derivative of it (`assignment_type == 'all'`) and never
        // read back. The duplicate column is dropped so the local schema
        // matches `AttendanceConfigurations` again.
        try {
          await customStatement(
            'ALTER TABLE attendance_configuration DROP COLUMN absent_deduction_assigned_to_all',
          );
          debugPrint(
            'Migration v113: Dropped absent_deduction_assigned_to_all from attendance_configuration',
          );
        } catch (e) {
          debugPrint(
            'Migration v113: Could not drop absent_deduction_assigned_to_all: $e',
          );
        }
      }

      if (from < 114) {
        // Monthly attendance / leave deduction amounts per employee: one row
        // per (firm, employee, payroll month) with the salary deduction
        // caused by absences and by paid leaves.
        try {
          await migrator.createTable(attendanceOrLeaveDeductionAmounts);
          debugPrint(
            'Migration v114: Created attendance_or_leave_deduction_amount '
            'table',
          );
        } catch (e) {
          debugPrint(
            'Migration v114: Could not create '
            'attendance_or_leave_deduction_amount table: $e',
          );
        }
      }

      if (from < 115) {
        // The "When to deduct" absent-deduction option was removed from the
        // UI: the amount is now always taken per absent day, so the
        // monthly / fy-end period selector and its column are gone.
        try {
          await customStatement(
            'ALTER TABLE attendance_configuration DROP COLUMN absent_deduction_period',
          );
          debugPrint(
            'Migration v115: Dropped absent_deduction_period from '
            'attendance_configuration',
          );
        } catch (e) {
          debugPrint(
            'Migration v115: Could not drop absent_deduction_period: $e',
          );
        }
      }

      if (from < 116) {
        // Payroll generation & salary payment configuration was removed
        // from the UI: payslips are generated on demand from the employee's
        // Payslips tab and the salary payment date is picked in the
        // generation dialog. The per-firm mode/day columns are dropped to
        // match the trimmed Supabase table.
        for (final column in const [
          'generation_mode',
          'generation_day',
          'payment_mode',
          'payment_day',
        ]) {
          try {
            await customStatement(
              'ALTER TABLE payroll_configuration DROP COLUMN $column',
            );
          } catch (e) {
            debugPrint('Migration v116: Could not drop $column: $e');
          }
        }
        debugPrint(
          'Migration v116: Dropped payroll generation/payment columns from '
          'payroll_configuration',
        );
      }

      if (from < 117) {
        // The "When to deduct" leave-package option was removed from the UI:
        // the salary deduction amount is now always taken every month, so the
        // fy_end / monthly period selector and its column are gone (mirrors
        // the attendance_configuration change in v115).
        try {
          await customStatement(
            'ALTER TABLE leave_package DROP COLUMN deduction_period',
          );
          debugPrint(
            'Migration v117: Dropped deduction_period from leave_package',
          );
        } catch (e) {
          debugPrint('Migration v117: Could not drop deduction_period: $e');
        }
      }

      if (from < 118) {
        // The "Add Money" unused-leave option was removed from the UI: only
        // none / carry_forward remain, so the addition type and amount
        // columns are gone.
        for (final column in const [
          'amount_addition_type',
          'custom_addition_amount',
        ]) {
          try {
            await customStatement(
              'ALTER TABLE leave_package DROP COLUMN $column',
            );
          } catch (e) {
            debugPrint('Migration v118: Could not drop $column: $e');
          }
        }
        debugPrint(
          'Migration v118: Dropped amount_addition_type and '
          'custom_addition_amount from leave_package',
        );
      }

      if (from < 119) {
        // Recurring additions/deductions record when they were paused
        // (paused items are automatically deleted 14 days after pausing).
        try {
          await migrator.addColumn(
            empPayrollAdditions,
            empPayrollAdditions.pausedDate,
          );
        } catch (e) {
          debugPrint(
            'Migration v119: Could not add paused_date to '
            'emp_payroll_addition: $e',
          );
        }
        try {
          await migrator.addColumn(
            empPayrollDeductions,
            empPayrollDeductions.pausedDate,
          );
        } catch (e) {
          debugPrint(
            'Migration v119: Could not add paused_date to '
            'emp_payroll_deduction: $e',
          );
        }
        debugPrint(
          'Migration v119: Added paused_date to emp_payroll_addition and '
          'emp_payroll_deduction',
        );
      }

      if (from < 120) {
        // Districts are now global data shared by every firm — the firm_id
        // column was removed (mirrors the Supabase `district` table change).
        try {
          await customStatement('ALTER TABLE districts DROP COLUMN firm_id');
          debugPrint('Migration v120: Dropped firm_id from districts');
        } catch (e) {
          debugPrint('Migration v120: Could not drop firm_id: $e');
        }
      }

      if (from < 121) {
        // Case types are now global data shared by every firm — the firm_id
        // column was removed (mirrors the Supabase `case_type` table change).
        try {
          await customStatement('ALTER TABLE case_types DROP COLUMN firm_id');
          debugPrint('Migration v121: Dropped firm_id from case_types');
        } catch (e) {
          debugPrint('Migration v121: Could not drop firm_id: $e');
        }
      }

      if (from < 124) {
        // Court reference tables (court_complex, case_type,
        // establishment_list, tribunal_list, high_court_list, bench_list)
        // are no longer mirrored in the local Drift database — the app reads
        // them directly from Supabase. Old databases migrated from < v122
        // still carry FK constraints on cases.court_complex_id and
        // cases.case_type pointing at these tables, so DROP TABLE fails
        // unless those FKs are rebuilt first: with foreign_keys OFF,
        // recreate cases without the FKs, copy the data, drop the originals
        // (which also drops the reference tables), then drop the now
        // parentless reference tables.
        try {
          final existingComplex = await customSelect(
            "SELECT name FROM sqlite_master WHERE type='table' AND name='court_complex'",
          ).get();
          final existingType = await customSelect(
            "SELECT name FROM sqlite_master WHERE type='table' AND name='case_type'",
          ).get();
          debugPrint(
            'Migration v124: existing court_complex=${existingComplex.isNotEmpty}, case_type=${existingType.isNotEmpty}',
          );
          if (existingComplex.isNotEmpty || existingType.isNotEmpty) {
            final casesInfo = await customSelect(
              'PRAGMA table_info(cases)',
            ).get();
            if (casesInfo.isNotEmpty) {
              await customStatement('PRAGMA foreign_keys=OFF');
              try {
                // Recreate cases without ANY FK constraints (only foreign keys
                // to court_complex / case_type need removing, but cases has
                // others too — so drop them all and re-add the ones that still
                // exist in the new schema.
                await customStatement('''
                  CREATE TABLE "cases_no_fk" (
                    "id" TEXT NOT NULL,
                    "created_at" INTEGER NOT NULL DEFAULT (strftime('%s','now')),
                    "state" TEXT,
                    "district_id" TEXT REFERENCES district (id),
                    "case_filling_date" INTEGER,
                    "court_complex_id" TEXT,
                    "case_number" TEXT,
                    "case_type" TEXT,
                    "cnr_number" TEXT,
                    "court_proceeding" TEXT,
                    "case_status" TEXT,
                    "decision_date" INTEGER,
                    "verdict" TEXT,
                    "firm_id" TEXT REFERENCES firms (id),
                    "applicant_advocate_id" TEXT,
                    "applicant_advocate_name" TEXT,
                    "respondent_advocate_id" TEXT,
                    "respondent_advocate_name" TEXT,
                    "court_number" TEXT,
                    "judge" TEXT,
                    "case_filling_type" TEXT,
                    "final_order_judgement_file" TEXT,
                    "final_order_judgement_file_size" REAL,
                    "diary_no" TEXT,
                    "applicant_client_id" TEXT,
                    "respondent_client_id" TEXT,
                    "applicant_name" TEXT,
                    "respondent_name" TEXT,
                    "applicant_address" TEXT,
                    "respondent_address" TEXT,
                    "applicant_contact_number" TEXT,
                    "respondent_contact_number" TEXT,
                    "applicant_advocate_logs" TEXT,
                    "respondent_advocate_logs" TEXT,
                    "police_station" TEXT,
                    "investigation_officer" TEXT,
                    "under_section" TEXT,
                    "fir_number" TEXT,
                    "investigation_officer_contact_number" TEXT,
                    "updated_at" INTEGER,
                    "row_deleted" INTEGER NOT NULL DEFAULT 0,
                    PRIMARY KEY ("id")
                  )
                ''');
                // column list is identical for both tables, so COPY everything
                await customStatement(
                  'INSERT INTO "cases_no_fk" SELECT * FROM "cases"',
                );
                await customStatement('DROP TABLE "cases"');
                await customStatement(
                  'ALTER TABLE "cases_no_fk" RENAME TO "cases"',
                );
                debugPrint('Migration v124: Rebuilt cases without stale FKs');
              } catch (e) {
                debugPrint('Migration v124: Could not rebuild cases FKs: $e');
              }
            }
          }
        } catch (e) {
          debugPrint('Migration v124: Error preparing FK rebuild: $e');
        }
        // With foreign keys OFF or FKs rebuilt, drop the 6 reference tables.
        for (final tableName in [
          'court_complex',
          'case_type',
          'establishment_list',
          'tribunal_list',
          'high_court_list',
          'bench_list',
        ]) {
          try {
            await customStatement('DROP TABLE IF EXISTS "$tableName"');
            debugPrint('Migration v124: Dropped $tableName table');
          } catch (e) {
            debugPrint('Migration v124: Could not drop $tableName: $e');
          }
        }
        try {
          await customStatement('PRAGMA foreign_keys=ON');
        } catch (e) {
          debugPrint('Migration v124: Could not re-enable foreign_keys: $e');
        }
      }
      if (from < 125) {
        final newCols = [
          ('cases', 'court', 'TEXT'),
          ('cases', 'high_court', 'TEXT'),
          ('cases', 'bench', 'TEXT'),
          ('cases', 'tribunal', 'TEXT'),
          ('cases', 'sub_bench', 'TEXT'),
          ('cases', 'court_complex', 'TEXT'),
          ('cases', 'district', 'TEXT'),
        ];
        for (final (table, column, type) in newCols) {
          try {
            await customStatement(
              'ALTER TABLE $table ADD COLUMN $column $type',
            );
            debugPrint('Migration v125: Added $column to $table');
          } catch (e) {
            debugPrint('Migration v125: Could not add $column to $table: $e');
          }
        }
      }
      if (from < 126) {
        try {
          await customStatement(
            'ALTER TABLE clients ADD COLUMN contact_person_designation_for_org TEXT',
          );
          debugPrint(
            'Migration v126: Added contact_person_designation_for_org to clients',
          );
        } catch (e) {
          debugPrint(
            'Migration v126: Could not add contact_person_designation_for_org to clients: $e',
          );
        }
      }
      if (from < 127) {
        await migrator.addColumn(firms, firms.email);
        await migrator.addColumn(firms, firms.website);
      }
      if (from < 128) {
        await migrator.addColumn(firms, firms.phone);
      }
      if (from < 129) {
        try {
          await migrator.addColumn(
            invoiceSettings,
            invoiceSettings.showQtyColumn,
          );
          await migrator.addColumn(
            invoiceSettings,
            invoiceSettings.showDiscountColumn,
          );
          debugPrint(
            'Migration v129: Added show_qty_column and show_discount_column '
            'to invoice_settings',
          );
        } catch (e) {
          debugPrint(
            'Migration v129: Could not add qty/discount columns to '
            'invoice_settings: $e',
          );
        }
      }
      if (from < 130) {
        // Task types are now a static list stored as text in tasks.task_type;
        // the task_type table is gone.
        try {
          await migrator.addColumn(appTasks, appTasks.taskType);
        } catch (e) {
          debugPrint('Migration v130: Could not add task_type to tasks: $e');
        }
        try {
          await customStatement(
            'UPDATE tasks SET task_type = (SELECT task_type_name FROM '
            'task_type WHERE task_type.id = tasks.task_type_id) '
            'WHERE task_type IS NULL AND task_type_id IS NOT NULL',
          );
        } catch (e) {
          debugPrint('Migration v130: Could not backfill task_type: $e');
        }
        try {
          await migrator.dropColumn(appTasks, 'task_type_id');
        } catch (e) {
          debugPrint('Migration v130: Could not drop task_type_id: $e');
        }
        await customStatement('DROP TABLE IF EXISTS task_type');
      }
      if (from < 131) {
        // users.last_working_date — final-month payroll cut-off on termination.
        try {
          await migrator.addColumn(appUsers, appUsers.lastWorkingDate);
        } catch (e) {
          debugPrint(
            'Migration v131: Could not add last_working_date to users: $e',
          );
        }
      }
      if (from < 132) {
        // clients.gst_number — recipient GSTIN for GSTR-1 (B2B vs B2C, RCM).
        try {
          await migrator.addColumn(clients, clients.gstNumber);
        } catch (e) {
          debugPrint('Migration v132: Could not add gst_number to clients: $e');
        }
      }
      if (from < 133) {
        // cases.tribunal_location — DRT / DRAT location chosen for the case.
        try {
          await migrator.addColumn(cases, cases.tribunalLocation);
        } catch (e) {
          debugPrint(
            'Migration v133: Could not add tribunal_location to cases: $e',
          );
        }
      }
      if (from < 134) {
        // invoice_settings: payment QR image + UPI ID display toggles.
        for (final col in [
          invoiceSettings.showPaymentQr,
          invoiceSettings.paymentQrUrl,
          invoiceSettings.showPaymentUpi,
        ]) {
          try {
            await migrator.addColumn(invoiceSettings, col);
          } catch (e) {
            debugPrint('Migration v134: Could not add ${col.name}: $e');
          }
        }
        // The UPI ID used to be shown inside the bank details block; keep
        // showing it for firms that already had one.
        try {
          await customStatement(
            'UPDATE invoice_settings SET show_payment_upi = 1 '
            "WHERE COALESCE(show_bank_details, 0) = 1 "
            "AND COALESCE(upi_id, '') <> ''",
          );
        } catch (e) {
          debugPrint('Migration v134: Could not backfill show_payment_upi: $e');
        }
      }
      if (from < 135) {
        // invoice_settings: adjustable logo / signature / payment QR sizes.
        for (final col in [
          invoiceSettings.logoSizePercent,
          invoiceSettings.signatureSizePercent,
          invoiceSettings.paymentQrSizePercent,
        ]) {
          try {
            await migrator.addColumn(invoiceSettings, col);
          } catch (e) {
            debugPrint('Migration v135: Could not add ${col.name}: $e');
          }
        }
      }
      if (from < 136) {
        // Multiple bank accounts (invoice_settings) + per-invoice bank snapshot.
        for (final col in [
          invoiceSettings.bankAccounts,
          invoiceSettings.selectBankOnInvoice,
        ]) {
          try {
            await migrator.addColumn(invoiceSettings, col);
          } catch (e) {
            debugPrint('Migration v136: Could not add ${col.name}: $e');
          }
        }
        try {
          await migrator.addColumn(invoices, invoices.bankDetails);
        } catch (e) {
          debugPrint('Migration v136: Could not add bank_details: $e');
        }
      }
      if (from < 137) {
        // Optional transaction ID + UPI app on expenses; UPI app on recurring headers.
        for (final add in <Future<void> Function()>[
          () => migrator.addColumn(expenses, expenses.transactionId),
          () => migrator.addColumn(expenses, expenses.upiApp),
          () => migrator.addColumn(
            recurringExpenseHeaders,
            recurringExpenseHeaders.upiApp,
          ),
        ]) {
          try {
            await add();
          } catch (e) {
            debugPrint('Migration v137: Could not add expense column: $e');
          }
        }
      }
      if (from < 138) {
        // Optional message included in appointment emails.
        try {
          await migrator.addColumn(appointments, appointments.message);
        } catch (e) {
          debugPrint('Migration v138: Could not add appointments.message: $e');
        }
      }
      if (from < 139) {
        // Configurable invoice number format (invoice_settings).
        for (final col in [
          invoiceSettings.invoiceNumberPrefix,
          invoiceSettings.invoiceNumberSeparator,
          invoiceSettings.invoiceNumberShowFy,
          invoiceSettings.invoiceNumberFyFormat,
        ]) {
          try {
            await migrator.addColumn(invoiceSettings, col);
          } catch (e) {
            debugPrint('Migration v139: Could not add ${col.name}: $e');
          }
        }
      }
      if (from < 143) {
        // Local bookkeeping for partial sync (which on-demand ranges are
        // already complete on this device).
        try {
          await migrator.createTable(syncCoverages);
        } catch (e) {
          debugPrint('Migration v143: Could not create sync_coverage: $e');
        }
      }
      if (from < 144) {
        // Invoice case tag + extra reference-details cards.
        for (final col in [invoices.caseId, invoices.referenceDetails]) {
          try {
            await migrator.addColumn(invoices, col);
          } catch (e) {
            debugPrint('Migration v144: Could not add invoice column: $e');
          }
        }
      }
      if (from < 145) {
        // Multi-parent hierarchy: designation.reports_to and
        // users.assigned_to hold a JSON list of ids instead of one id.
        for (final sql in [
          "UPDATE designation SET reports_to = CASE "
              "WHEN reports_to IS NULL OR reports_to = '' THEN '[]' "
              "WHEN substr(reports_to, 1, 1) = '[' THEN reports_to "
              "ELSE '[\"' || reports_to || '\"]' END",
          "UPDATE users SET assigned_to = CASE "
              "WHEN assigned_to IS NULL OR assigned_to = '' THEN '[]' "
              "WHEN substr(assigned_to, 1, 1) = '[' THEN assigned_to "
              "ELSE '[\"' || assigned_to || '\"]' END",
        ]) {
          try {
            await customStatement(sql);
          } catch (e) {
            debugPrint('Migration v145: Could not convert parent ids: $e');
          }
        }
      }
      if (from < 142) {
        // Per-invoice subject line.
        try {
          await migrator.addColumn(invoices, invoices.subject);
        } catch (e) {
          debugPrint('Migration v142: Could not add invoice.subject: $e');
        }
      }
      if (from < 141) {
        // "Ask whether to show the PAN on each invoice" setting + the
        // per-invoice answer.
        try {
          await migrator.addColumn(
            invoiceSettings,
            invoiceSettings.askPanOnInvoice,
          );
        } catch (e) {
          debugPrint('Migration v141: Could not add ask_pan_on_invoice: $e');
        }
        try {
          await migrator.addColumn(invoices, invoices.showPanNumber);
        } catch (e) {
          debugPrint(
            'Migration v141: Could not add invoice.show_pan_number: $e',
          );
        }
      }
      if (from < 140) {
        // Per-invoice reference details + their print settings.
        for (final col in [
          invoices.fileNumber,
          invoices.sourcingPersonName,
          invoices.loanAccountNumber,
          invoices.customerPhoneNumber,
          invoices.sourcingPersonPhoneNumber,
        ]) {
          try {
            await migrator.addColumn(invoices, col);
          } catch (e) {
            debugPrint('Migration v140: Could not add invoice.${col.name}: $e');
          }
        }
        for (final col in [
          invoiceSettings.showReferenceDetails,
          invoiceSettings.referenceDetailFields,
        ]) {
          try {
            await migrator.addColumn(invoiceSettings, col);
          } catch (e) {
            debugPrint('Migration v140: Could not add ${col.name}: $e');
          }
        }
      }
    }),
  );

  /// Set when this run had to rebuild the local schema because migrating the
  /// existing file failed. The tables are empty then, so the next sync must be
  /// a full download, not an incremental one.
  static bool localDataWasReset = false;

  /// Runs the migration [steps]; if any of them throws, rebuilds the schema
  /// from scratch instead of failing.
  ///
  /// drift saves the new schema version only after the migration finished, so
  /// a step that throws (an old file whose shape an early unguarded step does
  /// not expect, typically on a Windows machine that kept the database of an
  /// old build) made the database fail to open on every query, for good: the
  /// first download then stopped at 0 B on every Redownload. Every table here
  /// is a copy of the cloud data, which the full download puts back.
  Future<void> _guardedUpgrade(
    Migrator migrator,
    int from,
    int to,
    Future<void> Function() steps,
  ) async {
    try {
      await steps();
    } catch (e, st) {
      debugPrint('Migration $from -> $to failed, rebuilding local schema: $e');
      debugPrint('$st');
      await _rebuildSchema(migrator);
    }
  }

  Future<void> _rebuildSchema(Migrator migrator) async {
    try {
      await customStatement('PRAGMA foreign_keys=OFF');
    } catch (_) {}
    final rows = await customSelect(
      "SELECT type, name FROM sqlite_master "
      "WHERE name NOT LIKE 'sqlite_%' AND type IN ('view', 'trigger', 'table')",
    ).get();
    // Views and triggers first: they reference the tables.
    const order = {'view': 0, 'trigger': 1, 'table': 2};
    final objects =
        rows
            .map((r) => (r.read<String>('type'), r.read<String>('name')))
            .toList()
          ..sort((a, b) => order[a.$1]!.compareTo(order[b.$1]!));
    for (final (type, name) in objects) {
      final escaped = name.replaceAll('"', '""');
      try {
        await customStatement(
          'DROP ${type.toUpperCase()} IF EXISTS "$escaped"',
        );
      } catch (e) {
        debugPrint('Rebuild schema: could not drop $type $name: $e');
      }
    }
    await migrator.createAll();
    localDataWasReset = true;
    debugPrint('Rebuild schema: local tables recreated, full download needed');
  }

  /// Deletes all data from all tables.
  ///
  /// Each `DELETE` is wrapped in a try/catch so that if a table is missing
  /// (e.g. on web when an IndexedDB has a stale schema and a prior rename
  /// migration never landed), the rest of the tables can still be cleared
  /// and the offending migration can be re-run on the next open.
  Future<void> clearAllTables() async {
    await transaction(() async {
      for (final table in allTables) {
        try {
          await delete(table).go();
        } catch (e) {
          debugPrint(
            'clearAllTables: skipping ${table.actualTableName} (likely '
            'missing in underlying SQLite): $e',
          );
        }
      }
    });
  }
}

QueryExecutor _openConnection() {
  return driftDatabase(
    name: 'advok',
    // Windows keeps the file out of Documents (OneDrive / Controlled Folder
    // Access / leftovers of old installs); see nativeDatabasePath.
    native: const DriftNativeOptions(databasePath: nativeDatabasePath),
    web: DriftWebOptions(
      sqlite3Wasm: Uri.parse('sqlite3.wasm'),
      driftWorker: Uri.parse('drift_worker.js'),
    ),
  );
}

/// Converts a value left behind by the retired `loan_date` / `due_date`
/// timestamp columns into a 'yyyy-MM' month-year string. Handles the shapes
/// the column could hold — Unix seconds (Drift's default DateTime encoding),
/// milliseconds, ISO strings and full timestamps. Null/invalid values stay
/// null.
String? _monthYearFromLegacy(dynamic value) {
  final parsed = _dateTimeFromLegacy(value);
  if (parsed == null) return null;
  return _monthYearKey(parsed);
}

/// Re-bases a legacy loan schedule onto the month-based rule introduced in
/// schema v111. Legacy rows stored `loan_date` (the application month) and
/// `due_date` = application month + tenure, and the first EMI fell in the
/// application month. The new rule starts one month later, so the start moves
/// forward a month and the end becomes start + tenure − 1 — which lands on the
/// original final month, leaving the last instalment where it always was.
({String? start, String? end}) _rebasedLoanSchedule({
  required dynamic legacyStart,
  required dynamic legacyEnd,
  required dynamic legacyTenure,
}) {
  final legacyEndMonthYear = _monthYearFromLegacy(legacyEnd);
  final startMonthYear = _monthYearFromLegacy(legacyStart);
  if (startMonthYear == null) {
    return (start: null, end: legacyEndMonthYear);
  }

  final startMonth = DateTime.tryParse('$startMonthYear-01');
  if (startMonth == null) {
    return (start: startMonthYear, end: legacyEndMonthYear);
  }

  // Application month + 1 (DateTime normalises December → January).
  final newStart = DateTime(startMonth.year, startMonth.month + 1);
  final tenure = legacyTenure is num
      ? legacyTenure.toInt()
      : int.tryParse('${legacyTenure ?? ''}');

  final newEnd = (tenure != null && tenure > 0)
      ? DateTime(newStart.year, newStart.month + tenure - 1)
      : null;

  return (
    start: _monthYearKey(newStart),
    end: newEnd == null ? legacyEndMonthYear : _monthYearKey(newEnd),
  );
}

/// Formats a [DateTime] as the 'yyyy-MM' month-year key used by the loan EMI
/// columns.
String _monthYearKey(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}';

/// Interprets a legacy `loan_date` / `due_date` value as a [DateTime],
/// accepting [DateTime]s, epoch seconds/milliseconds, numeric strings and
/// ISO timestamps. Null/invalid values return null.
DateTime? _dateTimeFromLegacy(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  if (value is num) return _dateTimeFromEpoch(value.toInt());

  final text = value.toString().trim();
  if (text.isEmpty) return null;
  final epoch = int.tryParse(text);
  if (epoch != null) return _dateTimeFromEpoch(epoch);
  // A bare 'yyyy-MM' needs a day before DateTime can parse it.
  return DateTime.tryParse(text.length == 7 ? '$text-01' : text);
}

/// Interprets [value] as an epoch timestamp, tolerating both seconds
/// (Drift's DateTime encoding) and milliseconds.
DateTime _dateTimeFromEpoch(int value) {
  final millis = value.abs() > 100000000000 ? value : value * 1000;
  return DateTime.fromMillisecondsSinceEpoch(millis);
}
