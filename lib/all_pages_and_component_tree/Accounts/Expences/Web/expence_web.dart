import 'dart:async';
import 'dart:convert';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxdart/rxdart.dart';
import 'package:uuid/uuid.dart';

import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/Components/logs_view.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/home_tab_request.dart';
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

class ExpenceWeb extends StatefulWidget {
  const ExpenceWeb({super.key});

  @override
  State<ExpenceWeb> createState() => _ExpenceWebState();
}

class _ExpenceWebState extends State<ExpenceWeb> {
  final TextEditingController _searchController = TextEditingController();
  late FocusNode _searchFocusNode;
  final BehaviorSubject<String> _searchSubject = BehaviorSubject<String>.seeded(
    '',
  );

  String _selectedPeriod = 'Recent';
  DateTime? _fromDate;
  DateTime? _toDate;
  String? _selectedExpenseId;
  String? _selectedRecurringId;
  bool _isAdmin = false;
  bool _canCreate = false;
  bool _canUpdate = false;
  bool _canDelete = false;
  String _selectedTab = 'All'; // 'All' | 'Normal' | 'Recurring' | 'Unpaid'

  List<Expense> _expenses = [];
  List<RecurringExpenseHeader> _recurringHeaders = [];
  List<String> _pendingApprovalIds = [];
  List<String> _pendingRecurringHeaderIds = [];

  StreamSubscription? _expensesSub;
  StreamSubscription? _recurringHeadersSub;
  StreamSubscription? _permissionSub;
  StreamSubscription? _pendingApprovalsSub;
  StreamSubscription? _pendingRecurringApprovalsSub;

  final List<String> _periodOptions = [
    'Recent',
    'This Month',
    'Previous Month',
    'Custom',
  ];

  @override
  void initState() {
    super.initState();
    _isAdmin = Globals.userDetails?.admin == true;
    _searchFocusNode = FocusNode();
    _searchController.addListener(
      () => _searchSubject.add(_searchController.text),
    );

    _setupPermissionStream();
    _setupExpensesStream();
    _setupRecurringHeadersStream();
    _setupPendingApprovalsStream();
    _setupPendingRecurringApprovalsStream();

    selectedTabId.addListener(_handleTabChange);
    SectionFocusRequest.pending.addListener(_onFocusRequest);
    // Global search may have asked for an expense before this page was built.
    _onFocusRequest();

    if (selectedTabId.value == 'accounts_expenses') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Future.delayed(const Duration(milliseconds: 150), () {
            if (mounted && selectedTabId.value == 'accounts_expenses') {
              FocusScope.of(context).requestFocus(_searchFocusNode);
            }
          });
        }
      });
    }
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
      setState(() {
        _expenses = expenses;

        // If the currently selected expense has been deleted, clear the
        // selection so the details panel falls back to its empty state.
        // Do NOT auto-pick a replacement — the user should explicitly
        // choose an expense.
        if (_selectedExpenseId != null &&
            !expenses.any((e) => e.id == _selectedExpenseId)) {
          _selectedExpenseId = null;
        }

        // Auto-select the first expense on initial load so the details
        // panel is not empty when the page opens.
        if (_selectedExpenseId == null && expenses.isNotEmpty) {
          _selectedExpenseId = expenses.first.id;
        }
      });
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

  void _handleTabChange() {
    if (selectedTabId.value == 'accounts_expenses' && mounted) {
      Future.delayed(const Duration(milliseconds: 150), () {
        if (mounted && selectedTabId.value == 'accounts_expenses') {
          FocusScope.of(context).requestFocus(_searchFocusNode);
        }
      });
    }
  }

  @override
  void dispose() {
    _expensesSub?.cancel();
    _recurringHeadersSub?.cancel();
    _permissionSub?.cancel();
    _pendingApprovalsSub?.cancel();
    _pendingRecurringApprovalsSub?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _searchSubject.close();
    selectedTabId.removeListener(_handleTabChange);
    SectionFocusRequest.pending.removeListener(_onFocusRequest);
    super.dispose();
  }

  void _onFocusRequest() {
    if (!mounted) return;
    final request = SectionFocusRequest.take('accounts_expenses');
    if (request != null) _focusExpense(request.targetId);
  }

  /// Opens [expenseId] (picked in global search): selects it under "All" and
  /// narrows the list to its number. "Recent" only lists the newest 20, so
  /// an older expense switches the period to its own day.
  Future<void> _focusExpense(String expenseId) async {
    var expense = _expenses.where((e) => e.id == expenseId).firstOrNull;
    if (expense == null) {
      final db = AppDatabase.instance;
      expense =
          await (db.select(db.expenses)..where(
                (t) => t.id.equals(expenseId) & t.rowDeleted.equals(false),
              ))
              .getSingleOrNull();
    }
    if (!mounted || expense == null) return;

    final isRecent = _expenses.take(20).any((e) => e.id == expenseId);
    final number = (expense.expenceNumber ?? '').trim();
    final date = expense.date;
    _searchController.text = number;
    _searchSubject.add(number);
    setState(() {
      _selectedTab = 'All';
      if (!isRecent && date != null) {
        _selectedPeriod = 'Custom';
        _fromDate = DateTime(date.year, date.month, date.day);
        _toDate = _fromDate;
      } else if (!isRecent) {
        _selectedPeriod = 'Recent';
      }
      _selectedExpenseId = expenseId;
    });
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
    if (date == null) return 'Select Date';
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  List<Expense> _filterExpenses(List<Expense> expenses) {
    final query = _searchSubject.value.toLowerCase();
    final now = DateTime.now();

    // Unpaid tab shows any expense that has not been fully paid (i.e.
    // `paymentAmount` is less than `expenceAmount`). This includes both
    // zero-paid and partially-paid rows.
    if (_selectedTab == 'Unpaid') {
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

  void _showAddOrEdit({Expense? expense}) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: expense == null ? 'Add Expense' : 'Edit Expense',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 500,
              height: double.infinity,
              child: AddOrEditExpence(
                expense: expense,
                edit: expense != null,
                onCreated: () {
                  Navigator.pop(context);
                  setState(() {});
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _searchFocusNode.requestFocus();
                  });
                },
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position:
              Tween<Offset>(
                begin: const Offset(1.0, 0.0),
                end: Offset.zero,
              ).animate(
                CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeInOutCubic,
                ),
              ),
          child: child,
        );
      },
    ).then((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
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
        setState(() => _selectedExpenseId = null);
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
        setState(() => _selectedRecurringId = null);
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

  void _showEditRecurring(RecurringExpenseHeader header) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Edit Recurring Expense',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 500,
              height: double.infinity,
              child: AddOrEditExpence(
                recurringHeader: header,
                edit: true,
                onCreated: () {
                  Navigator.pop(context);
                  setState(() {});
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _searchFocusNode.requestFocus();
                  });
                },
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOut)),
          child: child,
        );
      },
    ).then((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
  }

  void _handleViewLogs(Expense expense) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'View Logs',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 500,
              height: double.infinity,
              child: LogsView(
                title:
                    expense.expenceDetails ??
                    expense.expenceNumber ??
                    'Expense',
                rowId: expense.id,
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position:
              Tween<Offset>(
                begin: const Offset(1.0, 0.0),
                end: Offset.zero,
              ).animate(
                CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeInOutCubic,
                ),
              ),
          child: child,
        );
      },
    ).then((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.money_off_rounded,
                    size: 28,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Expenses',
                    style: textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurface,
                      letterSpacing: -0.5,
                    ),
                  ),
                ],
              ),
              if (_isAdmin || _canCreate)
                ElevatedButton.icon(
                  onPressed: () {
                    if (!Globals.checkInternetWithToast()) return;
                    _showAddOrEdit();
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.add, size: 20),
                  label: const Text(
                    'New Expense',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),

          // Split layout
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Left: List
                Expanded(
                  flex: 1,
                  child: DefaultTabController(
                    length: 3,
                    child: Container(
                      decoration: BoxDecoration(
                        color: colorScheme.outline.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: colorScheme.outline.withValues(alpha: 0.8),
                        ),
                      ),
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(
                              top: 8,
                              left: 16,
                              right: 16,
                            ),
                            child: TabBar(
                              isScrollable: true,
                              tabAlignment: TabAlignment.start,
                              dividerColor: Colors.transparent,
                              overlayColor: WidgetStateProperty.all(
                                Colors.transparent,
                              ),
                              labelColor: colorScheme.primary,
                              unselectedLabelColor: colorScheme.onSurface
                                  .withValues(alpha: 0.6),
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
                                                (e.paymentAmount ?? 0) <
                                                (e.expenceAmount ?? 0),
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
                              onTap: (index) {
                                final newTab = switch (index) {
                                  0 => 'All',
                                  1 => 'Recurring',
                                  _ => 'Unpaid',
                                };
                                setState(() {
                                  _selectedTab = newTab;
                                  // On tab change, default the details panel
                                  // to the first row of the new tab. If the
                                  // list is empty, leave selection null so
                                  // the details panel shows its empty state.
                                  if (newTab == 'Recurring') {
                                    final filtered =
                                        _searchSubject.value
                                            .toLowerCase()
                                            .isEmpty
                                        ? _recurringHeaders
                                        : _recurringHeaders
                                              .where(
                                                (h) => (h.recuringName ?? '')
                                                    .toLowerCase()
                                                    .contains(
                                                      _searchSubject.value
                                                          .toLowerCase(),
                                                    ),
                                              )
                                              .toList();
                                    _selectedRecurringId = filtered.isEmpty
                                        ? null
                                        : filtered.first.id;
                                    _selectedExpenseId = null;
                                  } else {
                                    final filtered = _filterExpenses(_expenses);
                                    _selectedExpenseId = filtered.isEmpty
                                        ? null
                                        : filtered.first.id;
                                    _selectedRecurringId = null;
                                  }
                                });
                              },
                            ),
                          ),
                          // Search + Filter
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              children: [
                                Expanded(
                                  child: CustomTextField(
                                    controller: _searchController,
                                    focusNode: _searchFocusNode,
                                    autofocus: true,
                                    hintText: 'Search expenses...',
                                    showLeadingIcon: true,
                                    leadingIcon: CupertinoIcons.search,
                                    fillColor: colorScheme.primary.withValues(
                                      alpha: 0.05,
                                    ),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ),
                                if (_selectedTab == 'All') ...[
                                  const SizedBox(width: 12),
                                  SizedBox(
                                    width: 160,
                                    child: CustomDropdown<String>(
                                      value: _selectedPeriod,
                                      hintText: 'Period',
                                      items: _periodOptions
                                          .map(
                                            (e) => DropdownMenuItem(
                                              value: e,
                                              child: Text(e),
                                            ),
                                          )
                                          .toList(),
                                      onChanged: (val) {
                                        if (val != null) {
                                          setState(() {
                                            _selectedPeriod = val;
                                            _fromDate = null;
                                            _toDate = null;
                                          });
                                        }
                                      },
                                    ),
                                  ),
                                  if (_selectedPeriod == 'Custom') ...[
                                    const SizedBox(width: 12),
                                    Container(
                                      height: !AppBreakpoints.isCompact(context)
                                          ? 35
                                          : 40,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colorScheme.outline.withValues(
                                          alpha: 0.5,
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _buildDatePickerField(
                                            label: 'From : ',
                                            value: _formatDate(_fromDate),
                                            icon: Icons.calendar_today_rounded,
                                            onTap: () =>
                                                _pickDate(isFrom: true),
                                            colorScheme: colorScheme,
                                            textTheme: textTheme,
                                          ),
                                          Container(
                                            width: 1.5,
                                            height: 20,
                                            margin: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                            ),
                                            color: colorScheme.outline,
                                          ),
                                          _buildDatePickerField(
                                            label: 'To : ',
                                            value: _formatDate(_toDate),
                                            icon: Icons.event_rounded,
                                            onTap: () =>
                                                _pickDate(isFrom: false),
                                            colorScheme: colorScheme,
                                            textTheme: textTheme,
                                            enabled: _fromDate != null,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ], // if Custom
                                ], // if Normal
                              ],
                            ),
                          ),

                          // List
                          Expanded(
                            child: _buildExpenseList(
                              tab: _selectedTab,
                              colorScheme: colorScheme,
                              textTheme: textTheme,
                            ),
                          ),
                          if (_selectedPeriod == 'Recent' &&
                              _selectedTab == 'All')
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              decoration: BoxDecoration(
                                border: Border(
                                  top: BorderSide(
                                    color: colorScheme.outline.withValues(
                                      alpha: 0.4,
                                    ),
                                  ),
                                ),
                              ),
                              child: Text(
                                'Showing recent 20 expenses. To view all, change the filter.',
                                textAlign: TextAlign.center,
                                style: textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurface.withValues(
                                    alpha: 0.45,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 24),

                // Right: Detail
                Expanded(
                  flex: 1,
                  child: Container(
                    decoration: BoxDecoration(
                      color: colorScheme.outline.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: colorScheme.outline.withValues(alpha: 0.8),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Detail header
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.receipt_outlined,
                                color: colorScheme.primary,
                                size: 20,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                'Expense Details',
                                style: textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (_selectedExpenseId != null &&
                                  _selectedTab != 'Recurring' &&
                                  (_isAdmin)) ...[
                                const Spacer(),
                                IconButton(
                                  onPressed: () {
                                    final expense = _expenses.firstWhere(
                                      (e) => e.id == _selectedExpenseId,
                                      orElse: () => _expenses.first,
                                    );
                                    _handleViewLogs(expense);
                                  },
                                  icon: const Icon(
                                    Icons.history_outlined,
                                    size: 20,
                                  ),
                                  tooltip: 'View Logs',
                                  style: IconButton.styleFrom(
                                    foregroundColor:
                                        colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),

                        // Detail content
                        Expanded(
                          child:
                              (_selectedTab == 'Recurring'
                                      ? _selectedRecurringId
                                      : _selectedExpenseId) ==
                                  null
                              ? Center(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.ads_click_outlined,
                                        size: 48,
                                        color: colorScheme.primary.withValues(
                                          alpha: 0.3,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        'No expense selected',
                                        style: textTheme.bodyLarge?.copyWith(
                                          color: colorScheme.primary.withValues(
                                            alpha: 0.3,
                                          ),
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : Builder(
                                  builder: (context) {
                                    if (_selectedTab == 'Recurring') {
                                      final header = _recurringHeaders
                                          .where(
                                            (h) => h.id == _selectedRecurringId,
                                          )
                                          .firstOrNull;
                                      if (header == null) {
                                        return const Center(
                                          child: Text(
                                            'Recurring expense not found',
                                          ),
                                        );
                                      }
                                      return RecurringExpenseDetail(
                                        header: header,
                                      );
                                    } else {
                                      // 'All' or 'Normal'
                                      final expense = _expenses
                                          .where(
                                            (e) => e.id == _selectedExpenseId,
                                          )
                                          .firstOrNull;
                                      if (expense == null) {
                                        return const Center(
                                          child: Text('Expense not found'),
                                        );
                                      }
                                      // If linked to a recurring header, show header detail
                                      if (expense.recurringExpenseHeaderId !=
                                          null) {
                                        final header = _recurringHeaders
                                            .where(
                                              (h) =>
                                                  h.id ==
                                                  expense
                                                      .recurringExpenseHeaderId,
                                            )
                                            .firstOrNull;
                                        if (header != null) {
                                          return RecurringExpenseDetail(
                                            header: header,
                                          );
                                        }
                                      }
                                      return ExpenseDetail(
                                        expense: expense,
                                        isPendingApproval: _pendingApprovalIds
                                            .contains(expense.id),
                                      );
                                    }
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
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

          if (filtered.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.repeat_rounded,
                    size: 48,
                    color: colorScheme.primary.withValues(alpha: 0.3),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'No recurring expenses found',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.primary.withValues(alpha: 0.3),
                    ),
                  ),
                ],
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.only(left: 16, right: 16, bottom: 16),
            itemCount: filtered.length,
            itemBuilder: (context, index) {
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
                isSelected: _selectedRecurringId == header.id,
                isPendingApproval: _pendingRecurringHeaderIds.contains(
                  header.id,
                ),
                showEdit: _isAdmin || _canUpdate,
                showDelete: _isAdmin || _canDelete,
                onTap: () => setState(() => _selectedRecurringId = header.id),
                onEdit: () {
                  if (!Globals.checkInternetWithToast()) return;
                  setState(() => _selectedRecurringId = header.id);
                  _showEditRecurring(header);
                },
                onDelete: () {
                  if (!Globals.checkInternetWithToast()) return;
                  setState(() => _selectedRecurringId = header.id);
                  _handleDeleteRecurring(header);
                },
              );
            },
          );
        },
      );
    }

    // 'All' or 'Unpaid' — both use the ExpenseCard list.
    final source = _expenses;
    return Builder(
      builder: (context) {
        final filtered = _filterExpenses(source);

        if (filtered.isEmpty) {
          final emptyIcon = tab == 'Unpaid'
              ? Icons.payments_outlined
              : Icons.money_off_rounded;
          final emptyText = tab == 'Unpaid'
              ? 'No unpaid expenses found'
              : 'No expenses found';
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  emptyIcon,
                  size: 48,
                  color: colorScheme.primary.withValues(alpha: 0.3),
                ),
                const SizedBox(height: 16),
                Text(
                  emptyText,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.primary.withValues(alpha: 0.3),
                  ),
                ),
              ],
            ),
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.only(left: 16, right: 16, bottom: 16),
          itemCount: filtered.length,
          itemBuilder: (context, index) {
            final expense = filtered[index];
            final isRecurring = expense.recurringExpenseHeaderId != null;
            // For recurring expenses, the global_approval row
            // references recurring_expense_header.id, not the
            // expense's own id.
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
              isSelected: _selectedExpenseId == expense.id,
              isPendingApproval: isPending,
              showEdit: _isAdmin || _canUpdate,
              showDelete: _isAdmin || _canDelete,
              onTap: () => setState(() => _selectedExpenseId = expense.id),
              onEdit: () {
                if (!Globals.checkInternetWithToast()) return;
                setState(() => _selectedExpenseId = expense.id);
                if (isRecurring) {
                  final header = _recurringHeaders
                      .where((h) => h.id == expense.recurringExpenseHeaderId)
                      .firstOrNull;
                  if (header != null) _showEditRecurring(header);
                } else {
                  _showAddOrEdit(expense: expense);
                }
              },
              onDelete: () {
                if (!Globals.checkInternetWithToast()) return;
                if (isRecurring) {
                  final header = _recurringHeaders
                      .where((h) => h.id == expense.recurringExpenseHeaderId)
                      .firstOrNull;
                  if (header == null) {
                    ToastService.show('Recurring header not found');
                    return;
                  }
                  setState(() {
                    _selectedExpenseId = expense.id;
                    _selectedRecurringId = header.id;
                  });
                  _handleDeleteRecurring(header);
                } else {
                  setState(() => _selectedExpenseId = expense.id);
                  _handleDelete(expense);
                }
              },
            );
          },
        );
      },
    );
  }

  Widget _buildDatePickerField({
    required String label,
    required String value,
    required IconData icon,
    required VoidCallback onTap,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    bool enabled = true,
  }) {
    final isPlaceholder = value == 'Select Date';
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: enabled
                  ? colorScheme.primary
                  : colorScheme.onSurface.withValues(alpha: 0.3),
            ),
            const SizedBox(width: 10),
            Text(
              label,
              style: TextStyle(
                fontSize: 14,
                color: colorScheme.onSurface.withValues(
                  alpha: enabled ? 0.5 : 0.3,
                ),
                fontWeight: FontWeight.w400,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                color: enabled
                    ? (isPlaceholder
                          ? colorScheme.onSurface.withValues(alpha: 0.5)
                          : colorScheme.onSurface)
                    : colorScheme.onSurface.withValues(alpha: 0.3),
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
