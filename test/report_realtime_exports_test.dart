import 'dart:io';

import 'package:avdok/database/sync_to_drift_and_subscribe.dart'
    show SyncOnDemand;
import 'package:avdok/all_pages_and_component_tree/Reports/Common/attendance_reports.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Common/cash_flow_report.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Common/general_ledger.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Common/leave_report.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Common/expense_report.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Common/profit_loss_report.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Common/report_excel_button.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Common/sale_analysis.dart';
import 'package:avdok/database/database.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/xlsx_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  late AppDatabase db;
  final now = DateTime.now();
  final date = DateTime(now.year, now.month, now.day);

  setUpAll(() async {
    // Keep the singleton database isolated from the user's app database.
    directory = await Directory.systemTemp.createTemp(
      'avdok_live_reports_test_',
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pathChannel,
      (_) async => directory.path,
    );
    db = AppDatabase.instance;
    await db.into(db.firms).insert(FirmsCompanion.insert(id: 'firm'));
    // No server in tests: reports show the local rows (partial sync would
    // otherwise try to fetch older attendance first).
    Globals.internet.value = false;
  });

  tearDownAll(() async {
    SyncOnDemand.reset();
    await db.close();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(pathChannel, null);
    await directory.delete(recursive: true);
    Globals.firmDetails = null;
  });

  setUp(() async {
    Globals.firmDetails = FirmModel(
      id: 'firm',
      createdAt: date,
      firmName: 'Test Firm',
      ownerId: 'owner',
    );
    await db.delete(db.leaves).go();
    await db.delete(db.leavePackages).go();
    await db.delete(db.leaveTypes).go();
    await db.delete(db.attendance).go();
    await db.delete(db.appUsers).go();
    await db.delete(db.invoices).go();
    await db.delete(db.clients).go();
    await db.delete(db.expenses).go();
    await db
        .into(db.expenses)
        .insert(
          ExpensesCompanion.insert(
            id: 'expense',
            firmId: const Value('firm'),
            date: Value(date),
            expenceNumber: const Value('EXP-001'),
            expenceDetails: const Value('Court fees'),
            expenceAmount: const Value(100),
            paymentAmount: const Value(100),
            purchaseType: const Value('Cash'),
          ),
        );
    SaleAnalysisReport.resetMemory();
  });

  Future<void> refresh(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  XlsxTable export(WidgetTester tester) => decodeXlsx(
    tester
        .widget<ReportExcelButton>(find.byType(ReportExcelButton))
        .buildBytes(),
  );

  num summaryValue(XlsxTable table, String label) =>
      num.parse(table.rows.firstWhere((r) => r.cell(0) == label).cell(1));

  Future<void> mount(WidgetTester tester, Widget report) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: report)));
    await refresh(tester);
    await refresh(tester);
    await refresh(tester);
    await refresh(tester);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  }

  Future<void> seedClient() async {
    await db
        .into(db.clients)
        .insert(
          ClientsCompanion.insert(
            id: 'client',
            name: const Value('Test Client'),
            firmId: const Value('firm'),
          ),
        );
    await db
        .into(db.invoices)
        .insert(
          InvoicesCompanion.insert(
            id: 'invoice',
            firmId: const Value('firm'),
            clientId: const Value('client'),
            invoiceDate: Value(date),
            invoiceNumber: const Value('INV-001'),
            grandTotal: const Value(100),
            saleType: const Value('Credit'),
          ),
        );
  }

  Future<void> seedEmployee() => db
      .into(db.appUsers)
      .insert(
        AppUsersCompanion.insert(
          id: 'employee',
          name: const Value('Test Employee'),
          firmId: const Value('firm'),
          admin: const Value(false),
          joiningDate: Value(DateTime(now.year, 1, 1)),
        ),
      );

  for (final scenario in <({String name, Widget report, String metric})>[
    (name: 'Expense', report: const ExpenseReport(), metric: 'Total Expenses'),
    (
      name: 'Profit and loss',
      report: const ProfitLossReport(),
      metric: 'Total Expenses',
    ),
    (
      name: 'Cash flow',
      report: const CashFlowReport(),
      metric: 'Cash Paid Out',
    ),
  ]) {
    testWidgets(
      '${scenario.name} export follows Drift updates without reopening',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: scenario.report)),
        );
        await refresh(tester);
        expect(find.byType(ReportExcelButton), findsOneWidget);
        expect(summaryValue(export(tester), scenario.metric), 100);

        await tester.runAsync(() async {
          await (db.update(
            db.expenses,
          )..where((t) => t.id.equals('expense'))).write(
            const ExpensesCompanion(
              expenceAmount: Value(275.50),
              paymentAmount: Value(275.50),
            ),
          );
        });
        await refresh(tester);
        expect(summaryValue(export(tester), scenario.metric), 275.50);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        // Drift defers removal of a cancelled query stream to a zero timer.
        await tester.pump(const Duration(milliseconds: 1));
      },
    );
  }

  testWidgets('ledger export follows invoice and client edits', (tester) async {
    await tester.runAsync(seedClient);
    await mount(tester, const GeneralLedgerReport());
    try {
      expect(summaryValue(export(tester), 'Total Billed'), 100);
      await tester.runAsync(() async {
        await (db.update(db.invoices)..where((t) => t.id.equals('invoice')))
            .write(const InvoicesCompanion(grandTotal: Value(310.25)));
        await (db.update(db.clients)..where((t) => t.id.equals('client')))
            .write(const ClientsCompanion(name: Value('Updated Client')));
      });
      await refresh(tester);
      final table = export(tester);
      expect(summaryValue(table, 'Total Billed'), 310.25);
      expect(
        table.rows.firstWhere((r) => r.cell(0) == 'Client').cell(1),
        'Updated Client',
      );
      expect(tester.takeException(), isNull);
    } finally {
      await unmount(tester);
    }
  });

  testWidgets(
    'sales export follows invoice edits with the same selected clients',
    (tester) async {
      await tester.runAsync(seedClient);
      await mount(tester, const SaleAnalysisReport());
      try {
        expect(summaryValue(export(tester), 'Total Amount'), 100);
        await tester.runAsync(() async {
          await (db.update(db.invoices)..where((t) => t.id.equals('invoice')))
              .write(const InvoicesCompanion(grandTotal: Value(410.75)));
        });
        await refresh(tester);
        expect(summaryValue(export(tester), 'Total Amount'), 410.75);
        expect(tester.takeException(), isNull);
      } finally {
        await unmount(tester);
      }
    },
  );

  testWidgets('attendance export follows presence and employee edits', (
    tester,
  ) async {
    await tester.runAsync(seedEmployee);
    await mount(tester, const AttendanceReport());
    try {
      expect(summaryValue(export(tester), 'Present'), 0);
      await tester.runAsync(() async {
        await db
            .into(db.attendance)
            .insert(
              AttendanceCompanion.insert(
                id: 'attendance',
                employeeId: const Value('employee'),
                firmId: const Value('firm'),
                date: Value(date),
                startsAt: Value(date),
              ),
            );
        await (db.update(db.appUsers)..where((t) => t.id.equals('employee')))
            .write(const AppUsersCompanion(name: Value('Renamed Employee')));
      });
      await refresh(tester);
      final table = export(tester);
      expect(summaryValue(table, 'Present'), 1);
      expect(
        table.rows.firstWhere((r) => r.cell(0) == 'Employee').cell(1),
        'Renamed Employee',
      );
      expect(tester.takeException(), isNull);
    } finally {
      await unmount(tester);
    }
  });

  testWidgets('leave export follows approval and leave-type edits', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await seedEmployee();
      await db
          .into(db.leaveTypes)
          .insert(
            LeaveTypesCompanion.insert(
              id: 'type',
              leaveName: const Value('Annual Leave'),
              firmId: const Value('firm'),
            ),
          );
      await db
          .into(db.leaves)
          .insert(
            LeavesCompanion.insert(
              id: 'leave',
              appliedById: const Value('employee'),
              firmId: const Value('firm'),
              leaveTypeId: const Value('type'),
              status: const Value('Pending'),
              numberOfDays: const Value(1),
              fromDate: Value(date),
              uptoDate: Value(date),
            ),
          );
    });
    await mount(tester, const LeaveReport());
    try {
      expect(summaryValue(export(tester), 'Pending Days'), 1);
      await tester.runAsync(() async {
        await (db.update(db.leaves)..where((t) => t.id.equals('leave'))).write(
          const LeavesCompanion(
            status: Value('Approved'),
            numberOfDays: Value(0.5),
          ),
        );
        await (db.update(
          db.leaveTypes,
        )..where((t) => t.id.equals('type'))).write(
          const LeaveTypesCompanion(leaveName: Value('Updated Annual Leave')),
        );
      });
      await refresh(tester);
      final table = export(tester);
      expect(summaryValue(table, 'Approved Days'), 0.5);
      expect(summaryValue(table, 'Pending Days'), 0);
      expect(
        table.rows.any((r) => r.cells.contains('Updated Annual Leave')),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    } finally {
      await unmount(tester);
    }
  });
}
