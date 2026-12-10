import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxdart/rxdart.dart';
import 'package:uuid/uuid.dart';

import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/filter_chip_widget.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/globals.dart';
import '../../../../services/approval_service.dart';
import '../Common/expense_card.dart';
import '../Common/expense_detail.dart';
import '../Common/add_or_edit_expence.dart';
import '../Common/recurring_expense_card.dart';
import '../Common/recurring_expense_detail.dart';

class ExpencePhone extends StatefulWidget {
  const ExpencePhone({super.key});

  @override
  State<ExpencePhone> createState() => _ExpencePhoneState();
}

class _ExpencePhoneState extends State<ExpencePhone>
    with SingleTickerProviderStateMixin {
  final TextEditingController _searchController = TextEditingController();
  final BehaviorSubject<String> _searchSubject = BehaviorSubject<String>.seeded(
    '',
  );

  String _selectedPeriod = 'Recent';
  DateTime? _fromDate;
  DateTime? _toDate;
  bool _isAdmin = false;
  bool _canCreate = false;
  bool _canUpdate = false;
  bool _canDelete = false;
  String _selectedTab = 'All'; // 'All' | 'Recurring' | 'Unpaid'

  List<Expense> _expenses = [];
  List<RecurringExpenseHeader> _recurringHeaders = [];
  List<String> _pendingApprovalIds = [];
  List<String> _pendingRecurringHeaderIds = [];

  StreamSubscription? _expensesSub;
  StreamSubscription? _recurringHeadersSub;
  StreamSubscription? _permissionSub;
  StreamSubscription? _pendingApprovalsSub;
  StreamSubscription? _pendingRecurringApprovalsSub;

  late TabController _tabController;

  final List<String> _periodOptions = [
    'Recent',
    'This Month',
    'Previous Month',
    'Custom',
  ];

  @override
  void initState() {
    super.initState();
    _isAdmin =
        Globals.userDetails?.admin == true ||
        Globals.userDetails?.adminAdvocate == true ||
        Globals.userDetails?.designationId == null;
    _searchController.addListener(
      () => _searchSubject.add(_searchController.text),
    );

    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        final newTab = switch (_tabController.index) {
          0 => 'All',
          1 => 'Recurring',
          _ => 'Unpaid',
        };
        if (newTab != _selectedTab) {
          setState(() => _selectedTab = newTab);
        }
      }
    });

    _setupPermissionStream();
    _setupExpensesStream();
    _setupRecurringHeadersStream();
    _setupPendingApprovalsStream();
    _setupPendingRecurringApprovalsStream();
  }

  void _setupExpensesStream() {
    _expensesSub?.cancel();
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    final query = db.select(db.expenses)
      ..where((t) => t.rowDeleted.equals(false))
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]);
    if (firmId != null) query.where((t) => t.firmId.equals(firmId));

    _expensesSub = query.watch().listen((expenses) {
      if (!mounted) return;
      setState(() => _expenses = expenses);
    });
  }

  void _setupPermissionStream() {
    final user = Globals.userDetails;
    final isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;

    if (isAdmin) {
      setState(() {
        _canCreate = true;
        _canUpdate = true;
        _canDelete = true;
      });
      return;
    }

    _permissionSub?.cancel();
    _permissionSub = watchUserPermission('accounts_expenses').listen((perm) {
      if (mounted) {
        setState(() {
          _canCreate = perm.hasCanCreate;
          _canUpdate = perm.hasCanUpdate;
          _canDelete = perm.hasCanDelete;
        });
      }
    });
  }

  void _setupPendingApprovalsStream() {
    _pendingApprovalsSub?.cancel();
    _pendingApprovalsSub = ApprovalService.watchPendingApprovalIds('expenses')
        .listen((ids) {
          if (mounted) setState(() => _pendingApprovalIds = ids);
        });
  }

  void _setupPendingRecurringApprovalsStream() {
    _pendingRecurringApprovalsSub?.cancel();
    _pendingRecurringApprovalsSub =
        ApprovalService.watchPendingApprovalIds(
          'recurring_expense_header',
        ).listen((ids) {
          if (mounted) setState(() => _pendingRecurringHeaderIds = ids);
        });
  }

  void _setupRecurringHeadersStream() {
    _recurringHeadersSub?.cancel();
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    final query = db.select(db.recurringExpenseHeaders)
      ..where((t) => t.rowDeleted.equals(false))
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]);
    if (firmId != null) query.where((t) => t.firmId.equals(firmId));
    _recurringHeadersSub = query.watch().listen((headers) {
      if (mounted) setState(() => _recurringHeaders = headers);
    });
  }

  @override
  void dispose() {
    _expensesSub?.cancel();
    _recurringHeadersSub?.cancel();
    _permissionSub?.cancel();
    _pendingApprovalsSub?.cancel();
    _pendingRecurringApprovalsSub?.cancel();
    _searchController.dispose();
    _searchSubject.close();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool isFrom}) async {
    if (!isFrom && _fromDate == null) {
      ToastService.show('Please select From date first');
      return;
    }
    final now = DateTime.now();
    final initial = isFrom
        ? _fromDate ?? now
        : (_toDate != null && _toDate!.isAfter(_fromDate!))
        ? _toDate!
        : _fromDate!;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: isFrom ? DateTime(2020) : _fromDate!,
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() {
        if (isFrom) {
          _fromDate = picked;
          if (_toDate != null && _toDate!.isBefore(picked)) _toDate = picked;
        } else {
          _toDate = picked;
        }
      });
    }
  }

  String _formatDate(DateTime? date) {
    if (date == null) return 'Select';
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  List<Expense> _filterExpenses(List<Expense> expenses, {required String tab}) {
    final query = _searchSubject.value.toLowerCase();
    final now = DateTime.now();

    // Unpaid tab shows any expense that has not been fully paid.
    if (tab == 'Unpaid') {
      final unpaid = expenses
          .where((e) => (e.paymentAmount ?? 0) < (e.expenceAmount ?? 0))
          .toList();
      if (query.isEmpty) return unpaid;
      return unpaid.where((e) {
        final details = (e.expenceDetails ?? '').toLowerCase();
        final number = (e.expenceNumber ?? '').toLowerCase();
        return details.contains(query) || number.contains(query);
      }).toList();
    }

    List<Expense> periodFiltered;
    if (_selectedPeriod == 'Recent') {
      periodFiltered = expenses.take(20).toList();
    } else if (_selectedPeriod == 'This Month') {
      periodFiltered = expenses.where((e) {
        final d = e.date;
        return d != null && d.year == now.year && d.month == now.month;
      }).toList();
    } else if (_selectedPeriod == 'Previous Month') {
      final prev = DateTime(now.year, now.month - 1);
      periodFiltered = expenses.where((e) {
        final d = e.date;
        return d != null && d.year == prev.year && d.month == prev.month;
      }).toList();
    } else if (_selectedPeriod == 'Custom' &&
        _fromDate != null &&
        _toDate != null) {
      final from = DateTime(_fromDate!.year, _fromDate!.month, _fromDate!.day);
      final to = DateTime(
        _toDate!.year,
        _toDate!.month,
        _toDate!.day,
        23,
        59,
        59,
      );
      periodFiltered = expenses.where((e) {
        final d = e.date;
        return d != null && !d.isBefore(from) && !d.isAfter(to);
      }).toList();
    } else {
      periodFiltered = expenses;
    }

    if (query.isEmpty) return periodFiltered;

    return periodFiltered.where((e) {
      final details = (e.expenceDetails ?? '').toLowerCase();
      final number = (e.expenceNumber ?? '').toLowerCase();
      final type = (e.recurringExpenseHeaderId != null
          ? 'recurring'
          : 'normal');
      return details.contains(query) ||
          number.contains(query) ||
          type.contains(query);
    }).toList();
  }

  void _showAddOrEdit({Expense? expense, RecurringExpenseHeader? header}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final colorScheme = Theme.of(ctx).colorScheme;
        return Container(
          height: MediaQuery.of(ctx).size.height * 0.95,
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: AddOrEditExpence(
            expense: expense,
            recurringHeader: header,
            edit: expense != null || header != null,
            onCreated: () {
              Navigator.pop(ctx);
              setState(() {});
            },
          ),
        );
      },
    );
  }

  void _openDetails({Expense? expense, RecurringExpenseHeader? header}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final colorScheme = Theme.of(ctx).colorScheme;
        return Container(
          height: MediaQuery.of(ctx).size.height * 0.9,
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: header != null
              ? RecurringExpenseDetail(header: header)
              : ExpenseDetail(
                  expense: expense!,
                  isPendingApproval: _pendingApprovalIds.contains(expense.id),
                ),
        );
      },
    );
  }

  Future<void> _handleDelete(Expense expense) async {
    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Expense',
      message:
          'Are you sure you want to delete "${expense.expenceDetails ?? expense.expenceNumber ?? 'this expense'}"? This action cannot be undone.',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {},
    );

    if (confirmed != true || !mounted) return;

    final permission = await userPermission('accounts_expenses');
    final user = Globals.userDetails;
    final isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;
    if (!mounted) return;

    if (isAdmin ||
        (permission.hasCanDelete && !permission.hasDeleteNeedsApproval)) {
      await LocalToCloud.syncData(
        context: context,
        ops: [
          SyncOp(
            tableName: 'expenses',
            type: SyncType.delete,
            description:
                'Deleted expense: ${expense.expenceDetails ?? expense.expenceNumber}',
            data: {'id': expense.id},
          ),
        ],
        popOnSuccess: false,
      );
      if (mounted) {
        ToastService.show('Expense deleted successfully');
      }
    } else if (permission.hasCanDelete && permission.hasDeleteNeedsApproval) {
      await _sendDeleteApproval(
        tableName: 'expenses',
        rowId: expense.id,
        description:
            'Expense Delete Request: ${expense.expenceDetails ?? expense.expenceNumber ?? ''}',
        oldData: {
          'id': expense.id,
          'firm_id': expense.firmId,
          'expence_details': expense.expenceDetails,
          'expence_amount': expense.expenceAmount,
          'expence_number': expense.expenceNumber,
          'date': expense.date?.toIso8601String(),
          'purchase_type': expense.purchaseType,
          'recurring_expense_header_id': expense.recurringExpenseHeaderId,
          'payment_amount': expense.paymentAmount,
          'transaction_type': expense.transactionType,
          'transaction_id': expense.transactionId,
          'upi_app': expense.upiApp,
          'expence_file_url': expense.expenceFileUrl,
        },
        user: user,
      );
    }
  }

  Future<void> _handleDeleteRecurring(RecurringExpenseHeader header) async {
    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Recurring Expense',
      message:
          'Are you sure you want to delete "${header.recuringName ?? 'this recurring expense'}"? This action cannot be undone.',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {},
    );

    if (confirmed != true || !mounted) return;

    final permission = await userPermission('accounts_expenses');
    final user = Globals.userDetails;
    final isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;
    if (!mounted) return;

    if (isAdmin ||
        (permission.hasCanDelete && !permission.hasDeleteNeedsApproval)) {
      await LocalToCloud.syncData(
        context: context,
        ops: [
          SyncOp(
            tableName: 'recurring_expense_header',
            type: SyncType.delete,
            description: 'Deleted recurring expense: ${header.recuringName}',
            data: {'id': header.id},
          ),
        ],
        popOnSuccess: false,
      );
      if (mounted) {
        ToastService.show('Recurring expense deleted successfully');
      }
    } else if (permission.hasCanDelete && permission.hasDeleteNeedsApproval) {
      await _sendDeleteApproval(
        tableName: 'recurring_expense_header',
        rowId: header.id,
        description:
            'Recurring Expense Delete Request: ${header.recuringName ?? ''}',
        oldData: {
          'id': header.id,
          'firm_id': header.firmId,
          'recuring_name': header.recuringName,
          'recurring_type': header.recurringType,
          'recuring_amount': header.recuringAmount,
          'recuring_expence_renew_day_of_month':
              header.recuringExpenceRenewDayOfMonth,
          'recuring_expence_renew_day_of_week':
              header.recuringExpenceRenewDayOfWeek,
          'recuring_expence_stop_date': header.recuringExpenceStopDate
              ?.toIso8601String(),
          'recuring_expence_details': header.recuringExpenceDetails,
          'transaction_type': header.transactionType,
          'upi_app': header.upiApp,
          'file_upload_url': header.fileUploadUrl,
        },
        user: user,
      );
    }
  }

  Future<void> _sendDeleteApproval({
    required String tableName,
    required String rowId,
    required String description,
    required Map<String, dynamic> oldData,
    required dynamic user,
  }) async {
    final firmId = Globals.firmDetails?.id ?? '';
    final ops = [
      SyncOp(
        tableName: 'global_approval',
        type: SyncType.insert,
        description: 'Sent $description for approval',
        data: {
          'id': const Uuid().v4(),
          'description': description,
          'approval_type': 'Delete',
          'status': 'Pending',
          'action_by': user!.id,
          'firm_id': firmId,
          'table_name': tableName,
          'update_or_delete_row_id': rowId,
          'old_data': jsonEncode(oldData),
        },
      ),
    ];
    final recipientIds = await getApprovalRecipients('accounts_expenses');
    if (recipientIds.isNotEmpty) {
      ops.add(
        SyncOp(
          tableName: 'notifications',
          type: SyncType.insert,
          description: 'Approval notification',
          data: {
            'id': const Uuid().v4(),
            'title': description,
            'text':
                'A request for "$description" has been submitted by ${user.name ?? 'Employee'}.',
            'route_page': 'notifications',
            'send_to': jsonEncode(recipientIds),
          },
        ),
      );
    }
    if (mounted) {
      await LocalToCloud.syncData(
        context: context,
        ops: ops,
        onPop: () => ToastService.show('Delete request sent for approval'),
        popOnSuccess: false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Expenses',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      body: GestureDetector(
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        behavior: HitTestBehavior.opaque,
        child: Column(
          children: [
            // Tab bar (All, Recurring, Unpaid)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: TabBar(
                controller: _tabController,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                dividerColor: Colors.transparent,
                overlayColor: WidgetStateProperty.all(Colors.transparent),
                labelColor: colorScheme.primary,
                unselectedLabelColor: colorScheme.onSurface.withValues(
                  alpha: 0.6,
                ),
                indicatorColor: colorScheme.primary,
                tabs: [
                  const Tab(text: 'All'),
                  const Tab(text: 'Recurring'),
                  Tab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Unpaid'),
                        if (_expenses
                            .where(
                              (e) =>
                                  (e.paymentAmount ?? 0) < (e.expenceAmount ?? 0),
                            )
                            .isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Container(
                            constraints: const BoxConstraints(
                              minWidth: 18,
                              minHeight: 18,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: const BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '${_expenses.where((e) => (e.paymentAmount ?? 0) < (e.expenceAmount ?? 0)).length}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // List
            Expanded(
              child: Stack(
                children: [
                  TabBarView(
                    controller: _tabController,
                    children: [
                      _buildExpenseList(
                        tab: 'All',
                        colorScheme: colorScheme,
                        textTheme: textTheme,
                      ),
                      _buildExpenseList(
                        tab: 'Recurring',
                        colorScheme: colorScheme,
                        textTheme: textTheme,
                      ),
                      _buildExpenseList(
                        tab: 'Unpaid',
                        colorScheme: colorScheme,
                        textTheme: textTheme,
                      ),
                    ],
                  ),
                  if (_selectedPeriod == 'Recent' && _selectedTab == 'All')
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Container(
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: colorScheme.surface,
                          border: Border(
                            top: BorderSide(
                              color: colorScheme.outline.withValues(alpha: 0.4),
                            ),
                          ),
                        ),
                        padding: EdgeInsets.only(
                          top: 10,
                          bottom: 10 + MediaQuery.of(context).padding.bottom,
                        ),
                        child: Text(
                          'Showing recent 20 expenses.',
                          textAlign: TextAlign.center,
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(
                              alpha: 0.45,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: MediaQuery.of(context).viewInsets.bottom > 0
          ? null
          : (_isAdmin || _canCreate)
          ? Padding(
              padding: EdgeInsets.only(
                bottom: 12 + MediaQuery.of(context).padding.bottom,
              ),
              child: FloatingActionButton.extended(
                onPressed: () {
                  if (!Globals.checkInternetWithToast()) return;
                  FocusManager.instance.primaryFocus?.unfocus();
                  _showAddOrEdit();
                },
                backgroundColor: colorScheme.primary,
                foregroundColor: colorScheme.onPrimary,
                icon: const Icon(Icons.add),
                label: const Text('New Expense'),
              ),
            )
          : null,
    );
  }

  Widget _buildExpenseList({
    required String tab,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
  }) {
    if (tab == 'Recurring') {
      return Builder(
        builder: (context) {
          final query = _searchSubject.value.toLowerCase();
          final filtered = _recurringHeaders.where((h) {
            if (query.isEmpty) return true;
            return (h.recuringName ?? '').toLowerCase().contains(query);
          }).toList();

          return CustomScrollView(
            slivers: [
              _buildExpenseListHeader(
                tab: tab,
                colorScheme: colorScheme,
                textTheme: textTheme,
              ),
              if (filtered.isEmpty)
                _buildEmptyState(
                  icon: Icons.repeat_rounded,
                  message: 'No recurring expenses found',
                  colorScheme: colorScheme,
                  textTheme: textTheme,
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    8,
                    16,
                    130 + MediaQuery.of(context).padding.bottom,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final header = filtered[index];
                      return RecurringExpenseCard(
                        key: ValueKey(header.id),
                        id: header.id,
                        recuringName: header.recuringName,
                        renewDayOfMonth: header.recuringExpenceRenewDayOfMonth,
                        stopDate: header.recuringExpenceStopDate,
                        expenceAmount: header.recuringAmount,
                        recurringType: header.recurringType,
                        renewDayOfWeek: header.recuringExpenceRenewDayOfWeek,
                        transactionType: header.transactionType,
                upiApp: header.upiApp,
                        isSelected: false,
                        isPendingApproval: _pendingRecurringHeaderIds.contains(
                          header.id,
                        ),
                        showEdit: _isAdmin || _canUpdate,
                        showDelete: _isAdmin || _canDelete,
                        onTap: () => _openDetails(header: header),
                        onEdit: () {
                          if (!Globals.checkInternetWithToast()) return;
                          _showAddOrEdit(header: header);
                        },
                        onDelete: () {
                          if (!Globals.checkInternetWithToast()) return;
                          _handleDeleteRecurring(header);
                        },
                      );
                    }, childCount: filtered.length),
                  ),
                ),
            ],
          );
        },
      );
    }

    // 'All' or 'Unpaid' — both use the ExpenseCard list.
    final source = _expenses;
    return Builder(
      builder: (context) {
        final filtered = _filterExpenses(source, tab: tab);
        final emptyIcon = tab == 'Unpaid'
            ? Icons.payments_outlined
            : Icons.money_off_rounded;
        final emptyText = tab == 'Unpaid'
            ? 'No unpaid expenses found'
            : 'No expenses found';

        return CustomScrollView(
          slivers: [
            _buildExpenseListHeader(
              tab: tab,
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),
            if (filtered.isEmpty)
              _buildEmptyState(
                icon: emptyIcon,
                message: emptyText,
                colorScheme: colorScheme,
                textTheme: textTheme,
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  8,
                  16,
                  130 + MediaQuery.of(context).padding.bottom,
                ),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final expense = filtered[index];
                    final isRecurring =
                        expense.recurringExpenseHeaderId != null;
                    // For recurring expenses, the global_approval row references
                    // recurring_expense_header.id, not the expense's own id.
                    final isPending = isRecurring
                        ? _pendingRecurringHeaderIds.contains(
                            expense.recurringExpenseHeaderId,
                          )
                        : _pendingApprovalIds.contains(expense.id);
                    return ExpenseCard(
                      key: ValueKey(expense.id),
                      id: expense.id,
                      expenceNumber: expense.expenceNumber,
                      expenceDetails: expense.expenceDetails,
                      expenceAmount: expense.expenceAmount,
                      paymentAmount: expense.paymentAmount,
                      date: expense.date,
                      expenceType: null,
                      purchaseType: expense.purchaseType,
                      transactionType: expense.transactionType,
                      upiApp: expense.upiApp,
                      recurringExpense: isRecurring,
                      isSelected: false,
                      isPendingApproval: isPending,
                      showEdit: _isAdmin || _canUpdate,
                      showDelete: _isAdmin || _canDelete,
                      onTap: () {
                        if (isRecurring) {
                          final header = _recurringHeaders
                              .where(
                                (h) => h.id == expense.recurringExpenseHeaderId,
                              )
                              .firstOrNull;
                          if (header != null) {
                            _openDetails(header: header);
                            return;
                          }
                        }
                        _openDetails(expense: expense);
                      },
                      onEdit: () {
                        if (!Globals.checkInternetWithToast()) return;
                        if (isRecurring) {
                          final header = _recurringHeaders
                              .where(
                                (h) => h.id == expense.recurringExpenseHeaderId,
                              )
                              .firstOrNull;
                          if (header != null) _showAddOrEdit(header: header);
                        } else {
                          _showAddOrEdit(expense: expense);
                        }
                      },
                      onDelete: () {
                        if (!Globals.checkInternetWithToast()) return;
                        if (isRecurring) {
                          final header = _recurringHeaders
                              .where(
                                (h) => h.id == expense.recurringExpenseHeaderId,
                              )
                              .firstOrNull;
                          if (header == null) {
                            ToastService.show('Recurring header not found');
                            return;
                          }
                          _handleDeleteRecurring(header);
                        } else {
                          _handleDelete(expense);
                        }
                      },
                    );
                  }, childCount: filtered.length),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildExpenseListHeader({
    required String tab,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
  }) {
    return SliverToBoxAdapter(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: CustomTextField(
              controller: _searchController,
              hintText: 'Search expenses...',
              showLeadingIcon: true,
              leadingIcon: CupertinoIcons.search,
              fillColor: colorScheme.primary.withValues(alpha: 0.05),
              onChanged: (_) => setState(() {}),
            ),
          ),
          if (tab == 'All') ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: _periodOptions
                    .map(
                      (period) => Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: FilterChipWidget(
                          label: period,
                          isSelected: _selectedPeriod == period,
                          onTap: () => setState(() {
                            _selectedPeriod = period;
                            if (period != 'Custom') {
                              _fromDate = null;
                              _toDate = null;
                            }
                          }),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ),
            const SizedBox(height: 10),
            if (_selectedPeriod == 'Custom') ...[
              
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.outline.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _dateField(
                          label: 'From',
                          value: _formatDate(_fromDate),
                          onTap: () => _pickDate(isFrom: true),
                          colorScheme: colorScheme,
                          textTheme: textTheme,
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 20,
                        margin: const EdgeInsets.symmetric(horizontal: 12),
                        color: colorScheme.outline.withValues(alpha: 0.5),
                      ),
                      Expanded(
                        child: _dateField(
                          label: 'To',
                          value: _formatDate(_toDate),
                          onTap: () => _pickDate(isFrom: false),
                          colorScheme: colorScheme,
                          textTheme: textTheme,
                          enabled: _fromDate != null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 4),
            ],
          ],
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String message,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
  }) {
    return SliverFillRemaining(
      hasScrollBody: false,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 48,
              color: colorScheme.primary.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 16),
            Text(
              message,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.primary.withValues(alpha: 0.3),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dateField({
    required String label,
    required String value,
    required VoidCallback onTap,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    bool enabled = true,
  }) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.calendar_today_rounded,
            size: 14,
            color: enabled
                ? colorScheme.primary
                : colorScheme.onSurface.withValues(alpha: 0.3),
          ),
          const SizedBox(width: 6),
          Text(
            '$label: ',
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurface.withValues(
                alpha: enabled ? 0.5 : 0.3,
              ),
            ),
          ),
          Text(
            value,
            style: textTheme.bodySmall?.copyWith(
              color: enabled
                  ? colorScheme.onSurface
                  : colorScheme.onSurface.withValues(alpha: 0.3),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
