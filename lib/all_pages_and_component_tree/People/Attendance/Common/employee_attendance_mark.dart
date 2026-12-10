import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shimmer/shimmer.dart';
import 'package:uuid/uuid.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/functions/ist_time.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../services/globals.dart';
import '../../../../services/map_service.dart';
import '../../../../services/user_service.dart';
import '../../../../services/designation_service.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../database/database.dart';
import '../../../../services/attendance_service.dart';

enum _AttendanceMode { checkIn, checkOut, viewOnly }

/// Opens the employee self-service attendance mark sheet.
void showEmployeeAttendanceMark(BuildContext context, {bool fromQr = false}) {
  final isDesktop = !AppBreakpoints.isCompact(context);
  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Mark Attendance',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, a, b) => Align(
      alignment: isDesktop ? Alignment.centerRight : Alignment.bottomCenter,
      child: EmployeeAttendanceMark(fromQr: fromQr),
    ),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: isDesktop ? const Offset(1, 0) : const Offset(0, 1),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}

class EmployeeAttendanceMark extends StatefulWidget {
  final bool fromQr;
  const EmployeeAttendanceMark({super.key, this.fromQr = false});

  @override
  State<EmployeeAttendanceMark> createState() => _EmployeeAttendanceMarkState();
}

class _EmployeeAttendanceMarkState extends State<EmployeeAttendanceMark> {
  // ── State ─────────────────────────────────────────────────────────────────
  String _reportType = 'office';
  final _otpController = TextEditingController();
  final _reasonController = TextEditingController();

  // today's attendance record for the current user
  AttendanceData? _todayRecord;
  bool _loadingRecord = true;

  // resolved mode
  _AttendanceMode _mode = _AttendanceMode.checkIn;

  // location
  bool _loadingLocation = false;
  String? _currentAddress;
  double? _distanceFromOffice; // metres
  double? _currentLat;
  double? _currentLng;

  // current time ticker
  late Timer _timer;
  DateTime _now = DateTime.now();
  bool _timeSyncing = true;

  bool _isSubmitting = false;
  String? _currentOtp;
  bool _otpSending = false;
  bool _otpSent = false;
  int _otpCountdown = 0;
  Timer? _otpTimer;

  List<AppUser> _allUsers = [];
  List<DesignationData> _designations = [];
  StreamSubscription<
    (List<AttendanceData>, List<AppUser>, List<DesignationData>)
  >?
  _attendanceSub;

  @override
  void initState() {
    super.initState();
    _now = IstTime.now;
    _timeSyncing = true;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => _now = IstTime.now);
    });
    _fetchServerTime();
    _subscribeToAttendance();
    // Fallback: stop syncing after 12s if every source fails
    Timer(const Duration(seconds: 12), () {
      if (_timeSyncing && mounted) setState(() => _timeSyncing = false);
    });
  }

  /// Whether the config requires check-in tracking.
  bool get _checkinEnabled {
    final cfg = DashboardCache.attendanceConfig;
    return cfg?.setCheckinTimeGlobal ?? false;
  }

  /// Whether check-in is still allowed (i.e. not past grace period, or override enabled).
  bool get _allowCheckinResolved {
    final cfg = DashboardCache.attendanceConfig;
    return cfg?.allowCheckin ?? true;
  }

  /// Whether the config requires check-out tracking.
  bool get _checkoutEnabled {
    final cfg = DashboardCache.attendanceConfig;
    return cfg?.setCheckoutTimeGlobal ?? false;
  }

  /// Resolve check-out [TimeOfDay] from today's working-day "to" time.
  TimeOfDay? get _checkOutTimeOfDay {
    final cfg = DashboardCache.attendanceConfig;
    if (cfg == null || !cfg.setCheckoutTimeGlobal) return null;
    return _todayWorkingDayTime(cfg, isFrom: false);
  }

  void _subscribeToAttendance() {
    final me = Globals.userDetails;
    if (me == null) {
      setState(() => _loadingRecord = false);
      _fetchLocation();
      return;
    }

    _attendanceSub?.cancel();
    _attendanceSub =
        CombineLatestStream.combine3(
          AttendanceService.streamAttendance(date: _now),
          UserService.streamAllUsers(),
          DesignationService.streamDesignations(),
          (records, users, designations) => (records, users, designations),
        ).listen(
          (data) {
            final (records, users, designations) = data;
            _allUsers = users;
            _designations = designations;

            final today = records.where((r) => r.employeeId == me.id).toList()
              ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
            final record = today.isNotEmpty ? today.first : null;

            _AttendanceMode mode;
            if (_checkinEnabled || _checkoutEnabled) {
              if (record == null) {
                mode = _AttendanceMode.checkIn;
              } else if (record.startsAt != null &&
                  record.endsAt == null &&
                  _checkoutEnabled) {
                mode = _AttendanceMode.checkOut;
              } else {
                mode = _AttendanceMode.viewOnly;
              }
            } else {
              mode = record != null
                  ? _AttendanceMode.viewOnly
                  : _AttendanceMode.checkIn;
            }

            if (mounted) {
              setState(() {
                _todayRecord = record;
                _mode = mode;
                _loadingRecord = false;
              });
            }
          },
          onError: (_) {
            if (mounted) setState(() => _loadingRecord = false);
          },
        );

    _fetchLocation();
  }

  @override
  void dispose() {
    _timer.cancel();
    _otpTimer?.cancel();
    _attendanceSub?.cancel();
    _otpController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  /// Parse "HH:mm" string into a [TimeOfDay].
  TimeOfDay? _parseTime(String? hhmm) {
    if (hhmm == null) return null;
    final parts = hhmm.split(':');
    if (parts.length < 2) return null;
    return TimeOfDay(
      hour: int.tryParse(parts[0]) ?? 0,
      minute: int.tryParse(parts[1]) ?? 0,
    );
  }

  /// Returns the "from" (isFrom=true) or "to" time for today's working day,
  /// parsed from the working_days JSON in attendance config.
  TimeOfDay? _todayWorkingDayTime(
    AttendanceConfiguration cfg, {
    required bool isFrom,
  }) {
    try {
      final raw = jsonDecode(cfg.workingDays);
      if (raw is! List) return null;
      final dayNames = [
        'monday',
        'tuesday',
        'wednesday',
        'thursday',
        'friday',
        'saturday',
        'sunday',
      ];
      final todayName = dayNames[_now.weekday - 1];
      for (final e in raw) {
        if (e is! Map) continue;
        if ((e['day_name'] as String?)?.toLowerCase() == todayName &&
            e['selected'] == true) {
          return _parseTime(e[isFrom ? 'from' : 'to'] as String?);
        }
      }
    } catch (_) {}
    return null;
  }

  /// Returns check-in [TimeOfDay] from today's working-day "from" time, or null if not enabled.
  TimeOfDay? get _checkInTimeOfDay {
    final cfg = DashboardCache.attendanceConfig;
    if (cfg == null || !cfg.setCheckinTimeGlobal) return null;
    return _todayWorkingDayTime(cfg, isFrom: true);
  }

  /// Returns how many minutes late [_now] is versus [checkIn].
  /// Negative means on-time or early.
  int _minutesLate(TimeOfDay checkIn) {
    final checkInMinutes = checkIn.hour * 60 + checkIn.minute;
    final nowMinutes = _now.hour * 60 + _now.minute;
    return nowMinutes - checkInMinutes;
  }

  Future<void> _fetchLocation() async {
    final cfg = DashboardCache.attendanceConfig;
    if (cfg == null || !cfg.needLocation) {
      if (mounted) {
        setState(() {
          _loadingLocation = false;
          _currentAddress = null;
          _distanceFromOffice = null;
        });
      }
      return;
    }
    setState(() => _loadingLocation = true);
    try {
      final pos = await MapService.getCurrentLocation();
      final address = await MapService.getAddressFromLatLng(
        pos.latitude,
        pos.longitude,
      );
      double? dist;
      final cfg = DashboardCache.attendanceConfig;
      final latLonJson = cfg?.firmLocationLatLon;
      if (latLonJson != null) {
        try {
          final map = jsonDecode(latLonJson) as Map<String, dynamic>;
          final fLat = (map['lat'] as num).toDouble();
          final fLng = (map['lng'] as num).toDouble();
          dist = Geolocator.distanceBetween(
            pos.latitude,
            pos.longitude,
            fLat,
            fLng,
          );
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _currentAddress = address;
          _distanceFromOffice = dist;
          _currentLat = pos.latitude;
          _currentLng = pos.longitude;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _currentAddress = 'Unable to fetch location');
      }
    } finally {
      if (mounted) setState(() => _loadingLocation = false);
    }
  }

  /// Syncs the shared IST clock against Google so a tampered or simply wrong
  /// device clock cannot shift the recorded check-in / check-out time.
  Future<void> _fetchServerTime() async {
    await IstTime.sync(force: true);
    if (!mounted) return;
    setState(() {
      _now = IstTime.now;
      _timeSyncing = false;
    });
  }

  String _formatTime(TimeOfDay t) {
    final h12 = t.hour == 0 ? 12 : (t.hour > 12 ? t.hour - 12 : t.hour);
    final m = t.minute.toString().padLeft(2, '0');
    final period = t.hour < 12 ? 'AM' : 'PM';
    return '$h12:$m $period';
  }

  String _formatNow() {
    final h12 = _now.hour == 0
        ? 12
        : (_now.hour > 12 ? _now.hour - 12 : _now.hour);
    final m = _now.minute.toString().padLeft(2, '0');
    final period = _now.hour < 12 ? 'AM' : 'PM';
    return '$h12:$m $period';
  }

  /// Human-readable OTP recipient label.
  String _otpRecipientLabel() {
    final cfg = DashboardCache.attendanceConfig;
    final type = cfg?.otpRecepentType;
    final user = Globals.userDetails;
    switch (type) {
      case 'admin_only':
        return 'Admin';
      case 'immediate_manager':
        return 'your immediate manager';
      case 'employee_self':
        final name = user?.name ?? 'you';
        return name;
      default:
        return 'Admin';
    }
  }

  /// Generates a 6-digit OTP.
  String _generateOtp() {
    final rng = Random.secure();
    return (100000 + rng.nextInt(900000)).toString();
  }

  /// Resolves the list of recipient user IDs based on the configured
  /// `otpRecepentType`:
  ///   • `admin_only`         – all admins in the same firm.
  ///   • `immediate_manager`  – everyone the current user reports to.
  ///   • `employee_self`      – the current user.
  ///   • default              – all admins in the same firm.
  List<String> _resolveOtpRecipients() {
    final cfg = DashboardCache.attendanceConfig;
    final type = cfg?.otpRecepentType;
    final me = Globals.userDetails;
    final firmId = me?.firmId;

    switch (type) {
      case 'admin_only':
        return DashboardCache.users
            .where(
              (u) =>
                  u.admin == true &&
                  u.terminated == false &&
                  u.firmId == firmId,
            )
            .map((u) => u.id)
            .toList();
      case 'immediate_manager':
        return me?.managerIds ?? const [];
      case 'employee_self':
        if (me != null) return [me.id];
        return const [];
      default:
        return DashboardCache.users
            .where(
              (u) =>
                  u.admin == true &&
                  u.terminated == false &&
                  u.firmId == firmId,
            )
            .map((u) => u.id)
            .toList();
    }
  }

  /// Builds a notification row containing the freshly generated OTP and
  /// pushes it to the cloud via [LocalToCloud].
  Future<void> _sendOtp() async {
    if (_otpSending) return;
    if (!Globals.checkInternetWithToast()) return;
    setState(() {
      _otpSending = true;
      _currentOtp = _generateOtp();
    });

    try {
      final recipients = _resolveOtpRecipients();
      if (recipients.isEmpty) {
        ToastService.show(
          'No OTP recipient configured for this firm',
          type: ToastType.error,
        );
        return;
      }

      final otp = _currentOtp!;
      final me = Globals.userDetails;
      final name = me?.name ?? 'An employee';
      final cfg = DashboardCache.attendanceConfig;
      final validMinutes = cfg?.otpValidityDuration ?? 5;
      final validStr = '$validMinutes min';

      await LocalToCloud.syncData(
        context: context,
        popOnSuccess: false,
        ops: [
          SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            description: _mode == _AttendanceMode.checkOut
                ? 'Attendance Checkout OTP'
                : 'Attendance Checkin OTP',
            data: {
              'id': const Uuid().v4(),
              'title': _mode == _AttendanceMode.checkOut
                  ? 'Attendance Checkout OTP'
                  : 'Attendance Checkin OTP',
              'text': _mode == _AttendanceMode.checkOut
                  ? '$name has requested to check out. OTP: $otp (valid upto $validStr).'
                  : '$name has requested to check in. OTP: $otp (valid upto $validStr).',
              'route_page': 'attendance',
              'send_to': recipients,
            },
          ),
        ],
      );

      if (!mounted) return;
      setState(() {
        _otpSent = true;
        _otpCountdown = 60;
      });
      _startOtpTimer();
      ToastService.show(
        'OTP sent to ${_otpRecipientLabel()}',
        type: ToastType.success,
      );
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to send OTP: $e', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _otpSending = false);
    }
  }

  void _startOtpTimer() {
    _otpTimer?.cancel();
    _otpTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_otpCountdown <= 1) {
        timer.cancel();
        setState(() => _otpCountdown = 0);
      } else {
        setState(() => _otpCountdown--);
      }
    });
  }

  Future<void> _resendOtp() async {
    await _sendOtp();
  }

  /// Resolves the QR/Code/None value based on config and entry method.
  String _resolveQrOrCode() {
    final cfg = DashboardCache.attendanceConfig;
    if (cfg?.otpAttendance == true && cfg?.useQr == true) {
      if (widget.fromQr) return 'qr';
      return 'code';
    }
    return 'none';
  }

  Future<void> _handleSubmit() async {
    if (!Globals.checkInternetWithToast()) return;
    final otp = _otpController.text.trim();
    final cfg = DashboardCache.attendanceConfig;
    if (!widget.fromQr) {
      if (cfg?.otpAttendance == true && otp.isEmpty) {
        ToastService.show('Please enter the OTP', type: ToastType.error);
        return;
      }
    }

    if (_mode == _AttendanceMode.checkIn && !_allowCheckinResolved) {
      ToastService.show(
        'Check-in after the scheduled time is currently not allowed by the administrator.',
        type: ToastType.error,
      );
      return;
    }

    // Reason is mandatory when late or outside allowed area
    final isCheckOut = _mode == _AttendanceMode.checkOut;
    final activeTime = isCheckOut ? _checkOutTimeOfDay : _checkInTimeOfDay;
    final lateMinutes = activeTime != null ? _minutesLate(activeTime) : null;
    final maxDist = cfg?.maxDistanceAllowed ?? 100;
    final isTooFar =
        _reportType == 'office' &&
        _distanceFromOffice != null &&
        _distanceFromOffice! > maxDist;
    if (_reportType == 'office' &&
        isTooFar &&
        cfg?.allowOutsideMaxDistance == false) {
      ToastService.show(
        'You are outside the maximum allowed distance from the office. Attendance cannot be accepted.',
        type: ToastType.error,
      );
      return;
    }
    final needsReason =
        !isCheckOut && ((lateMinutes != null && lateMinutes > 0) || isTooFar);
    if (needsReason && _reasonController.text.trim().isEmpty) {
      ToastService.show('Please enter a reason', type: ToastType.error);
      return;
    }
    setState(() => _isSubmitting = true);
    try {
      final me = Globals.userDetails;
      final firmId = Globals.firmDetails?.id;
      final nowUtc = IstTime.utcNow;
      final today = DateTime(_now.year, _now.month, _now.day);
      final reason = _reasonController.text.trim();

      if (_mode == _AttendanceMode.checkOut) {
        // Update existing row: set endsAt, updatedAt, message
        final record = _todayRecord!;
        await LocalToCloud.syncData(
          context: context,
          ops: [
            SyncOp(
              tableName: 'attendance',
              type: SyncType.update,
              description: 'Check-out',
              data: {
                'id': record.id,
                'ends_at': nowUtc.toIso8601String(),
                'updated_at': nowUtc.toIso8601String(),
                'checkout_distance_from_office': _distanceFromOffice,
                'check_out_latitude': _currentLat,
                'check_out_longitude': _currentLng,
                'check_out_location_address': _currentAddress,
                'check_out_qr_or_code_or_none': _resolveQrOrCode(),
                if (reason.isNotEmpty) 'message': reason,
              },
            ),
          ],
          onPop: () {
            if (context.mounted) Navigator.pop(context);
            ToastService.show(
              'Checked out successfully',
              type: ToastType.success,
            );
          },
        );
      } else {
        // Insert new check-in row
        await LocalToCloud.syncData(
          context: context,
          ops: [
            SyncOp(
              tableName: 'attendance',
              type: SyncType.insert,
              description: 'Check-in',
              data: {
                'id': const Uuid().v4(),
                'created_at': nowUtc.toIso8601String(),
                'employee_id': me?.id,
                'firm_id': firmId,
                'date': today.toIso8601String(),
                'starts_at': nowUtc.toIso8601String(),
                'check_in_latitude': _currentLat,
                'check_in_longitude': _currentLng,
                'check_in_location_address': _currentAddress,
                'office_or_field': _reportType,
                'checkin_distance_from_office': _distanceFromOffice,
                'check_in_qr_or_code_or_none': _resolveQrOrCode(),
                if (reason.isNotEmpty) 'message': reason,
                'row_deleted': false,
                'marked_by_id': me?.id,
              },
            ),
          ],
          onPop: () {
            if (context.mounted) Navigator.pop(context);
            ToastService.show(
              'Checked in successfully',
              type: ToastType.success,
            );
          },
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    if (_loadingRecord) {
      return _shell(
        cs: cs,
        theme: theme,
        title: 'Attendance',
        icon: Icons.fingerprint_rounded,
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(48),
            child: CircularProgressIndicator(),
          ),
        ),
        footer: const SizedBox.shrink(),
      );
    }

    if (_mode == _AttendanceMode.viewOnly) {
      return _buildViewOnly(context, theme, cs);
    }

    return _buildMarkSheet(context, theme, cs);
  }

  /// Shared container shell.
  Widget _shell({
    required ColorScheme cs,
    required ThemeData theme,
    required String title,
    required IconData icon,
    required Widget body,
    required Widget footer,
    bool confirmOnClose = false,
  }) {
    void onClose() {
      if (confirmOnClose) {
        ConfirmationDialog.show(
          context: context,
          title: 'Discard Attendance?',
          message:
              'Are you sure you want to close? The attendance mark will be discarded.',
          confirmText: 'Discard',
          isDestructive: true,
          icon: Icons.delete_outline_rounded,
          onConfirm: () => Navigator.pop(context),
        );
      } else {
        Navigator.pop(context);
      }
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (confirmOnClose) {
          ConfirmationDialog.show(
            context: context,
            title: 'Discard Attendance?',
            message:
                'Are you sure you want to close? The attendance mark will be discarded.',
            confirmText: 'Discard',
            isDestructive: true,
            icon: Icons.delete_outline_rounded,
            onConfirm: () => Navigator.pop(context),
          );
        } else {
          Navigator.pop(context);
        }
      },
      child: SafeArea(
        child: Container(
          width: (!AppBreakpoints.isCompact(context)) ? 500 : double.infinity,
          constraints: BoxConstraints(
            maxWidth: (!AppBreakpoints.isCompact(context))
                ? 500
                : double.infinity,
          ),
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: (!AppBreakpoints.isCompact(context))
                ? const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    bottomLeft: Radius.circular(12),
                  )
                : const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    topRight: Radius.circular(12),
                  ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: cs.outline.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: cs.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(icon, color: cs.primary, size: 20),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    IconButton(
                      onPressed: onClose,
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Close',
                    ),
                  ],
                ),
              ),
              // Body
              Expanded(child: body),
              // Footer
              footer,
            ],
          ),
        ),
      ),
    );
  }

  /// View-only mode: display today's existing attendance record.
  Widget _buildViewOnly(BuildContext context, ThemeData theme, ColorScheme cs) {
    final record = _todayRecord;
    String fmtDt(DateTime? dt) {
      if (dt == null) return '—';
      dt = IstTime.toIst(dt);
      final h12 = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
      final m = dt.minute.toString().padLeft(2, '0');
      return '$h12:$m ${dt.hour < 12 ? 'AM' : 'PM'}';
    }

    String fmtDate(DateTime? dt) {
      if (dt == null) return '—';
      const months = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
      const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return '${days[dt.weekday - 1]}, ${dt.day} ${months[dt.month - 1]} ${dt.year}';
    }

    return _shell(
      cs: cs,
      theme: theme,
      title: 'Attendance',
      icon: Icons.check_circle_outline_rounded,
      confirmOnClose: false,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Status banner
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.green.withValues(alpha: 0.12),
                    Colors.green.withValues(alpha: 0.04),
                  ],
                ),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.green.withValues(alpha: 0.25)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.green.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.check_rounded,
                      color: Colors.green,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Attendance Marked',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: Colors.green,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (record?.date != null)
                        Text(
                          fmtDate(record!.date),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Colors.green.withValues(alpha: 0.8),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),

            if (record != null) ...[
              const SizedBox(height: 20),

              // Check-in / Check-out time chips with inline late/distance tags
              Builder(
                builder: (_) {
                  final checkIn = _checkInTimeOfDay;
                  final checkOut = _checkOutTimeOfDay;
                  final maxDist =
                      DashboardCache.attendanceConfig?.maxDistanceAllowed ??
                      100;

                  // checkin tags
                  final List<(String, Color)> checkinTags = [];
                  if (checkIn != null && record.startsAt != null) {
                    final late =
                        (IstTime.toIst(record.startsAt!).hour * 60 +
                            IstTime.toIst(record.startsAt!).minute) -
                        (checkIn.hour * 60 + checkIn.minute);
                    if (late > 0) {
                      final h = late ~/ 60;
                      final m = late % 60;
                      checkinTags.add((
                        '${h > 0 ? '$h hr ' : ''}${m > 0 ? '${m}m ' : ''}late',
                        Colors.orange,
                      ));
                    }
                  }
                  if (record.checkinDistanceFromOffice != null) {
                    final d = record.checkinDistanceFromOffice!;
                    checkinTags.add((
                      d >= 1000
                          ? '${(d / 1000).toStringAsFixed(1)} km away'
                          : '${d.toStringAsFixed(0)} m away',
                      d > maxDist ? Colors.red : Colors.green,
                    ));
                  }

                  // checkout tags
                  final List<(String, Color)> checkoutTags = [];
                  if (checkOut != null && record.endsAt != null) {
                    final late =
                        (IstTime.toIst(record.endsAt!).hour * 60 +
                            IstTime.toIst(record.endsAt!).minute) -
                        (checkOut.hour * 60 + checkOut.minute);
                    if (late > 0) {
                      final h = late ~/ 60;
                      final m = late % 60;
                      checkoutTags.add((
                        '${h > 0 ? '$h hr ' : ''}${m > 0 ? '${m}m' : ''} late out',
                        Colors.orange,
                      ));
                    } else if (late < 0) {
                      final early = -late;
                      final h = early ~/ 60;
                      final m = early % 60;
                      checkoutTags.add((
                        '${h > 0 ? '$h hr ' : ''}${m > 0 ? '${m}m' : ''} early out',
                        Colors.blue,
                      ));
                    }
                  }
                  if (record.checkoutDistanceFromOffice != null) {
                    final d = record.checkoutDistanceFromOffice!;
                    checkoutTags.add((
                      d >= 1000
                          ? '${(d / 1000).toStringAsFixed(1)} km away'
                          : '${d.toStringAsFixed(0)} m away',
                      d > maxDist ? Colors.red : Colors.green,
                    ));
                  }

                  Widget chip(
                    IconData icon,
                    String label,
                    String time,
                    Color color,
                    List<(String, Color)> tags,
                  ) => Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: color.withValues(alpha: 0.2)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(icon, size: 14, color: color),
                              const SizedBox(width: 6),
                              Text(
                                label,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: color,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            time,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: color,
                            ),
                          ),
                          if (tags.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              children: tags
                                  .map(
                                    (t) => Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: t.$2.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: Text(
                                        t.$1,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: t.$2,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );

                  return Row(
                    spacing: 10,
                    children: [
                      if (record.startsAt != null)
                        chip(
                          Icons.login_rounded,
                          'Check-in',
                          fmtDt(record.startsAt),
                          cs.primary,
                          checkinTags,
                        ),
                      if (record.endsAt != null)
                        chip(
                          Icons.logout_rounded,
                          'Check-out',
                          fmtDt(record.endsAt),
                          cs.error,
                          checkoutTags,
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 20),

              // Details card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cs.outline.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: cs.outline.withValues(alpha: 0.4)),
                ),
                child: Column(
                  children: [
                    if (record.checkInLocationAddress != null &&
                        record.checkInLocationAddress!.isNotEmpty)
                      _DetailRow(
                        icon: Icons.location_on_outlined,
                        label: 'Location',
                        value: record.checkInLocationAddress!,
                        theme: theme,
                        cs: cs,
                      ),
                    if (record.officeOrField != null)
                      _DetailRow(
                        icon: Icons.work_outline_rounded,
                        label: 'Type',
                        value: record.officeOrField!.capitalize(),
                        theme: theme,
                        cs: cs,
                      ),
                    if (record.message != null && record.message!.isNotEmpty)
                      _DetailRow(
                        icon: Icons.info_outline_rounded,
                        label: 'Note',
                        value: record.message!,
                        theme: theme,
                        cs: cs,
                        isLast: true,
                      ),
                  ],
                ),
              ),
              () {
                final markedByUser = record.markedById != null
                    ? _allUsers
                          .where((u) => u.id == record.markedById)
                          .firstOrNull
                    : null;
                final name = markedByUser?.name;
                if (name == null) return const SizedBox.shrink();
                final designation = markedByUser?.designationId != null
                    ? _designations
                          .where((d) => d.id == markedByUser!.designationId)
                          .map((d) => d.designationName)
                          .firstOrNull
                    : null;
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.admin_panel_settings_outlined,
                        size: 14,
                        color: Colors.green,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'Marked by $name',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Colors.green.shade700,
                            fontWeight: FontWeight.w600,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (designation != null) ...[
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.purple.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: Colors.purple.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Text(
                            designation,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 9,
                              color: Colors.purple,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              }(),
            ],
          ],
        ),
      ),
      footer: const SizedBox.shrink(),
    );
  }

  /// Check-in or check-out mark sheet.
  Widget _buildMarkSheet(
    BuildContext context,
    ThemeData theme,
    ColorScheme cs,
  ) {
    final cfg = DashboardCache.attendanceConfig;
    final isCheckOut = _mode == _AttendanceMode.checkOut;

    final checkIn = _checkInTimeOfDay;
    final checkOut = _checkOutTimeOfDay;
    final activeTime = isCheckOut ? checkOut : checkIn;
    final lateMinutes = activeTime != null ? _minutesLate(activeTime) : null;
    final maxDist = cfg?.maxDistanceAllowed ?? 100;
    final isTooFar =
        _reportType == 'office' &&
        _distanceFromOffice != null &&
        _distanceFromOffice! > maxDist;
    final enableFieldAttendance = cfg?.fieldAttendance == true;

    return _shell(
      cs: cs,
      theme: theme,
      title: isCheckOut ? 'Check-Out' : 'Check-In',
      icon: isCheckOut ? Icons.fingerprint_rounded : Icons.fingerprint_rounded,
      confirmOnClose: true,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Mode badge
            if (isCheckOut && _todayRecord?.startsAt != null) ...[
              _CheckedInBadge(
                checkinTime: _todayRecord!.startsAt!,
                lateMinutes: () {
                  final ci = _checkInTimeOfDay;
                  if (ci == null) return null;
                  final st = _todayRecord!.startsAt!;
                  final late =
                      (st.hour * 60 + st.minute) - (ci.hour * 60 + ci.minute);
                  return late > 0 ? late : null;
                }(),
                theme: theme,
                cs: cs,
              ),
              const SizedBox(height: 16),
            ],

            // Report Type dropdown (check-in only)
            if (enableFieldAttendance && !isCheckOut) ...[
              CustomDropdown<String>(
                value: _reportType,
                title: 'Report Type',
                hintText: 'Select report type',
                items: const [
                  DropdownMenuItem(value: 'office', child: Text('Office')),
                  DropdownMenuItem(value: 'field', child: Text('Field')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _reportType = v);
                },
              ),
              const SizedBox(height: 20),
            ],

            // Time card (check-in time or check-out time)
            if (activeTime != null) ...[
              _CheckInTimeCard(
                checkInTime: _formatTime(activeTime),
                currentTime: _formatNow(),
                lateMinutes: lateMinutes,
                label: isCheckOut ? 'Check-out Time' : 'Check-in Time',
                isCheckOut: isCheckOut,
                colorScheme: cs,
                theme: theme,
                isTimeLoading: _timeSyncing,
              ),
              const SizedBox(height: 16),
            ],

            // Location card
            if (cfg?.needLocation == true) ...[
              _LocationCard(
                loading: _loadingLocation,
                address: _currentAddress,
                isTooFar: isTooFar,
                distanceMetres: _distanceFromOffice,
                maxDistance: maxDist,
                onRefresh: _fetchLocation,
                colorScheme: cs,
                theme: theme,
              ),
              const SizedBox(height: 16),
            ],

            // OTP section (only if OTP attendance enabled and not from QR)
            if (cfg?.otpAttendance == true && !widget.fromQr) ...[
              _OtpSection(
                controller: _otpController,
                recipientLabel: _otpRecipientLabel(),
                onSendOtp: _sendOtp,
                onResend: _resendOtp,
                sending: _otpSending,
                otpSent: _otpSent,
                countdown: _otpCountdown,
                colorScheme: cs,
                theme: theme,
              ),
            ],

            // Reason field — shown when late OR outside allowed distance (check-in only)
            if (!isCheckOut &&
                ((lateMinutes != null && lateMinutes > 0) || isTooFar)) ...[
              const SizedBox(height: 16),
              CustomTextField(
                controller: _reasonController,
                hintText: 'Enter reason…',
                isRequired: true,
                title: isTooFar && (lateMinutes == null || lateMinutes <= 0)
                    ? 'Reason (outside allowed area)'
                    : lateMinutes != null && lateMinutes > 0 && isTooFar
                    ? 'Reason (late & outside allowed area)'
                    : 'Reason (late)',
                maxLines: 6,
                minLines: 3,
              ),
            ],
          ],
        ),
      ),
      footer: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: cs.outline.withValues(alpha: 0.6)),
          ),
        ),
        child: SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _isSubmitting ? null : _handleSubmit,
            style: ElevatedButton.styleFrom(
              backgroundColor: isCheckOut ? cs.error : cs.primary,
              foregroundColor: isCheckOut ? cs.onError : cs.onPrimary,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              elevation: 0,
            ),
            child: _isSubmitting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(
                    isCheckOut ? 'Check Out' : 'Check In',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
          ),
        ),
      ),
    );
  }
}

// ── Check-In Time Card ────────────────────────────────────────────────────────

class _CheckInTimeCard extends StatelessWidget {
  final String checkInTime;
  final String currentTime;
  final int? lateMinutes;
  final String label;
  final bool isCheckOut;
  final ColorScheme colorScheme;
  final ThemeData theme;
  final bool isTimeLoading;

  const _CheckInTimeCard({
    required this.checkInTime,
    required this.currentTime,
    required this.lateMinutes,
    this.label = 'Check-in Time',
    this.isCheckOut = false,
    required this.colorScheme,
    required this.theme,
    this.isTimeLoading = false,
  });

  String _formatLateDuration(int minutes) {
    if (minutes < 60) {
      return '$minutes ${minutes == 1 ? 'minute' : 'minutes'}';
    }
    final hours = minutes ~/ 60;
    final remMinutes = minutes % 60;
    final hourLabel = hours == 1 ? 'hour' : 'hours';
    if (remMinutes == 0) {
      return '$hours $hourLabel';
    }
    final minLabel = remMinutes == 1 ? 'minute' : 'minutes';
    return '$hours $hourLabel $remMinutes $minLabel';
  }

  @override
  Widget build(BuildContext context) {
    final isLate = (lateMinutes ?? 0) > 0;
    final accentColor = isLate ? Colors.orange : colorScheme.primary;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.07),
        border: Border.all(color: accentColor.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.access_time_rounded, size: 16, color: accentColor),
              const SizedBox(width: 6),
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: accentColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _TimeCell(
                  label: label,
                  value: checkInTime,
                  theme: theme,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: isTimeLoading
                    ? _TimeSkeleton(theme: theme)
                    : _TimeCell(
                        label: 'Current Time',
                        value: currentTime,
                        theme: theme,
                        color: isLate ? Colors.orange : colorScheme.primary,
                      ),
              ),
            ],
          ),
          if (isLate && lateMinutes != null) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  size: 16,
                  color: Colors.orange,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    "You are ${_formatLateDuration(lateMinutes!)} ${isCheckOut ? 'beyond scheduled checkout' : 'past scheduled check-in'}.",
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: Colors.orange,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (!isLate &&
              isCheckOut &&
              lateMinutes != null &&
              lateMinutes! < 0) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: Colors.blue,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    "You are checking out ${_formatLateDuration(-lateMinutes!)} early.",
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: Colors.blue,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _TimeSkeleton extends StatelessWidget {
  final ThemeData theme;

  const _TimeSkeleton({required this.theme});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Current Time',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ),
        const SizedBox(height: 8),
        Shimmer.fromColors(
          baseColor: theme.colorScheme.surfaceContainerHighest,
          highlightColor: Colors.white.withValues(alpha: 0.7),
          child: Container(
            width: 120,
            height: 18,
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(6),
            ),
          ),
        ),
      ],
    );
  }
}

class _TimeCell extends StatelessWidget {
  final String label;
  final String value;
  final ThemeData theme;
  final Color color;

  const _TimeCell({
    required this.label,
    required this.value,
    required this.theme,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
      ],
    );
  }
}

// ── Location Card ─────────────────────────────────────────────────────────────

class _LocationCard extends StatelessWidget {
  final bool loading;
  final String? address;
  final bool isTooFar;
  final double? distanceMetres;
  final int maxDistance;
  final VoidCallback onRefresh;
  final ColorScheme colorScheme;
  final ThemeData theme;

  const _LocationCard({
    required this.loading,
    required this.address,
    required this.isTooFar,
    required this.distanceMetres,
    required this.maxDistance,
    required this.onRefresh,
    required this.colorScheme,
    required this.theme,
  });

  String _formatDist(double metres) {
    if (metres >= 1000) {
      return '${(metres / 1000).toStringAsFixed(2)} km';
    }
    return '${metres.toStringAsFixed(0)} m';
  }

  @override
  Widget build(BuildContext context) {
    final accentColor = isTooFar ? Colors.red : colorScheme.primary;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.07),
        border: Border.all(color: accentColor.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.location_on_rounded, size: 16, color: accentColor),
              const SizedBox(width: 6),
              Text(
                'Report Address',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: accentColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              if (!loading)
                InkWell(
                  onTap: onRefresh,
                  borderRadius: BorderRadius.circular(20),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.refresh_rounded,
                      size: 16,
                      color: colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (loading)
            Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Text(
                  'Fetching location…',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ],
            )
          else
            Text(
              address ?? 'Location unavailable',
              style: theme.textTheme.bodyMedium,
            ),
          if (distanceMetres != null && !loading) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  isTooFar
                      ? Icons.wrong_location_rounded
                      : Icons.check_circle_outline_rounded,
                  size: 14,
                  color: isTooFar ? Colors.red : Colors.green,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    isTooFar
                        ? 'You are ${_formatDist(distanceMetres!)} away from the office (max allowed: ${_formatDist(maxDistance.toDouble())})'
                        : 'Within office range (${_formatDist(distanceMetres!)} away)',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: isTooFar ? Colors.red : Colors.green,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ── OTP Section ───────────────────────────────────────────────────────────────

class _OtpSection extends StatelessWidget {
  final TextEditingController controller;
  final String recipientLabel;
  final VoidCallback onSendOtp;
  final VoidCallback onResend;
  final bool sending;
  final bool otpSent;
  final int countdown;
  final ColorScheme colorScheme;
  final ThemeData theme;

  const _OtpSection({
    required this.controller,
    required this.recipientLabel,
    required this.onSendOtp,
    required this.onResend,
    required this.sending,
    required this.otpSent,
    required this.countdown,
    required this.colorScheme,
    required this.theme,
  });

  String _formatCountdown(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: CustomTextField(
                controller: controller,
                title: 'Enter OTP',
                hintText: '• • • • • •',
                isRequired: true,
                isOnlyNumber: true,
                minLength: 6,
                maxLength: 6,
              ),
            ),
            const SizedBox(width: 8),
            !otpSent
                ? SizedBox(
                    height: (!AppBreakpoints.isCompact(context)) ? 35 : 40,
                    child: ElevatedButton(
                      onPressed: sending ? null : onSendOtp,
                      style: ElevatedButton.styleFrom(
                        backgroundColor:
                            colorScheme.brightness == Brightness.light
                            ? Colors.black
                            : Colors.white,
                        foregroundColor:
                            colorScheme.brightness == Brightness.light
                            ? Colors.white
                            : Colors.black,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        elevation: 0,
                      ),
                      child: sending
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.5,
                                color: Colors.white,
                              ),
                            )
                          : const Text(
                              'Send OTP',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
                  )
                : countdown > 0
                ? SizedBox(
                    height: (!AppBreakpoints.isCompact(context)) ? 35 : 40,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Center(
                        child: Text(
                          _formatCountdown(countdown),
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  )
                : SizedBox(
                    height: (!AppBreakpoints.isCompact(context)) ? 35 : 40,
                    child: ElevatedButton(
                      onPressed: sending ? null : onResend,
                      style: ElevatedButton.styleFrom(
                        backgroundColor:
                            colorScheme.brightness == Brightness.light
                            ? Colors.black
                            : Colors.white,
                        foregroundColor:
                            colorScheme.brightness == Brightness.light
                            ? Colors.white
                            : Colors.black,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        elevation: 0,
                      ),
                      child: sending
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.5,
                              ),
                            )
                          : const Text(
                              'Resend',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
                  ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          otpSent
              ? 'OTP sent to $recipientLabel. Please ask them for the code.'
              : 'Tap "Send OTP" to receive a code from $recipientLabel.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ),
      ],
    );
  }
}

// ── Checked-In Badge ──────────────────────────────────────────────────────────

class _CheckedInBadge extends StatelessWidget {
  final DateTime checkinTime;
  final int? lateMinutes;
  final ThemeData theme;
  final ColorScheme cs;

  const _CheckedInBadge({
    required this.checkinTime,
    this.lateMinutes,
    required this.theme,
    required this.cs,
  });

  String _fmt(DateTime dt) {
    dt = IstTime.toIst(dt);
    final h12 = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h12:$m ${dt.hour < 12 ? 'AM' : 'PM'}';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.08),
        border: Border.all(color: cs.primary.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.login_rounded, size: 16, color: cs.primary),
          const SizedBox(width: 8),
          Text(
            'Checked in at ${_fmt(checkinTime)}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: cs.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (lateMinutes != null && lateMinutes! > 0) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                () {
                  final m = lateMinutes!;
                  if (m < 60) return '$m min late';
                  final h = m ~/ 60;
                  final rem = m % 60;
                  return rem > 0 ? '${h}h ${rem}m late' : '${h}h late';
                }(),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: Colors.orange,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ── String extension ──────────────────────────────────────────────────────────

extension _StringExt on String {
  String capitalize() =>
      isEmpty ? this : '${this[0].toUpperCase()}${substring(1)}';
}

// ── Warning Chip ──────────────────────────────────────────────────────────────

// ── Detail Row ────────────────────────────────────────────────────────────────

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final ThemeData theme;
  final ColorScheme cs;
  final bool isLast;
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.theme,
    required this.cs,
    this.isLast = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 15, color: cs.onSurface.withValues(alpha: 0.4)),
              const SizedBox(width: 10),
              SizedBox(
                width: 70,
                child: Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  value,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (!isLast)
          Divider(height: 1, color: cs.outline.withValues(alpha: 0.3)),
      ],
    );
  }
}
