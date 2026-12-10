import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:rxdart/rxdart.dart';
import 'package:uuid/uuid.dart';
import '../../../../Global/Components/section_card.dart';
import '../../../../database/database.dart' show AppUser, DesignationData;
import '../../../../database/database.dart' as db show AttendanceConfiguration;
import '../../../../database/local_to_cloud.dart';
import '../../../../services/designation_service.dart';
import '../../../../services/globals.dart';
import '../../../../services/user_service.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/file_viewer.dart' show storageImageProvider;
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/Components/current_address_pointer.dart';
import 'qr_code_pdf_generator.dart';

/// Panel for configuring attendance settings.
///
/// Open it via [showAttendanceConfiguration] for the desktop/web end-drawer,
/// or [showAttendanceConfigurationSheet] for the phone bottom sheet. Set
/// [asBottomSheet] to lay it out full-width with a drag handle.
class AttendanceConfiguration extends StatefulWidget {
  final bool asBottomSheet;

  const AttendanceConfiguration({super.key, this.asBottomSheet = false});

  @override
  State<AttendanceConfiguration> createState() =>
      _AttendanceConfigurationState();
}

class _AttendanceConfigurationState extends State<AttendanceConfiguration> {
  // ── Master Toggle ─────────────────────────────────────────────────────────
  bool _automateAttendance = false;

  // ── Location Settings ─────────────────────────────────────────────────────
  bool _useLocationForAttendance = false;
  final _maxDistanceController = TextEditingController(text: '100');
  final _maxDistanceFocusNode = FocusNode();
  String? _firmLocationLatLng; // stored as '{"lat":..,"lng":..}'
  String? _selectedFirmAddress;
  bool _allowOutsideMaxDistance = false;

  // ── QR Code Settings ─────────────────────────────────────────────────────
  bool _useQrCode = false;
  bool _isDownloadingQr = false;

  // ── Field Attendance ──────────────────────────────────────────────────────
  bool _enableFieldAttendance = false;
  Set<String> _fieldAttendanceUserIds = {};

  // ── OTP Settings ─────────────────────────────────────────────────────────
  bool _enableOtpAttendance = false;
  String _otpRecipient = 'admin_only';
  Set<String> _otpCustomUserIds = {};
  int _otpValidityMinutes = 5;

  // ── Check-In / Check-Out Time ─────────────────────────────────────────────
  bool _enforceCheckInTime = false;
  bool _enforceCheckOutTime = false;
  bool _allowCheckin = true;
  final _checkinGraceController = TextEditingController(text: '0');
  final _checkinGraceFocusNode = FocusNode();

  // ── Absent Deduction ─────────────────────────────────────────────────────
  bool _deductOnAbsent = false;
  String _absentDeductionType = 'per_day_salary';
  final _absentCustomDeductionController = TextEditingController();
  final _absentCustomDeductionFocusNode = FocusNode();
  String _absentDeductionAssignmentType = 'all';
  Set<String> _absentDeductionCustomAssignedTo = {};

  // ── Working Days ──────────────────────────────────────────────────────────
  static const List<String> _dayNames = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
  ];
  late List<Map<String, dynamic>> _workingDays;
  late List<List<TextEditingController>> _workingDayTimeControllers;
  bool _sameAsMonday = false;

  // ── Section expand state ──────────────────────────────────────────────────
  bool _workingDaysExpanded = true;
  bool _selfServiceExpanded = true;
  bool _absentExpanded = true;

  void _initWorkingDays() {
    _workingDays = _dayNames
        .map((day) => {
              'selected': day != 'Sunday',
              'day_name': day.toLowerCase(),
              'from': '10:00',
              'to': '18:00',
            })
        .toList();
    _workingDayTimeControllers = List.generate(
      7,
      (i) => [
        TextEditingController(text: _fmtTime12(_workingDays[i]['from'] as String)),
        TextEditingController(text: _fmtTime12(_workingDays[i]['to'] as String)),
      ],
    );
    _sameAsMonday = _areAllDaysSameAsMonday();
  }

  bool _areAllDaysSameAsMonday() {
    if (_workingDays.length < 2) return false;
    final mondayFrom = _workingDays[0]['from'] as String? ?? '10:00';
    final mondayTo = _workingDays[0]['to'] as String? ?? '18:00';
    for (int i = 1; i < _workingDays.length; i++) {
      final dayFrom = _workingDays[i]['from'] as String? ?? '10:00';
      final dayTo = _workingDays[i]['to'] as String? ?? '18:00';
      if (dayFrom != mondayFrom || dayTo != mondayTo) {
        return false;
      }
    }
    return true;
  }

  void _onSameAsMondayChanged(bool? value) {
    final checked = value ?? false;
    setState(() {
      _sameAsMonday = checked;
      if (checked && _workingDays.isNotEmpty) {
        final mondayFrom = _workingDays[0]['from'] as String? ?? '10:00';
        final mondayTo = _workingDays[0]['to'] as String? ?? '18:00';
        for (int i = 1; i < _workingDays.length && i < 7; i++) {
          _workingDays[i]['from'] = mondayFrom;
          _workingDays[i]['to'] = mondayTo;
          _workingDayTimeControllers[i][0].text = _fmtTime12(mondayFrom);
          _workingDayTimeControllers[i][1].text = _fmtTime12(mondayTo);
        }
      }
    });
    if (checked) {
      _saveConfig();
    }
  }

  String _fmtTime12(String time24) {
    final parts = time24.split(':');
    var hour = int.parse(parts[0]);
    final minute = int.parse(parts[1]);
    final suffix = hour >= 12 ? 'PM' : 'AM';
    hour = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour);
    if (minute == 0) return '$hour $suffix';
    return '$hour:${minute.toString().padLeft(2, '0')} $suffix';
  }

  static List<Map<String, dynamic>> _decodeWorkingDays(String? json) {
    if (json == null || json.isEmpty || json == '[]') return [];
    try {
      final list = jsonDecode(json);
      if (list is List) {
        return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (_) {}
    return [];
  }

  Future<void> _selectWorkingDayTime(int index, {required bool isFrom}) async {
    final timeStr = _workingDays[index][isFrom ? 'from' : 'to'] as String;
    final parts = timeStr.split(':');
    final initial = TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1]));
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked != null) {
      final formatted = '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
      setState(() {
        if (isFrom) {
          _workingDays[index]['from'] = formatted;
          _workingDayTimeControllers[index][0].text = _fmtTime12(formatted);
          if (index == 0 && _sameAsMonday) {
            for (int i = 1; i < _workingDays.length && i < 7; i++) {
              _workingDays[i]['from'] = formatted;
              _workingDayTimeControllers[i][0].text = _fmtTime12(formatted);
            }
          }
        } else {
          _workingDays[index]['to'] = formatted;
          _workingDayTimeControllers[index][1].text = _fmtTime12(formatted);
          if (index == 0 && _sameAsMonday) {
            for (int i = 1; i < _workingDays.length && i < 7; i++) {
              _workingDays[i]['to'] = formatted;
              _workingDayTimeControllers[i][1].text = _fmtTime12(formatted);
            }
          }
        }
        if (index != 0) {
          _sameAsMonday = _areAllDaysSameAsMonday();
        }
      });
      _saveConfig();
    }
  }

  int get _selectedWorkingDaysCount => _workingDays.where((d) => d['selected'] == true).length;

  @override
  void initState() {
    super.initState();
    _initWorkingDays();
    final cfg = DashboardCache.attendanceConfig;
    if (cfg != null) {
      _applyConfig(cfg);
    }
    DashboardCache.attendanceConfigNotifier.addListener(_onConfigChanged);
    _maxDistanceFocusNode.addListener(_onMaxDistanceFocusChanged);
    _checkinGraceFocusNode.addListener(_onCheckinGraceFocusChanged);
    _absentCustomDeductionFocusNode.addListener(
      _onAbsentCustomDeductionFocusChanged,
    );
  }

  bool _isSaving = false;

  void _onConfigChanged() {
    if (_isSaving) return;
    _applyConfig(DashboardCache.attendanceConfig);
  }

  void _applyConfig(db.AttendanceConfiguration? cfg) {
    if (cfg == null) return;
    void apply() {
      _automateAttendance = cfg.selfServiceAttendance;
      _useLocationForAttendance = cfg.needLocation;
      _firmLocationLatLng = cfg.firmLocationLatLon;
      _maxDistanceController.text = (cfg.maxDistanceAllowed ?? 100).toString();
      _selectedFirmAddress = cfg.selectedFirmAddress;
      _allowOutsideMaxDistance = cfg.allowOutsideMaxDistance;
      _useQrCode = cfg.useQr;
      _enableFieldAttendance = cfg.fieldAttendance;
      _fieldAttendanceUserIds = _decodeIds(cfg.eligableUserForField);
      _enableOtpAttendance = cfg.otpAttendance;
      _otpRecipient = cfg.otpRecepentType ?? 'admin_only';
      _otpCustomUserIds = _decodeIds(cfg.customUsersForOtp);
      if (_otpRecipient == 'custom_user' && _otpCustomUserIds.isEmpty) {
        _otpCustomUserIds = DashboardCache.users
            .where((u) => u.admin == true && !u.terminated)
            .map((u) => u.id)
            .toSet();
      }
      _otpValidityMinutes = cfg.otpValidityDuration ?? 5;
      _enforceCheckInTime = cfg.setCheckinTimeGlobal;
      _enforceCheckOutTime = cfg.setCheckoutTimeGlobal;
      _allowCheckin = cfg.allowCheckin;
      _checkinGraceController.text = cfg.checkinGraceMinutes.toString();
      _deductOnAbsent = cfg.deductOnAbsent;
      _absentDeductionType = cfg.absentDeductionType;
      // Never overwrite the amount while the user is still typing it.
      if (!_absentCustomDeductionFocusNode.hasFocus) {
        _absentCustomDeductionController.text =
            cfg.absentCustomDeductionAmount != null
                ? cfg.absentCustomDeductionAmount!.toStringAsFixed(0)
                : '';
      }
      _absentDeductionAssignmentType = cfg.absentDeductionAssignmentType;
      _absentDeductionCustomAssignedTo = _decodeIds(cfg.absentDeductionCustomAssignedTo);
      final days = _decodeWorkingDays(cfg.workingDays);
      if (days.isNotEmpty) {
        _workingDays = days;
        for (int i = 0; i < _workingDays.length && i < 7; i++) {
          _workingDayTimeControllers[i][0].text = _fmtTime12(_workingDays[i]['from'] as String? ?? '10:00');
          _workingDayTimeControllers[i][1].text = _fmtTime12(_workingDays[i]['to'] as String? ?? '18:00');
        }
        _sameAsMonday = _areAllDaysSameAsMonday();
      }
    }

    // If already mounted (called from listener), trigger rebuild.
    // If called from initState, just set fields directly — build() will read them.
    if (mounted) {
      setState(apply);
    } else {
      apply();
    }
  }

  static Set<String> _decodeIds(String? json) {
    if (json == null || json.isEmpty || json == '[]') return {};
    try {
      final list = jsonDecode(json);
      if (list is List) return list.cast<String>().toSet();
    } catch (_) {}
    return {};
  }

  String _id() => DashboardCache.attendanceConfig?.id ?? const Uuid().v4();

  Future<void> _saveConfig() async {
    if (!Globals.checkInternetWithToast()) return;
    _isSaving = true;
    try {
      final firmId = Globals.firmDetails?.id;
      await LocalToCloud.saveAttendanceConfig({
        'id': _id(),
        'firm_id': firmId,
        'self_service_attendance': _automateAttendance,
        'set_checkin_time_global': _enforceCheckInTime,
        'set_checkout_time_global': _enforceCheckOutTime,
        'checkin_grace_minutes': int.tryParse(_checkinGraceController.text.trim()) ?? 0,
        'need_location': _useLocationForAttendance,
        'firm_location_lat_lon': _firmLocationLatLng,
        'max_distance_allowed':
            int.tryParse(_maxDistanceController.text) ?? 100,
        'selected_firm_address': _selectedFirmAddress,
        'allow_outside_max_distance': _allowOutsideMaxDistance,
        'allow_checkin': _allowCheckin,
        'use_qr': _useQrCode,
        'otp_attendance': _enableOtpAttendance,
        'otp_recepent_type': _otpRecipient,
        'custom_users_for_otp': _otpCustomUserIds.toList(),
        'otp_validity_duration': _otpValidityMinutes,
        'field_attendance': _enableFieldAttendance,
        'eligable_user_for_field': _fieldAttendanceUserIds.toList(),
        'deduct_on_absent': _deductOnAbsent,
        'absent_deduction_type': _absentDeductionType,
        'absent_custom_deduction_amount':
            double.tryParse(_absentCustomDeductionController.text.trim()),
        'absent_deduction_assignment_type': _absentDeductionAssignmentType,
        'absent_deduction_custom_assigned_to':
            _absentDeductionAssignmentType == 'custom' ? _absentDeductionCustomAssignedTo.toList() : [],
        'working_days': _workingDays,
      });
    } finally {
      _isSaving = false;
    }
  }

  void _onMaxDistanceFocusChanged() {
    if (!_maxDistanceFocusNode.hasFocus) {
      _saveConfig();
    }
  }

  void _onCheckinGraceFocusChanged() {
    if (!_checkinGraceFocusNode.hasFocus) {
      _saveConfig();
    }
  }

  void _onAbsentCustomDeductionFocusChanged() {
    if (!_absentCustomDeductionFocusNode.hasFocus) {
      _saveConfig();
    }
  }

  @override
  void dispose() {
    DashboardCache.attendanceConfigNotifier.removeListener(_onConfigChanged);
    _maxDistanceFocusNode.removeListener(_onMaxDistanceFocusChanged);
    _checkinGraceFocusNode.removeListener(_onCheckinGraceFocusChanged);
    _absentCustomDeductionFocusNode.removeListener(
      _onAbsentCustomDeductionFocusChanged,
    );
    if (_deductOnAbsent && _absentDeductionType == 'custom') {
      final entered =
          double.tryParse(_absentCustomDeductionController.text.trim());
      if (entered == null) {
        // Nothing entered — fall back to the per-day salary calculation.
        _absentDeductionType = 'per_day_salary';
        _saveConfig();
      } else if (entered !=
          DashboardCache.attendanceConfig?.absentCustomDeductionAmount) {
        // Flush an amount that was typed but never committed because the
        // field kept focus right up to the panel closing.
        _saveConfig();
      }
    }
    _maxDistanceController.dispose();
    _maxDistanceFocusNode.dispose();
    _checkinGraceController.dispose();
    _checkinGraceFocusNode.dispose();
    _absentCustomDeductionController.dispose();
    _absentCustomDeductionFocusNode.dispose();
    for (final pair in _workingDayTimeControllers) {
      pair[0].dispose();
      pair[1].dispose();
    }
    super.dispose();
  }

  Widget _buildOfficeHoursSection(BuildContext context, ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingRow(
          label: 'Enable Check-In Time',
          subtitle: 'Use the working-day start time as the scheduled check-in time',
          trailing: ValueListenableBuilder<bool>(
            valueListenable: Globals.internet,
            builder: (context, isOnline, _) => _AdaptiveToggle(
              value: _enforceCheckInTime,
              isOnline: isOnline,
              onChanged: (v) {
                setState(() {
                  _enforceCheckInTime = v;
                  if (!v) {
                    _enforceCheckOutTime = false;
                  }
                });
                _saveConfig();
              },
            ),
          ),
        ),
        if (_enforceCheckInTime) ...[
          const SizedBox(height: 12),
          Divider(color: colorScheme.outline.withValues(alpha: 0.5), height: 1),
          const SizedBox(height: 12),
          _SettingRow(
            label: 'Grace Period (minutes)',
            subtitle: 'Max minutes after check-in time an employee can still check in',
            trailing: SizedBox(
              width: 100,
              child: TextField(
                selectAllOnFocus: false,
                controller: _checkinGraceController,
                focusNode: _checkinGraceFocusNode,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
                decoration: InputDecoration(
                  suffixText: 'min',
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: colorScheme.outline)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: colorScheme.outline)),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: colorScheme.primary, width: 1.5)),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Divider(color: colorScheme.outline.withValues(alpha: 0.5), height: 1),
          const SizedBox(height: 12),
          _SettingRow(
            label: 'Allow Check-In After Grace Period',
            subtitle: 'When off, employees cannot mark check-in once the grace period has passed',
            trailing: ValueListenableBuilder<bool>(
              valueListenable: Globals.internet,
              builder: (context, isOnline, _) => _AdaptiveToggle(
                value: _allowCheckin,
                isOnline: isOnline,
                onChanged: (v) {
                  setState(() => _allowCheckin = v);
                  _saveConfig();
                },
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Divider(color: colorScheme.outline.withValues(alpha: 0.5), height: 1),
        const SizedBox(height: 12),
        _SettingRow(
          label: 'Enable Check-Out Time',
          subtitle: 'Use the working-day end time as the scheduled check-out time',
          trailing: ValueListenableBuilder<bool>(
            valueListenable: Globals.internet,
            builder: (context, isOnline, _) => _AdaptiveToggle(
              value: _enforceCheckOutTime,
              isOnline: isOnline,
              onChanged: (v) {
                if (v && !_enforceCheckInTime) {
                  ToastService.show(
                    'Enable check-in time first before enabling check-out time',
                    type: ToastType.error,
                  );
                  return;
                }
                setState(() => _enforceCheckOutTime = v);
                _saveConfig();
              },
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final asSheet = widget.asBottomSheet;

    return SafeArea(
      top: !asSheet,
      child: Container(
        width: asSheet ? double.infinity : 480,
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: asSheet
              ? const BorderRadius.vertical(top: Radius.circular(20))
              : const BorderRadius.only(
                  topLeft: Radius.circular(12),
                  bottomLeft: Radius.circular(12),
                ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (asSheet)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 10, bottom: 2),
                alignment: Alignment.center,
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colorScheme.onSurface.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            // ── Header ──────────────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: colorScheme.outline.withValues(alpha: 0.6),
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
                          color: colorScheme.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          Icons.settings_rounded,
                          color: colorScheme.primary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Attendance Configuration',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'Manage attendance tracking settings',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                    tooltip: 'Close',
                  ),
                ],
              ),
            ),

            // ── Body ────────────────────────────────────────────────────────
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _ExpandableSection(
                      title: 'Working Days & Hours',
                      icon: Icons.calendar_month_rounded,
                      subtitle: 'Set working days and hours for attendance tracking',
                      isExpanded: _workingDaysExpanded,
                      onToggle: () => setState(
                        () => _workingDaysExpanded = !_workingDaysExpanded,
                      ),
                      child: _buildWorkingDaysSection(context, theme, colorScheme),
                    ),
                    const SizedBox(height: 12),
                    _ExpandableSection(
                      title: 'Self-Service Attendance',
                      icon: Icons.fingerprint_rounded,
                      subtitle: 'Configure employee self check-in options',
                      isExpanded: _selfServiceExpanded,
                      onToggle: () => setState(
                        () => _selfServiceExpanded = !_selfServiceExpanded,
                      ),
                      child: _buildSelfServiceContent(context, theme, colorScheme),
                    ),
                    const SizedBox(height: 12),
                    _ExpandableSection(
                      title: 'Absent Configuration',
                      icon: Icons.person_off_outlined,
                      subtitle: 'Configure salary deduction when an employee is absent',
                      isExpanded: _absentExpanded,
                      onToggle: () => setState(
                        () => _absentExpanded = !_absentExpanded,
                      ),
                      child: _buildAbsentConfigSection(context, theme, colorScheme),
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWorkingDaysSection(BuildContext context, ThemeData theme, ColorScheme colorScheme) {
    return SectionCard(
      title: 'Working Days & Hours',
      icon: Icons.calendar_month_rounded,
      children: [
        Text(
          'Select working days and set working hours. Used to determine attendance and absent calculations.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '$_selectedWorkingDaysCount of 7 days selected',
          style: theme.textTheme.bodySmall?.copyWith(
            color: _selectedWorkingDaysCount >= 5 ? colorScheme.tertiary : colorScheme.error,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        ValueListenableBuilder<bool>(
          valueListenable: Globals.internet,
          builder: (context, isOnline, _) {
            return InkWell(
              onTap: () {
                if (!isOnline) {
                  Globals.checkInternetWithToast();
                  return;
                }
                _onSameAsMondayChanged(!_sameAsMonday);
              },
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: Checkbox(
                        value: _sameAsMonday,
                        onChanged: (val) {
                          if (!isOnline) {
                            Globals.checkInternetWithToast();
                            return;
                          }
                          _onSameAsMondayChanged(val);
                        },
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4),
                        ),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                        activeColor: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Mark all days same as Monday',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 12),
        ...List.generate(_workingDays.length, (index) {
          final day = _workingDays[index];
          final isSelected = day['selected'] as bool;
          final dayName = _dayNames[index];
          return ValueListenableBuilder<bool>(
            valueListenable: Globals.internet,
            builder: (context, isOnline, _) {
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isSelected
                        ? colorScheme.primary.withValues(alpha: 0.4)
                        : colorScheme.outline.withValues(alpha: 0.3),
                  ),
                  color: isSelected ? colorScheme.primary.withValues(alpha: 0.04) : null,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            dayName,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: isSelected
                                  ? colorScheme.onSurface
                                  : colorScheme.onSurface.withValues(alpha: 0.5),
                            ),
                          ),
                        ),
                        Transform.scale(
                          scale: 0.85,
                          child: Switch.adaptive(
                            value: isSelected,
                            activeTrackColor: isOnline ? colorScheme.tertiary : colorScheme.outline,
                            onChanged: isOnline
                                ? (val) {
                                    setState(() => _workingDays[index]['selected'] = val);
                                    _saveConfig();
                                  }
                                : (_) => Globals.checkInternetWithToast(),
                          ),
                        ),
                      ],
                    ),
                    if (isSelected) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: CustomTextField(
                              controller: _workingDayTimeControllers[index][0],
                              title: 'From',
                              hintText: 'From',
                              readOnly: true,
                              validate: false,
                              showTrailingIcon: true,
                              trailingIcon: Icons.access_time_rounded,
                              onTap: () => _selectWorkingDayTime(index, isFrom: true),
                              fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
                              borderColor: colorScheme.outline.withValues(alpha: 0.5),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: CustomTextField(
                              controller: _workingDayTimeControllers[index][1],
                              title: 'To',
                              hintText: 'To',
                              readOnly: true,
                              validate: false,
                              showTrailingIcon: true,
                              trailingIcon: Icons.access_time_rounded,
                              onTap: () => _selectWorkingDayTime(index, isFrom: false),
                              fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
                              borderColor: colorScheme.outline.withValues(alpha: 0.5),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              );
            },
          );
        }),
      ],
    );
  }

  Widget _buildSelfServiceContent(BuildContext context, ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: 'Self-Service Attendance',
          icon: Icons.fingerprint_rounded,
          children: [
            _SettingRow(
              label: 'Enable Employee Self-Check-In',
              subtitle: 'Allow employees to mark their own attendance autonomously. Enabling this unlocks location, QR, and OTP verification options below.',
              trailing: ValueListenableBuilder<bool>(
                valueListenable: Globals.internet,
                builder: (context, isOnline, _) => _AdaptiveToggle(
                  value: _automateAttendance,
                  isOnline: isOnline,
                  onChanged: (v) { setState(() => _automateAttendance = v); _saveConfig(); },
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.orange.withValues(alpha: 0.3)),
              ),
              child: Row(children: [
                Icon(Icons.info_outline_rounded, size: 16, color: Colors.orange.shade700),
                const SizedBox(width: 8),
                Expanded(child: Text(
                  'Self attendance will only be available to employees who are users.',
                  style: theme.textTheme.bodySmall?.copyWith(color: Colors.orange.shade800, fontSize: 12),
                )),
              ]),
            ),
          ],
        ),
        if (_automateAttendance) ...[
          const SizedBox(height: 16),
          SectionCard(
            title: 'Attendance Times',
            icon: Icons.schedule_rounded,
            children: [
              _buildOfficeHoursSection(context, theme, colorScheme),
            ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Location Settings',
            icon: Icons.location_on_outlined,
            children: [
              _SettingRow(
                label: 'Need Location for Attendance',
                subtitle: 'Require employees to share location when marking attendance',
                trailing: ValueListenableBuilder<bool>(
                  valueListenable: Globals.internet,
                  builder: (context, isOnline, _) => _AdaptiveToggle(
                    value: _useLocationForAttendance,
                    isOnline: isOnline,
                    onChanged: (v) async {
                      if (v && _firmLocationLatLng == null) {
                        final picked = await showLocationPicker(context);
                        if (!mounted) return;
                        if (picked == null) { ToastService.show('Please add firm location to enable this setting', type: ToastType.error); return; }
                        setState(() { _firmLocationLatLng = '{"lat":${picked.latitude},"lng":${picked.longitude}}'; _selectedFirmAddress = picked.address; });
                      }
                      setState(() => _useLocationForAttendance = v);
                      _saveConfig();
                    },
                  ),
                ),
              ),
              if (_useLocationForAttendance) ...[
                const SizedBox(height: 12),
                Divider(color: colorScheme.outline.withValues(alpha: 0.5), height: 1),
                const SizedBox(height: 12),
                _SettingRow(
                  label: 'Firm Location',
                  subtitle: 'Set the registered office location for attendance tracking',
                  trailing: TextButton.icon(
                    onPressed: () async {
                      final picked = await showLocationPicker(context);
                      if (picked != null && mounted) {
                        setState(() { _firmLocationLatLng = '{"lat":${picked.latitude},"lng":${picked.longitude}}'; _selectedFirmAddress = picked.address; });
                        _saveConfig();
                      }
                    },
                    icon: const Icon(Icons.edit_location_alt_outlined, size: 16),
                    label: Text(_firmLocationLatLng != null ? 'Change Location' : 'Set Location'),
                    style: TextButton.styleFrom(
                      foregroundColor: _firmLocationLatLng != null ? colorScheme.onPrimary : colorScheme.primary,
                      backgroundColor: _firmLocationLatLng != null ? colorScheme.primary : null,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    ),
                  ),
                ),
                if (_selectedFirmAddress != null && _selectedFirmAddress!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(color: colorScheme.primary.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(8), border: Border.all(color: colorScheme.primary.withValues(alpha: 0.2))),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.location_on_rounded, size: 16, color: colorScheme.primary),
                      const SizedBox(width: 8),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Selected Address', style: theme.textTheme.labelSmall?.copyWith(color: colorScheme.primary, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(_selectedFirmAddress!, style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
                      ])),
                    ]),
                  ),
                ],
                const SizedBox(height: 12),
                Divider(color: colorScheme.outline.withValues(alpha: 0.5), height: 1),
                const SizedBox(height: 12),
                _SettingRow(
                  label: 'Max Distance from Office',
                  subtitle: 'Maximum allowed distance (in meters) for valid attendance',
                  trailing: SizedBox(width: 100, child: TextField(
                    selectAllOnFocus: false,
                    controller: _maxDistanceController,
                    focusNode: _maxDistanceFocusNode,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                    decoration: InputDecoration(
                      suffixText: 'm',
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: colorScheme.outline)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: colorScheme.outline)),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: colorScheme.primary, width: 1.5)),
                    ),
                  )),
                ),
                const SizedBox(height: 12),
                Divider(color: colorScheme.outline.withValues(alpha: 0.5), height: 1),
                const SizedBox(height: 12),
                _SettingRow(
                  label: 'Allow Outside Max Distance',
                  subtitle: 'Permit attendance even when employee is beyond the max distance limit',
                  trailing: ValueListenableBuilder<bool>(valueListenable: Globals.internet,
                    builder: (context, isOnline, _) => _AdaptiveToggle(value: _allowOutsideMaxDistance, isOnline: isOnline,
                      onChanged: (v) { setState(() => _allowOutsideMaxDistance = v); _saveConfig(); }),
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(color: Colors.orange.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.orange.withValues(alpha: 0.3))),
                  child: Row(children: [
                    Icon(Icons.info_outline_rounded, size: 16, color: Colors.orange.shade700),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Max distance will not be applied for field reports.', style: theme.textTheme.bodySmall?.copyWith(color: Colors.orange.shade800, fontSize: 12))),
                  ]),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'QR Code Settings',
            icon: Icons.qr_code_rounded,
            children: [
              _SettingRow(
                label: 'Use QR Code for Attendance',
                subtitle: 'Employees scan a QR code to mark their attendance',
                trailing: ValueListenableBuilder<bool>(valueListenable: Globals.internet,
                  builder: (context, isOnline, _) => _AdaptiveToggle(value: _useQrCode, isOnline: isOnline,
                    onChanged: (v) { setState(() => _useQrCode = v); _saveConfig(); }),
                ),
              ),
              if (_useQrCode) ...[
                const SizedBox(height: 16),
                Divider(color: colorScheme.outline.withValues(alpha: 0.5), height: 1),
                const SizedBox(height: 16),
                Center(child: Column(children: [
                  Container(
                    width: 200, height: 200, padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: colorScheme.primary.withValues(alpha: 0.25), width: 1.5),
                      boxShadow: [BoxShadow(color: colorScheme.primary.withValues(alpha: 0.08), blurRadius: 20, spreadRadius: 2)]),
                    child: Stack(alignment: Alignment.center, children: [
                      QrImageView(data: Globals.firmDetails?.id ?? '', version: QrVersions.auto, size: 176, backgroundColor: Colors.white,
                        eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
                        dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
                        errorStateBuilder: (cxt, err) => Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.error_outline, color: colorScheme.error, size: 40),
                          const SizedBox(height: 8),
                          Text('Error generating QR', style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.error)),
                        ]))),
                      Container(width: 40, height: 40, padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8),
                          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 4)]),
                        child: Image.asset('lib/logo/Avdok_light_mode.png', fit: BoxFit.contain)),
                    ]),
                  ),
                  const SizedBox(height: 10),
                  Text('Scan to Mark Attendance', style: theme.textTheme.labelMedium?.copyWith(color: colorScheme.onSurfaceVariant)),
                  const SizedBox(height: 4),
                  Text('Scanning this code will verify attendance for this firm', style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant), textAlign: TextAlign.center),
                  const SizedBox(height: 6),
                  ElevatedButton.icon(
                    onPressed: _isDownloadingQr ? null : () async {
                      setState(() => _isDownloadingQr = true);
                      final path = await downloadAttendanceQrPdf();
                      if (mounted) {
                        setState(() => _isDownloadingQr = false);
                        if (path != null) { ToastService.show('QR PDF downloaded successfully', type: ToastType.success); }
                        else { ToastService.show('Failed to download QR PDF', type: ToastType.error); }
                      }
                    },
                    icon: _isDownloadingQr ? SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.5, color: colorScheme.onPrimary)) : const Icon(Icons.download_rounded, size: 16),
                    label: Text(_isDownloadingQr ? 'Downloading...' : 'Download QR'),
                    style: ElevatedButton.styleFrom(backgroundColor: colorScheme.primary, foregroundColor: colorScheme.onPrimary,
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                  ),
                  if (!_useLocationForAttendance) ...[
                    const SizedBox(height: 16),
                    Container(padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: colorScheme.tertiaryContainer.withValues(alpha: 0.3), borderRadius: BorderRadius.circular(8), border: Border.all(color: colorScheme.tertiary.withValues(alpha: 0.3))),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(Icons.lightbulb_outline_rounded, size: 18, color: colorScheme.tertiary),
                        const SizedBox(width: 10),
                        Expanded(child: Text('We recommend enabling Location Settings along with QR attendance for more accurate attendance tracking.',
                            style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant, height: 1.4))),
                      ]),
                    ),
                  ],
                ])),
              ],
            ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'OTP Attendance Settings',
            icon: Icons.pin_outlined,
            children: [
              _SettingRow(
                label: 'Enable OTP Attendance',
                subtitle: 'An OTP will be sent to the selected recipient via notification to verify attendance',
                trailing: ValueListenableBuilder<bool>(valueListenable: Globals.internet,
                  builder: (context, isOnline, _) => _AdaptiveToggle(value: _enableOtpAttendance, isOnline: isOnline,
                    onChanged: (v) { setState(() => _enableOtpAttendance = v); _saveConfig(); }),
                ),
              ),
              if (_enableOtpAttendance) ...[
                const SizedBox(height: 12),
                Divider(color: colorScheme.outline.withValues(alpha: 0.5), height: 1),
                const SizedBox(height: 12),
                Text('Select OTP Recipient', style: theme.textTheme.labelLarge?.copyWith(color: colorScheme.onSurface)),
                const SizedBox(height: 4),
                Text('Choose who receives the OTP for attendance verification', style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
                const SizedBox(height: 12),
                _OtpRecipientSelector(
                  selected: _otpRecipient,
                  onChanged: (v) {
                    setState(() { _otpRecipient = v; if (v == 'custom_user') { _otpCustomUserIds = DashboardCache.users.where((u) => u.admin == true && !u.terminated).map((u) => u.id).toSet(); } });
                    _saveConfig();
                  },
                  selectedUserIds: _otpCustomUserIds,
                  onUsersChanged: (v) { setState(() => _otpCustomUserIds = v); _saveConfig(); },
                ),
                const SizedBox(height: 16),
                Divider(color: colorScheme.outline.withValues(alpha: 0.5), height: 1),
                const SizedBox(height: 16),
                Text('OTP Validity Duration', style: theme.textTheme.labelLarge?.copyWith(color: colorScheme.onSurface)),
                const SizedBox(height: 4),
                Text('Choose how long the OTP remains valid', style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
                const SizedBox(height: 12),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
                    onTap: _otpValidityMinutes > 5 ? () { setState(() => _otpValidityMinutes--); _saveConfig(); } : null,
                    child: Container(padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: _otpValidityMinutes > 5 ? colorScheme.primary.withValues(alpha: 0.1) : colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: _otpValidityMinutes > 5 ? colorScheme.primary.withValues(alpha: 0.3) : colorScheme.outline.withValues(alpha: 0.3))),
                      child: Icon(Icons.remove_rounded, size: 20, color: _otpValidityMinutes > 5 ? colorScheme.primary : colorScheme.onSurfaceVariant.withValues(alpha: 0.4))),
                  )),
                  const SizedBox(width: 16),
                  Container(width: 70, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: colorScheme.outline)),
                    child: Text('$_otpValidityMinutes', textAlign: TextAlign.center, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold, color: colorScheme.onSurface))),
                  const SizedBox(width: 4),
                  Text('min', style: theme.textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant)),
                  const SizedBox(width: 16),
                  MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
                    onTap: _otpValidityMinutes < 15 ? () { setState(() => _otpValidityMinutes++); _saveConfig(); } : null,
                    child: Container(padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: _otpValidityMinutes < 15 ? colorScheme.primary.withValues(alpha: 0.1) : colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: _otpValidityMinutes < 15 ? colorScheme.primary.withValues(alpha: 0.3) : colorScheme.outline.withValues(alpha: 0.3))),
                      child: Icon(Icons.add_rounded, size: 20, color: _otpValidityMinutes < 15 ? colorScheme.primary : colorScheme.onSurfaceVariant.withValues(alpha: 0.4))),
                  )),
                ]),
                const SizedBox(height: 4),
                Text('Min: 5 min, Max: 15 min', style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant), textAlign: TextAlign.center),
                const SizedBox(height: 16),
                Divider(color: colorScheme.outline.withValues(alpha: 0.5), height: 1),
                const SizedBox(height: 16),
                Text('Notification Preview', style: theme.textTheme.labelLarge?.copyWith(color: colorScheme.onSurface)),
                const SizedBox(height: 8),
                Container(
                  width: 220,
                  decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(24),
                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.3), blurRadius: 15, spreadRadius: 2)]),
                  child: Column(children: [
                    Container(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        Text(DateFormat('h:mm').format(DateTime.now()), style: theme.textTheme.labelSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w600)),
                        Row(children: [
                          Row(crossAxisAlignment: CrossAxisAlignment.end,
                            children: List.generate(4, (i) => Container(width: 3, height: 4+(i*2), margin: const EdgeInsets.only(right: 1),
                              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(0.5))))),
                          const SizedBox(width: 6),
                          const Icon(Icons.wifi, color: Colors.white, size: 14),
                          const SizedBox(width: 6),
                          Container(width: 22, height: 11,
                            decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 1), borderRadius: BorderRadius.circular(2)),
                            child: Row(children: [Container(width: 16, height: 9, margin: const EdgeInsets.all(1),
                              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(1)))])),
                          Container(width: 2, height: 5, margin: const EdgeInsets.only(left: 1),
                            decoration: const BoxDecoration(color: Colors.white,
                              borderRadius: BorderRadius.only(topRight: Radius.circular(1), bottomRight: Radius.circular(1)))),
                        ]),
                      ])),
                    Padding(padding: const EdgeInsets.symmetric(vertical: 20), child: Column(children: [
                      Text(DateFormat('h:mm').format(DateTime.now()), style: theme.textTheme.headlineLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w300)),
                      const SizedBox(height: 2),
                      Text(DateFormat('EEEE, MMMM d').format(DateTime.now()), style: theme.textTheme.bodySmall?.copyWith(color: Colors.white.withValues(alpha: 0.8))),
                    ])),
                    Container(margin: const EdgeInsets.fromLTRB(10,0,10,10), padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.95), borderRadius: BorderRadius.circular(16)),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Container(width: 32, height: 32, clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(borderRadius: BorderRadius.circular(8)),
                          child: Image.asset('lib/logo/Avdok_light_mode.png', fit: BoxFit.cover)),
                        const SizedBox(width: 10),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                            Text('AVDOK', style: theme.textTheme.labelSmall?.copyWith(color: Colors.black87, fontWeight: FontWeight.w600, fontSize: 11)),
                            Text('now', style: theme.textTheme.labelSmall?.copyWith(color: Colors.black54, fontSize: 10)),
                          ]),
                          const SizedBox(height: 2),
                          Text('Attendance Verification', style: theme.textTheme.labelSmall?.copyWith(color: Colors.black, fontWeight: FontWeight.w600, fontSize: 12)),
                          const SizedBox(height: 1),
                          Text('John Doe sent an OTP request for attendance check-in. OTP - 123456. Valid upto $_otpValidityMinutes min',
                            style: theme.textTheme.labelSmall?.copyWith(color: Colors.black87, fontSize: 10, height: 1.3),
                            maxLines: 3, overflow: TextOverflow.ellipsis),
                        ])),
                      ])),
                    Container(margin: const EdgeInsets.only(bottom: 8), width: 100, height: 4,
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.3), borderRadius: BorderRadius.circular(2))),
                  ]),
                ),
                const SizedBox(height: 16),
                Container(width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(color: Colors.orange.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.orange.withValues(alpha: 0.3))),
                  child: Row(children: [
                    Icon(Icons.info_outline_rounded, size: 16, color: Colors.orange.shade700),
                    const SizedBox(width: 8),
                    Expanded(child: Text('• If attendance is marked by scanning QR code, OTP verification will not be required.\n• Desktop and web check-ins will always require OTP verification.',
                      style: theme.textTheme.bodySmall?.copyWith(color: Colors.orange.shade800, fontSize: 12, height: 1.4))),
                  ]),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Field Attendance',
            icon: Icons.map_outlined,
            children: [
              _SettingRow(
                label: 'Enable Field Attendance',
                subtitle: 'Allow selected employees to mark attendance from the field',
                trailing: ValueListenableBuilder<bool>(valueListenable: Globals.internet,
                  builder: (context, isOnline, _) => _AdaptiveToggle(value: _enableFieldAttendance, isOnline: isOnline,
                    onChanged: (v) { setState(() => _enableFieldAttendance = v); _saveConfig(); }),
                ),
              ),
              if (_enableFieldAttendance) ...[
                const SizedBox(height: 12),
                Divider(color: colorScheme.outline.withValues(alpha: 0.5), height: 1),
                const SizedBox(height: 12),
                if (!_useLocationForAttendance) ...[
                  Container(padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: colorScheme.tertiaryContainer.withValues(alpha: 0.3), borderRadius: BorderRadius.circular(8), border: Border.all(color: colorScheme.tertiary.withValues(alpha: 0.3))),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.lightbulb_outline_rounded, size: 18, color: colorScheme.tertiary),
                      const SizedBox(width: 10),
                      Expanded(child: Text('We recommend enabling Location for Attendance for better field tracking accuracy.',
                          style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant, height: 1.4))),
                    ]),
                  ),
                  const SizedBox(height: 12),
                ],
                StreamBuilder<(List<AppUser>, List<DesignationData>)>(
                  stream: CombineLatestStream.combine2(UserService.streamUsers(), DesignationService.streamDesignations(), (a, b) => (a, b)),
                  builder: (context, snapshot) {
                    final users = (snapshot.data?.$1 ?? DashboardCache.users).where((u) => !u.terminated && u.isUser == true).toList();
                    final designations = snapshot.data?.$2 ?? [];
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        Text('Eligible Employees', style: theme.textTheme.labelLarge?.copyWith(color: colorScheme.onSurface)),
                        Row(children: [
                          TextButton(
                            onPressed: () { setState(() => _fieldAttendanceUserIds = users.map((u) => u.id).toSet()); _saveConfig(); },
                            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                            child: Text('Select All', style: theme.textTheme.labelSmall?.copyWith(color: colorScheme.primary)),
                          ),
                          Text('/', style: theme.textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant)),
                          TextButton(
                            onPressed: () { setState(() => _fieldAttendanceUserIds = {}); _saveConfig(); },
                            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                            child: Text('Deselect All', style: theme.textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant)),
                          ),
                        ]),
                      ]),
                      const SizedBox(height: 8),
                      if (users.isEmpty)
                        Padding(padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text('No employees found', style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)))
                      else
                        ...users.map((user) {
                          final selected = _fieldAttendanceUserIds.contains(user.id);
                          return MouseRegion(cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              onTap: () { setState(() { if (selected) { _fieldAttendanceUserIds.remove(user.id); } else { _fieldAttendanceUserIds.add(user.id); } }); _saveConfig(); },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 120),
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: selected ? colorScheme.primary.withValues(alpha: 0.07) : Colors.transparent,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: selected ? colorScheme.primary.withValues(alpha: 0.4) : colorScheme.outline.withValues(alpha: 0.4))),
                                child: Row(children: [
                                  Icon(selected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, size: 18,
                                    color: selected ? colorScheme.primary : colorScheme.onSurfaceVariant),
                                  const SizedBox(width: 10),
                                  CircleAvatar(radius: 16,
                                    backgroundColor: colorScheme.primary.withValues(alpha: 0.1),
                                    backgroundImage: user.userImage != null && user.userImage!.isNotEmpty ? storageImageProvider(user.userImage!) : null,
                                    child: user.userImage == null || user.userImage!.isEmpty ? Icon(Icons.person, size: 16, color: colorScheme.primary) : null),
                                  const SizedBox(width: 10),
                                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(user.name ?? user.email ?? user.id,
                                      style: theme.textTheme.bodyMedium?.copyWith(color: selected ? colorScheme.primary : colorScheme.onSurface, fontWeight: selected ? FontWeight.w600 : FontWeight.normal)),
                                    Builder(builder: (_) {
                                      final dsgName = designations.where((d) => d.id == user.designationId).firstOrNull?.designationName;
                                      if (dsgName == null) return const SizedBox.shrink();
                                      return Container(margin: const EdgeInsets.only(top: 4),
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(color: Colors.purple.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.purple.withValues(alpha: 0.3))),
                                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                                          const Icon(Icons.work_outline, size: 11, color: Colors.purple),
                                          const SizedBox(width: 3),
                                          Text(dsgName, style: theme.textTheme.labelSmall?.copyWith(color: Colors.purple, fontWeight: FontWeight.w600)),
                                        ]));
                                    }),
                                  ])),
                                ]),
                              ),
                            ));
                        }),
                    ]);
                  },
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildAbsentConfigSection(BuildContext context, ThemeData theme, ColorScheme colorScheme) {
    return SectionCard(
      title: 'Absent Deduction',
      icon: Icons.money_off_rounded,
      children: [
        _SettingRow(
          label: 'Deduct salary on absent',
          subtitle: 'Deduct salary when an employee has no attendance record for a working day',
          trailing: ValueListenableBuilder<bool>(
            valueListenable: Globals.internet,
            builder: (context, isOnline, _) => _AdaptiveToggle(
              value: _deductOnAbsent, isOnline: isOnline,
              onChanged: (v) { setState(() => _deductOnAbsent = v); _saveConfig(); },
            ),
          ),
        ),
        if (_deductOnAbsent) ...[
          const SizedBox(height: 14),
          Divider(color: colorScheme.outline.withValues(alpha: 0.5), height: 1),
          const SizedBox(height: 14),
          Text('Apply for Employee', style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: colorScheme.onSurface)),
          const SizedBox(height: 2),
          Text('Choose which employees are subject to absent deduction', style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5))),
          const SizedBox(height: 8),
          _AbsentAssignmentToggleTabs(
            selected: _absentDeductionAssignmentType,
            theme: theme,
            cs: colorScheme,
            onChanged: (v) { setState(() => _absentDeductionAssignmentType = v); _saveConfig(); },
          ),
          if (_absentDeductionAssignmentType == 'custom') ...[
            const SizedBox(height: 12),
            _AbsentEmployeeMultiSelect(
              selectedIds: _absentDeductionCustomAssignedTo,
              theme: theme,
              cs: colorScheme,
              onChanged: (v) { setState(() => _absentDeductionCustomAssignedTo = v); _saveConfig(); },
            ),
          ],
          const SizedBox(height: 14),
          Divider(color: colorScheme.outline.withValues(alpha: 0.5), height: 1),
          const SizedBox(height: 14),
          Text('Amount to deduct', style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: colorScheme.onSurface)),
          const SizedBox(height: 2),
          Text('How the deduction is calculated per absent day', style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5))),
          const SizedBox(height: 8),
          CustomDropdown<String>(
            value: _absentDeductionType,
            hintText: 'Select deduction type',
            validate: false,
            fillColor: colorScheme.outline.withValues(alpha: 0.15),
            items: const [
              DropdownMenuItem(value: 'per_day_salary', child: Text('Per day salary')),
              DropdownMenuItem(value: 'custom', child: Text('Custom amount')),
            ],
            onChanged: (v) { if (v != null) setState(() => _absentDeductionType = v); _saveConfig(); },
          ),
          if (_absentDeductionType == 'custom') ...[
            const SizedBox(height: 12),
            CustomTextField(
              controller: _absentCustomDeductionController,
              focusNode: _absentCustomDeductionFocusNode,
              hintText: 'Custom deduction amount per absent day',
              isOnlyNumber: true,
              showLeadingIcon: true,
              leadingIcon: Icons.currency_rupee_rounded,
              validate: false,
              fillColor: colorScheme.outline.withValues(alpha: 0.15),
            ),
          ],
        ],
      ],
    );
  }
}

// ── Helper Widgets ────────────────────────────────────────────────────────────

class _SettingRow extends StatelessWidget {
  final String label;
  final String subtitle;
  final Widget trailing;

  const _SettingRow({
    required this.label,
    required this.subtitle,
    required this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        trailing,
      ],
    );
  }
}

class _OtpRecipientOption {
  final String value;
  final String label;
  final String subtitle;
  final IconData icon;
  const _OtpRecipientOption(this.value, this.label, this.subtitle, this.icon);
}

class _OtpRecipientSelector extends StatefulWidget {
  final String selected;
  final ValueChanged<String> onChanged;
  final Set<String> selectedUserIds;
  final ValueChanged<Set<String>> onUsersChanged;

  static const _options = [
    _OtpRecipientOption(
      'admin_only',
      'Admin Only',
      'OTP sent to the firm administrator',
      Icons.admin_panel_settings_outlined,
    ),
    _OtpRecipientOption(
      'custom_user',
      'Custom User',
      'OTP sent to selected designated users',
      Icons.person_outlined,
    ),
    _OtpRecipientOption(
      'immediate_parent',
      'Immediate Parent User',
      'OTP sent to the employee\'s reporting manager',
      Icons.account_tree_outlined,
    ),
  ];

  const _OtpRecipientSelector({
    required this.selected,
    required this.onChanged,
    this.selectedUserIds = const {},
    required this.onUsersChanged,
  });

  @override
  State<_OtpRecipientSelector> createState() => _OtpRecipientSelectorState();
}

class _OtpRecipientSelectorState extends State<_OtpRecipientSelector> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ..._OtpRecipientSelector._options.map((opt) {
          final isSelected = widget.selected == opt.value;
          final isCustom = opt.value == 'custom_user';
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InkWell(
              onTap: () => widget.onChanged(opt.value),
              mouseCursor: SystemMouseCursors.click,
              borderRadius: BorderRadius.circular(10),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: isSelected
                      ? colorScheme.primary.withValues(alpha: 0.08)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isSelected
                        ? colorScheme.primary.withValues(alpha: 0.5)
                        : colorScheme.outline.withValues(alpha: 0.5),
                    width: isSelected ? 1.5 : 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          opt.icon,
                          size: 20,
                          color: isSelected
                              ? colorScheme.primary
                              : colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                opt.label,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: isSelected
                                      ? colorScheme.primary
                                      : colorScheme.onSurface,
                                ),
                              ),
                              Text(
                                opt.subtitle,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (isSelected)
                          Icon(
                            Icons.check_circle_rounded,
                            size: 18,
                            color: colorScheme.primary,
                          ),
                      ],
                    ),
                    if (isCustom && isSelected) ...[
                      const SizedBox(height: 10),
                      _buildUserDropdown(context),
                    ],
                  ],
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildUserDropdown(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final users =
        DashboardCache.users
            .where((u) => u.isUser == true && !u.terminated)
            .toList()
          ..sort((a, b) {
            if (a.admin == true && b.admin != true) return -1;
            if (a.admin != true && b.admin == true) return 1;
            return 0;
          });

    return StreamBuilder<List<DesignationData>>(
      stream: DesignationService.streamDesignations(),
      builder: (context, snapshot) {
        final designations = snapshot.data ?? [];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Select Users',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (users.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  'No employees found',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              ...users.map((user) {
                final selected = widget.selectedUserIds.contains(user.id);
                final dsgName = designations
                    .where((d) => d.id == user.designationId)
                    .firstOrNull
                    ?.designationName;
                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () {
                      final updated = Set<String>.from(widget.selectedUserIds);
                      if (selected) {
                        updated.remove(user.id);
                      } else {
                        updated.add(user.id);
                      }
                      widget.onUsersChanged.call(updated);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      margin: const EdgeInsets.only(bottom: 4),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? colorScheme.primary.withValues(alpha: 0.07)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: selected
                              ? colorScheme.primary.withValues(alpha: 0.4)
                              : colorScheme.outline.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            selected
                                ? Icons.check_box_rounded
                                : Icons.check_box_outline_blank_rounded,
                            size: 18,
                            color: selected
                                ? colorScheme.primary
                                : colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 8),
                          CircleAvatar(
                            radius: 13,
                            backgroundColor: colorScheme.primary.withValues(
                              alpha: 0.1,
                            ),
                            backgroundImage:
                                user.userImage != null &&
                                    user.userImage!.isNotEmpty
                                ? storageImageProvider(user.userImage!)
                                : null,
                            child:
                                user.userImage == null ||
                                    user.userImage!.isEmpty
                                ? Icon(
                                    Icons.person,
                                    size: 13,
                                    color: colorScheme.primary,
                                  )
                                : null,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  user.name ?? user.email ?? 'Unknown',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: selected
                                        ? colorScheme.primary
                                        : colorScheme.onSurface,
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (dsgName != null)
                                  Container(
                                    margin: const EdgeInsets.only(top: 3),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.purple.withValues(
                                        alpha: 0.1,
                                      ),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: Colors.purple.withValues(
                                          alpha: 0.3,
                                        ),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.work_outline,
                                          size: 11,
                                          color: Colors.purple,
                                        ),
                                        const SizedBox(width: 3),
                                        Text(
                                          dsgName,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: Colors.purple,
                                                fontWeight: FontWeight.w600,
                                                fontSize: 10,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
          ],
        );
      },
    );
  }
}

class _AdaptiveToggle extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool isOnline;

  const _AdaptiveToggle({
    required this.value,
    required this.onChanged,
    required this.isOnline,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Switch.adaptive(
        value: value,
        activeTrackColor: isOnline ? colorScheme.tertiary : colorScheme.outline,
        onChanged: isOnline
            ? onChanged
            : (_) => Globals.checkInternetWithToast(),
      ),
    );
  }
}

/// Opens [AttendanceConfiguration] as a right-to-left end-drawer.
void showAttendanceConfiguration(BuildContext context) {
  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Attendance Configuration',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, anim1, anim2) => Align(
      alignment: Alignment.centerRight,
      child: const AttendanceConfiguration(),
    ),
    transitionBuilder: (context, animation, secondary, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}

/// Opens [AttendanceConfiguration] as a bottom sheet, for phone layouts.
void showAttendanceConfigurationSheet(BuildContext context) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    // Fills all the height the sheet is allowed. `useSafeArea` already keeps
    // it clear of the status bar, so this leaves no extra gap on top.
    builder: (context) => const FractionallySizedBox(
      heightFactor: 1,
      child: AttendanceConfiguration(asBottomSheet: true),
    ),
  );
}

// ── _ExpandableSection ────────────────────────────────────────────────────────

class _ExpandableSection extends StatelessWidget {
  final String title;
  final IconData icon;
  final String subtitle;
  final bool isExpanded;
  final VoidCallback onToggle;
  final Widget child;

  const _ExpandableSection({
    required this.title,
    required this.icon,
    required this.subtitle,
    required this.isExpanded,
    required this.onToggle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isLight = cs.brightness == Brightness.light;

    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outline.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header / toggle row
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: onToggle,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(icon, color: cs.primary, size: 18),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: cs.onSurface,
                            ),
                          ),
                          Text(
                            subtitle,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    AnimatedRotation(
                      turns: isExpanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: (isLight ? Colors.black : Colors.white)
                              .withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Animated body
          AnimatedCrossFade(
            firstChild: const SizedBox(width: double.infinity, height: 0),
            secondChild: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Divider(color: cs.outline.withValues(alpha: 0.5), height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: child,
                ),
              ],
            ),
            crossFadeState: isExpanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 220),
            sizeCurve: Curves.easeOutCubic,
          ),
        ],
      ),
    );
  }
}

// ── _AbsentAssignmentToggleTabs ───────────────────────────────────────────────

class _AbsentAssignmentToggleTabs extends StatelessWidget {
  final String selected;
  final ThemeData theme;
  final ColorScheme cs;
  final ValueChanged<String> onChanged;

  const _AbsentAssignmentToggleTabs({
    required this.selected,
    required this.theme,
    required this.cs,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = cs.brightness == Brightness.light;

    Widget tab(String value, IconData icon, String label) {
      final isSel = selected == value;
      return Expanded(
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () => onChanged(value),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              decoration: BoxDecoration(
                color: isSel
                    ? (isLight ? Colors.black : Colors.white)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon,
                      size: 14,
                      color: isSel
                          ? (isLight ? Colors.white : Colors.black)
                          : cs.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(label,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: isSel
                                ? (isLight ? Colors.white : Colors.black)
                                : cs.onSurfaceVariant)),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cs.outline.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          tab('all', Icons.people_rounded, 'All'),
          tab('only_users', Icons.person_rounded, 'Only Users'),
          tab('custom', Icons.person_search_rounded, 'Custom'),
        ],
      ),
    );
  }
}

// ── _AbsentEmployeeMultiSelect ────────────────────────────────────────────────

class _AbsentEmployeeMultiSelect extends StatelessWidget {
  final Set<String> selectedIds;
  final ThemeData theme;
  final ColorScheme cs;
  final ValueChanged<Set<String>> onChanged;

  const _AbsentEmployeeMultiSelect({
    required this.selectedIds,
    required this.theme,
    required this.cs,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<(List<AppUser>, List<DesignationData>)>(
      stream: CombineLatestStream.combine2(
        UserService.streamUsers(),
        DesignationService.streamDesignations(),
        (a, b) => (a, b),
      ),
      builder: (context, snapshot) {
        final users = (snapshot.data?.$1 ?? DashboardCache.users)
            .where((u) => !u.terminated && u.isUser == true)
            .toList()
          ..sort((a, b) =>
              (a.name ?? a.email ?? a.id).compareTo(b.name ?? b.email ?? b.id));
        final designations = snapshot.data?.$2 ?? [];

        if (users.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text('No employees found',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant)),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Eligible Employees',
                    style: theme.textTheme.labelLarge
                        ?.copyWith(color: cs.onSurface)),
                Row(children: [
                  TextButton(
                    onPressed: () =>
                        onChanged(users.map((u) => u.id).toSet()),
                    style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                    child: Text('Select All',
                        style: theme.textTheme.labelSmall
                            ?.copyWith(color: cs.primary)),
                  ),
                  Text('/',
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: cs.onSurfaceVariant)),
                  TextButton(
                    onPressed: () => onChanged({}),
                    style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                    child: Text('Deselect All',
                        style: theme.textTheme.labelSmall
                            ?.copyWith(color: cs.onSurfaceVariant)),
                  ),
                ]),
              ],
            ),
            const SizedBox(height: 8),
            ...users.map((user) {
              final selected = selectedIds.contains(user.id);
              final dsgName = designations
                  .where((d) => d.id == user.designationId)
                  .firstOrNull
                  ?.designationName;
              return MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () {
                    final updated = Set<String>.from(selectedIds);
                    if (selected) {
                      updated.remove(user.id);
                    } else {
                      updated.add(user.id);
                    }
                    onChanged(updated);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: selected
                          ? cs.primary.withValues(alpha: 0.07)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                          color: selected
                              ? cs.primary.withValues(alpha: 0.4)
                              : cs.outline.withValues(alpha: 0.4)),
                    ),
                    child: Row(children: [
                      Icon(
                          selected
                              ? Icons.check_box_rounded
                              : Icons.check_box_outline_blank_rounded,
                          size: 18,
                          color: selected ? cs.primary : cs.onSurfaceVariant),
                      const SizedBox(width: 10),
                      CircleAvatar(
                        radius: 16,
                        backgroundColor: cs.primary.withValues(alpha: 0.1),
                        backgroundImage: user.userImage != null &&
                                user.userImage!.isNotEmpty
                            ? storageImageProvider(user.userImage!)
                            : null,
                        child: user.userImage == null || user.userImage!.isEmpty
                            ? Icon(Icons.person, size: 16, color: cs.primary)
                            : null,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                user.name ?? user.email ?? user.id,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                    color: selected
                                        ? cs.primary
                                        : cs.onSurface,
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.normal),
                              ),
                              if (dsgName != null)
                                Container(
                                  margin: const EdgeInsets.only(top: 4),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.purple.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                        color: Colors.purple
                                            .withValues(alpha: 0.3)),
                                  ),
                                  child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.work_outline,
                                            size: 11, color: Colors.purple),
                                        const SizedBox(width: 3),
                                        Text(dsgName,
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                    color: Colors.purple,
                                                    fontWeight:
                                                        FontWeight.w600)),
                                      ]),
                                ),
                            ]),
                      ),
                    ]),
                  ),
                ),
              );
            }),
          ],
        );
      },
    );
  }
}
