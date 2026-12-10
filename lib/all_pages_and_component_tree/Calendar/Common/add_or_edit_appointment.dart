import 'package:avdok/services/email_quota.dart';
import 'dart:async';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../services/globals.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../database/database.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/message_body/appointment_booked_body.dart';
import '../../../../Global/message_body/appointment_cancelled_body.dart';
import '../../../../Global/message_body/appointment_rescheduled_body.dart';

import '../../../../Global/Components/section_card.dart';
import 'custom_time_picker.dart';

class AddOrEditAppointment extends StatefulWidget {
  final VoidCallback? onCreated;
  final Appointment? appointment;
  final bool edit;
  final String? predefinedClientId;

  const AddOrEditAppointment({
    super.key,
    this.onCreated,
    this.appointment,
    this.edit = false,
    this.predefinedClientId,
  });

  @override
  State<AddOrEditAppointment> createState() => AddOrEditAppointmentState();
}

/// Public state class to expose canPop() method
class AddOrEditAppointmentState extends State<AddOrEditAppointment> {
  final _formKey = GlobalKey<FormState>();

  // Customer Type
  String? _customerType; // 'New' or 'Existing'

  // Existing Customer
  String? _selectedClientId;
  List<Client> _availableClients = [];
  bool _loadingClients = false;

  // New Customer
  final _customerNameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _emailController = TextEditingController();

  // Optional message included in the customer's appointment email
  final _messageController = TextEditingController();

  // Appointment
  DateTime? _selectedAppointmentDate;
  DateTime? _selectedFromTime;
  DateTime? _selectedToTime;
  final _appointmentDateTimeController = TextEditingController();
  final _appointmentDateTimeFocusNode = FocusNode();

  // Appointment For (Users with enrollment)
  String? _selectedAppointmentForId;
  List<AppUser> _availableUsers = [];
  bool _loadingUsers = false;

  // Appointments for checking reserved times
  List<Appointment> _appointments = [];
  StreamSubscription? _appointmentsSub;

  bool _isSaving = false;
  bool _isDatePickerShowing = false;

  /// Public method to check if the form can be popped
  Future<bool> canPop() async {
    if (!_checkHasChanges()) {
      return true;
    }

    if (!mounted) return true;

    // Show discard confirmation using the static show method
    final shouldDiscard = await ConfirmationDialog.show(
      context: context,
      title: 'Discard Changes?',
      message:
          'Are you sure you want to discard this appointment form? All entered data will be lost.',
      confirmText: 'Discard',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {}, // Required but dialog pops itself
    );

    return shouldDiscard == true;
  }

  @override
  void initState() {
    super.initState();
    _loadClients();
    _loadUsers();
    _watchAppointments();

    // If a predefined client ID is provided, set it
    if (widget.predefinedClientId != null) {
      _selectedClientId = widget.predefinedClientId;
      _customerType = 'Existing';
    }

    if (widget.edit && widget.appointment != null) {
      debugPrint('=== EDIT MODE: Populating appointment data ===');
      debugPrint('Appointment ID: ${widget.appointment!.id}');
      debugPrint('Customer Type: ${widget.appointment!.customerType}');
      debugPrint('Date: ${widget.appointment!.appointmentDate}');
      debugPrint('From Time: ${widget.appointment!.fromTime}');
      debugPrint('To Time: ${widget.appointment!.toTime}');

      // Populate form with existing data
      _customerType = widget.appointment!.customerType;

      if (widget.appointment!.clientId != null) {
        _selectedClientId = widget.appointment!.clientId;
      } else {
        _customerNameController.text = widget.appointment!.customerName ?? '';
        _phoneController.text = widget.appointment!.customerPhoneNumber ?? '';
        _emailController.text = widget.appointment!.customerEmail ?? '';
      }

      _messageController.text = widget.appointment!.message ?? '';

      if (widget.appointment!.appointmentDate != null) {
        _selectedAppointmentDate = widget.appointment!.appointmentDate;
      }

      if (widget.appointment!.fromTime != null) {
        _selectedFromTime = widget.appointment!.fromTime;
      }

      if (widget.appointment!.toTime != null) {
        _selectedToTime = widget.appointment!.toTime;
      }

      // Update combined date-time display
      _updateAppointmentDateTimeDisplay();

      _selectedAppointmentForId = widget.appointment!.appointmentFor;

      debugPrint('=========================================');
    }
  }

  Future<void> _loadClients() async {
    setState(() => _loadingClients = true);
    try {
      final db = AppDatabase.instance;
      final firmId = Globals.firmDetails?.id;
      if (firmId != null) {
        final clients =
            await (db.select(db.clients)
                  ..where(
                    (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
                  )
                  ..orderBy([(t) => OrderingTerm(expression: t.name)]))
                .get();

        if (mounted) {
          setState(() {
            _availableClients = clients;
            // Selection is handled only by _selectedClientId
          });
        }
      }
    } catch (e) {
      debugPrint('Error loading clients: $e');
    } finally {
      if (mounted) {
        setState(() => _loadingClients = false);
      }
    }
  }

  Future<void> _loadUsers() async {
    setState(() => _loadingUsers = true);
    try {
      final db = AppDatabase.instance;
      final firmId = Globals.firmDetails?.id;
      final currentUserId = Globals.userDetails?.id;
      if (firmId != null && currentUserId != null) {
        final allUsers =
            await (db.select(db.appUsers)
                  ..where(
                    (t) =>
                        t.firmId.equals(firmId) &
                        t.hasEnrolementNo.equals(true) &
                        t.terminated.equals(false) &
                        t.rowDeleted.equals(false),
                  )
                  ..orderBy([(t) => OrderingTerm(expression: t.name)]))
                .get();

        final accessList =
            await (db.select(db.appointmentAccess)..where(
                  (t) =>
                      t.accessGivenTo.equals(currentUserId) &
                      t.create.equals(true) &
                      t.rowDeleted.equals(false),
                ))
                .get();

        final allowedOwnerIds = accessList
            .map((a) => a.ownerId)
            .whereType<String>()
            .toSet();
        allowedOwnerIds.add(currentUserId);

        final users = allUsers
            .where((u) => allowedOwnerIds.contains(u.id))
            .toList();

        if (mounted) {
          // If we are currently editing and the selected appointmentFor is not in the list,
          // we should still keep them in the list so the dropdown doesn't break.
          if (_selectedAppointmentForId != null &&
              !users.any((u) => u.id == _selectedAppointmentForId)) {
            final existingUser = allUsers.firstWhere(
              (u) => u.id == _selectedAppointmentForId,
              orElse: () => AppUser(
                id: '',
                createdAt: DateTime.now(),
                hasEnrolementNo: false,
                terminated: false,
                adminAdvocate: false,
                firmCreated: false,
                userDetailsCreated: false,
                employeeFirstLogin: false,
                emailVerifiedForEmp: false,
                rowDeleted: false,
              ),
            );
            if (existingUser.id.isNotEmpty) {
              users.add(existingUser);
            }
          }

          setState(() => _availableUsers = users);
        }
      }
    } catch (e) {
      debugPrint('Error loading users: $e');
    } finally {
      if (mounted) {
        setState(() => _loadingUsers = false);
      }
    }
  }

  void _watchAppointments() {
    _appointmentsSub?.cancel();
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final query = db.select(db.appointments)
      ..where((t) => t.rowDeleted.equals(false));

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    _appointmentsSub = query.watch().listen((appointments) {
      if (mounted) {
        setState(() => _appointments = appointments);
      }
    });
  }

  @override
  void dispose() {
    _customerNameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _messageController.dispose();
    _appointmentDateTimeController.dispose();
    _appointmentDateTimeFocusNode.dispose();
    _appointmentsSub?.cancel();
    super.dispose();
  }

  bool _checkHasChanges() {
    if (!widget.edit) {
      return _customerType != null ||
          _selectedClientId != null ||
          _customerNameController.text.isNotEmpty ||
          _phoneController.text.isNotEmpty ||
          _emailController.text.isNotEmpty ||
          _messageController.text.trim().isNotEmpty ||
          _appointmentDateTimeController.text.isNotEmpty ||
          _selectedAppointmentForId != null;
    }

    if (_customerType != widget.appointment!.customerType) return true;
    if (_selectedClientId != widget.appointment!.clientId) return true;
    if (_customerNameController.text.trim() !=
        (widget.appointment!.customerName ?? '')) {
      return true;
    }
    if (_phoneController.text.trim() !=
        (widget.appointment!.customerPhoneNumber ?? '')) {
      return true;
    }
    if (_customerType == 'New' &&
        _emailController.text.trim() !=
            (widget.appointment!.customerEmail ?? '')) {
      return true;
    }
    if (_messageController.text.trim() !=
        (widget.appointment!.message ?? '').trim()) {
      return true;
    }
    if (_selectedAppointmentDate != widget.appointment!.appointmentDate) {
      return true;
    }
    if (_selectedFromTime != widget.appointment!.fromTime) {
      return true;
    }
    if (_selectedToTime != widget.appointment!.toTime) {
      return true;
    }
    if (_selectedAppointmentForId != widget.appointment!.appointmentFor) {
      return true;
    }

    return false;
  }

  /// Update appointment date-time display field
  void _updateAppointmentDateTimeDisplay() {
    if (_selectedAppointmentDate != null) {
      final dateStr = DateFormat(
        'EEEE, MMM d, yyyy',
      ).format(_selectedAppointmentDate!);
      if (_selectedFromTime != null && _selectedToTime != null) {
        final timeStr =
            'From ${DateFormat('h:mm a').format(_selectedFromTime!)} to ${DateFormat('h:mm a').format(_selectedToTime!)}';
        _appointmentDateTimeController.text = '$dateStr - $timeStr';
      } else if (_selectedFromTime != null) {
        final timeStr =
            'From ${DateFormat('h:mm a').format(_selectedFromTime!)}';
        _appointmentDateTimeController.text = '$dateStr - $timeStr';
      } else if (_selectedToTime != null) {
        final timeStr = 'To ${DateFormat('h:mm a').format(_selectedToTime!)}';
        _appointmentDateTimeController.text = '$dateStr - $timeStr';
      } else {
        _appointmentDateTimeController.text = dateStr;
      }
      // Move cursor to end to prevent text selection
      _appointmentDateTimeController.selection = TextSelection.collapsed(
        offset: _appointmentDateTimeController.text.length,
      );
    } else {
      _appointmentDateTimeController.clear();
    }
  }

  Future<void> _selectAppointmentDate() async {
    if (!mounted || _isDatePickerShowing) return;

    setState(() => _isDatePickerShowing = true);

    try {
      if (!mounted) return;

      // Unfocus any current focus to ensure date picker shows properly
      FocusScope.of(context).unfocus();

      // Small delay to ensure focus is cleared
      await Future.delayed(const Duration(milliseconds: 100));

      if (!mounted) return;

      // Show custom time picker with date and time selection
      await showCustomTimePicker(
        context: context,
        initialDate: _selectedAppointmentDate,
        initialFromTime: _selectedFromTime,
        initialToTime: _selectedToTime,
        appointmentForUserId: _selectedAppointmentForId,
        existingAppointments: _appointments
            .where(
              (a) =>
                  a.id !=
                  widget
                      .appointment
                      ?.id, // Exclude current appointment in edit mode
            )
            .toList(),
        onDateSelected: (date) {
          setState(() {
            _selectedAppointmentDate = date;
            // Clear time fields when date changes
            _selectedFromTime = null;
            _selectedToTime = null;
            _updateAppointmentDateTimeDisplay();
          });
        },
        onFromTimeSelected: (time) {
          setState(() {
            _selectedFromTime = time;
            _updateAppointmentDateTimeDisplay();
          });
        },
        onToTimeSelected: (time) {
          setState(() {
            _selectedToTime = time;
            _updateAppointmentDateTimeDisplay();
          });
        },
        onDone: () {
          // Additional actions when done can be added here
        },
      );
    } finally {
      if (mounted) {
        setState(() => _isDatePickerShowing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isCompact = AppBreakpoints.isCompact(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;

        if (!_checkHasChanges()) {
          Navigator.pop(context);
          return;
        }

        ConfirmationDialog.show(
          context: context,
          title: 'Discard Changes?',
          message:
              'Are you sure you want to discard this appointment form? All entered data will be lost.',
          confirmText: 'Discard',
          isDestructive: true,
          icon: Icons.delete_outline_rounded,
          onConfirm: () => Navigator.pop(context),
        );
      },
      child: SafeArea(
        child: Container(
          width: isCompact ? double.infinity : 500,
          constraints: BoxConstraints(
            maxWidth: isCompact ? double.infinity : 500,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(12),
              topRight: isCompact ? const Radius.circular(12) : Radius.zero,
              bottomLeft: const Radius.circular(12),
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
                            Icons.calendar_today_rounded,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          widget.edit ? 'Edit Appointment' : 'New Appointment',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    IconButton(
                      onPressed: () {
                        if (!_checkHasChanges()) {
                          Navigator.pop(context);
                          return;
                        }

                        ConfirmationDialog.show(
                          context: context,
                          title: 'Discard Changes?',
                          message:
                              'Are you sure you want to discard this appointment form? All entered data will be lost.',
                          confirmText: 'Discard',
                          isDestructive: true,
                          icon: Icons.delete_outline_rounded,
                          onConfirm: () => Navigator.pop(context),
                        );
                      },
                      icon: const Icon(Icons.close_rounded),
                      style: IconButton.styleFrom(
                        hoverColor: colorScheme.error.withValues(alpha: 0.1),
                      ),
                    ),
                  ],
                ),
              ),

              // Scrollable body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Customer Type Card
                        SectionCard(
                          title: 'Customer Type',
                          icon: CupertinoIcons.person_fill,
                          children: [
                            CustomDropdown<String>(
                              value: _customerType,
                              hintText: 'Select customer type',
                              isRequired: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'New',
                                  child: Text('New Customer'),
                                ),
                                DropdownMenuItem(
                                  value: 'Existing',
                                  child: Text('Existing Customer'),
                                ),
                              ],
                              onChanged: (val) {
                                setState(() {
                                  _customerType = val;
                                  // Clear client selection when switching to New
                                  if (val == 'New') {
                                    _selectedClientId = null;
                                  }
                                });
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),

                        // Existing Customer Card (only shown when customer type is Existing)
                        if (_customerType == 'Existing') ...[
                          SectionCard(
                            title: 'Select Client',
                            icon: CupertinoIcons.person_2_fill,
                            children: [
                              if (_loadingClients)
                                const Center(
                                  child: Padding(
                                    padding: EdgeInsets.all(16),
                                    child: CircularProgressIndicator(),
                                  ),
                                )
                              else
                                CustomDropdown<String>(
                                  value: _selectedClientId,
                                  hintText: 'Select a client',
                                  isRequired: true,
                                  showSearch: true,
                                  searchHintText: 'Search clients...',
                                  fillColor: colorScheme.outline.withValues(
                                    alpha: 0.8,
                                  ),
                                  menuMaxHeight: 400,
                                  items: _availableClients.map((client) {
                                    return DropdownMenuItem<String>(
                                      value: client.id,
                                      child: Text(
                                        client.name ?? 'Unknown',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    );
                                  }).toList(),
                                  onChanged: (val) {
                                    setState(() {
                                      _selectedClientId = val;
                                    });
                                  },
                                ),
                            ],
                          ),
                          const SizedBox(height: 24),
                        ],

                        // New Customer Card (only shown when customer type is New)
                        if (_customerType == 'New') ...[
                          SectionCard(
                            title: 'Customer Details',
                            icon: CupertinoIcons.person_badge_plus_fill,
                            children: [
                              CustomTextField(
                                controller: _customerNameController,
                                title: 'Customer Name',
                                hintText: 'Enter customer name',
                                isRequired: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _phoneController,
                                title: 'Phone Number',
                                hintText: 'Enter phone number',
                                isRequired: true,
                                isPhone: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _emailController,
                                title: 'Email',
                                hintText: 'Enter email address',
                                isRequired: false,
                                isEmail: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                        ],

                        // Appointment Details Card
                        SectionCard(
                          title: 'Appointment Details',
                          icon: CupertinoIcons.calendar,
                          children: [
                            if (_loadingUsers)
                              const Center(
                                child: Padding(
                                  padding: EdgeInsets.all(16),
                                  child: CircularProgressIndicator(),
                                ),
                              )
                            else
                              CustomDropdown<String>(
                                value: _selectedAppointmentForId,
                                title: 'Appointment For',
                                hintText: 'Select user',
                                isRequired: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                items: _availableUsers.map((user) {
                                  return DropdownMenuItem<String>(
                                    value: user.id,
                                    child: Row(
                                      children: [
                                        CircleAvatar(
                                          radius: 14,
                                          backgroundColor:
                                              colorScheme.primaryContainer,
                                          child: Text(
                                            _getInitials(user.name ?? 'User'),
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color: colorScheme
                                                      .onPrimaryContainer,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            user.name ?? 'Unknown',
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w500,
                                                ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }).toList(),
                                onChanged: (val) {
                                  setState(() {
                                    _selectedAppointmentForId = val;
                                    // Reset date and time when appointment for changes
                                    _selectedAppointmentDate = null;
                                    _selectedFromTime = null;
                                    _selectedToTime = null;
                                    _appointmentDateTimeController.clear();
                                  });
                                },
                              ),
                            if (_selectedAppointmentForId != null) ...[
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _appointmentDateTimeController,
                                focusNode: _appointmentDateTimeFocusNode,
                                title: 'Appointment Date & Time',
                                hintText: 'Select date and time',
                                validate: true,
                                isRequired: true,
                                readOnly: true,
                                enableInteractiveSelection: false,
                                onTap: _selectAppointmentDate,
                                suffix: Padding(
                                  padding: const EdgeInsets.only(right: 12),
                                  child: Icon(
                                    Icons.event_rounded,
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.6,
                                    ),
                                    size: 18,
                                  ),
                                ),
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ],
                            const SizedBox(height: 16),
                            CustomTextField(
                              controller: _messageController,
                              title: 'Message',
                              hintText:
                                  'Optional note to include in the email to the customer',
                              isRequired: false,
                              minLines: 3,
                              maxLines: 5,
                              maxLength: 500,
                              capitalization: TextCapitalization.sentences,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Footer
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed:
                        (_isSaving || (widget.edit && !_checkHasChanges()))
                        ? null
                        : _handleSave,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colorScheme.primary,
                      foregroundColor: colorScheme.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: 0,
                    ),
                    child: _isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : Text(
                            widget.edit
                                ? 'Update Appointment'
                                : 'Create Appointment',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _getInitials(String name) {
    final parts = name.trim().split(' ');
    if (parts.isEmpty) return 'U';
    if (parts.length == 1) return parts[0][0].toUpperCase();
    return '${parts[0][0]}${parts[parts.length - 1][0]}'.toUpperCase();
  }

  /// Handle notifications and emails for edit mode
  Future<void> _handleEditNotificationsAndEmails(
    List<SyncOp> ops,
    String appointmentId,
    String firmId,
    DateTime appointmentDateUTC,
    DateTime fromTimeUTC,
    DateTime toTimeUTC,
  ) async {
    if (widget.appointment == null) return;

    final oldAppointment = widget.appointment!;
    final createdBy = Globals.userDetails?.id;

    // Check what changed
    final customerChanged = _hasCustomerChanged(oldAppointment);
    final dateTimeChanged = _hasDateTimeChanged(oldAppointment);
    final advocateChanged = _hasAdvocateChanged(oldAppointment);

    // Handle customer email
    if (customerChanged) {
      // Send cancellation email to old customer
      await _sendCustomerEmail(oldAppointment, 'cancelled');

      // Send booking email to new customer
      await _sendCustomerEmail(
        null, // null means use current form data
        'booked',
      );
    } else if (dateTimeChanged) {
      // Only date/time changed, send rescheduled email
      await _sendCustomerEmail(
        null,
        'rescheduled',
        oldAppointmentForReschedule: oldAppointment,
      );
    }

    // Handle advocate notifications
    if (advocateChanged) {
      // Send cancellation notification to old advocate
      if (oldAppointment.appointmentFor != null &&
          oldAppointment.appointmentFor != createdBy) {
        await _sendAdvocateNotification(
          ops,
          oldAppointment.appointmentFor!,
          'cancelled',
          oldAppointment,
        );
      }

      // Send new appointment notification to new advocate
      if (_selectedAppointmentForId != null &&
          _selectedAppointmentForId != createdBy) {
        await _sendAdvocateNotification(
          ops,
          _selectedAppointmentForId!,
          'booked',
          null,
        );
      }
    } else if (dateTimeChanged) {
      // Only date/time changed, send reschedule notification
      if (_selectedAppointmentForId != null &&
          _selectedAppointmentForId != createdBy) {
        await _sendAdvocateNotification(
          ops,
          _selectedAppointmentForId!,
          'rescheduled',
          oldAppointment,
        );
      }
    }
  }

  /// Check if customer has changed
  bool _hasCustomerChanged(Appointment oldAppointment) {
    // Check if customer type changed
    if (_customerType != oldAppointment.customerType) return true;

    // Check if client changed (for existing customers)
    if (_customerType == 'Existing') {
      if (_selectedClientId != oldAppointment.clientId) return true;
    }

    // Check if new customer details changed
    if (_customerType == 'New') {
      if (_customerNameController.text.trim() !=
          (oldAppointment.customerName ?? '')) {
        return true;
      }
      if (_phoneController.text.trim() !=
          (oldAppointment.customerPhoneNumber ?? '')) {
        return true;
      }
      if (_emailController.text.trim() !=
          (oldAppointment.customerEmail ?? '')) {
        return true;
      }
    }

    return false;
  }

  /// Check if date/time has changed
  bool _hasDateTimeChanged(Appointment oldAppointment) {
    if (_selectedAppointmentDate != oldAppointment.appointmentDate) {
      return true;
    }
    if (_selectedFromTime != oldAppointment.fromTime) return true;
    if (_selectedToTime != oldAppointment.toTime) return true;
    return false;
  }

  /// Check if advocate (appointment_for) has changed
  bool _hasAdvocateChanged(Appointment oldAppointment) {
    return _selectedAppointmentForId != oldAppointment.appointmentFor;
  }

  /// Resolve a client's email and name.
  ///
  /// Tries the local Drift database first. If the email is missing locally
  /// (null or empty), falls back to a direct Supabase cloud query. This
  /// ensures emails are sent even when the local DB hasn't synced the
  /// latest client data yet – matching the reliable pattern used in
  /// `create_user_dialog.dart` where the email is always available.
  Future<Map<String, String>?> _resolveClientEmail(String clientId) async {
    // 1. Try local Drift database
    try {
      final db = AppDatabase.instance;
      final client = await (db.select(
        db.clients,
      )..where((t) => t.id.equals(clientId))).getSingleOrNull();

      if (client?.email != null && client!.email!.trim().isNotEmpty) {
        return {
          'email': client.email!.trim(),
          'name': client.name ?? 'Customer',
        };
      }
    } catch (e) {
      debugPrint('Error fetching client email from local DB: $e');
    }

    // 2. Fallback: query Supabase cloud directly
    try {
      final response = await Supabase.instance.client
          .from('clients')
          .select('email, name')
          .eq('id', clientId)
          .maybeSingle();

      if (response != null && response['email'] != null) {
        final email = (response['email'] as String).trim();
        if (email.isNotEmpty) {
          return {
            'email': email,
            'name': (response['name'] as String?) ?? 'Customer',
          };
        }
      }
    } catch (e) {
      debugPrint('Error fetching client email from Supabase cloud: $e');
    }

    return null;
  }

  /// Helper to look up an advocate's name by their internal ID.
  /// Falls back to database lookup if not found in the cached [_availableUsers].
  Future<String> _getAdvocateName(String advocateId) async {
    try {
      final advocate = _availableUsers.firstWhere((u) => u.id == advocateId);
      return advocate.name ?? 'Advocate';
    } catch (_) {
      // Not in cached users, try loading from database
      try {
        final db = AppDatabase.instance;
        final user = await (db.select(
          db.appUsers,
        )..where((t) => t.id.equals(advocateId))).getSingleOrNull();
        return user?.name ?? 'Advocate';
      } catch (e) {
        debugPrint('Error finding advocate $advocateId: $e');
        return 'Advocate';
      }
    }
  }

  /// Send email to customer based on action type.
  ///
  /// When [actionType] is 'cancelled' and [oldAppointment] is provided,
  /// the OLD appointment's customer data is used for the email lookup
  /// (not the current form values). This ensures cancellation emails
  /// reach the correct (old) customer.
  Future<void> _sendCustomerEmail(
    Appointment? oldAppointment,
    String actionType, {
    Appointment? oldAppointmentForReschedule,
  }) async {
    try {
      String? emailToSend;
      String? customerNameForEmail;

      // For cancellation emails with old appointment data,
      // use the OLD appointment's customer info to look up the email.
      // This fixes the bug where cancellation emails were looked up
      // using the current form values (wrong customer after a change).
      final isCancellation =
          actionType == 'cancelled' && oldAppointment != null;

      if (isCancellation) {
        // Use OLD appointment's customer data for cancellation emails
        if (oldAppointment.customerType == 'Existing' &&
            oldAppointment.clientId != null) {
          final clientInfo = await _resolveClientEmail(
            oldAppointment.clientId!,
          );
          if (clientInfo != null) {
            emailToSend = clientInfo['email'];
            customerNameForEmail = clientInfo['name'];
          }
        } else if (oldAppointment.customerType == 'New' &&
            oldAppointment.customerEmail != null &&
            oldAppointment.customerEmail!.trim().isNotEmpty) {
          emailToSend = oldAppointment.customerEmail!.trim();
          customerNameForEmail = oldAppointment.customerName ?? 'Customer';
        }
      } else {
        // Use CURRENT form data for booking / rescheduled emails
        if (_customerType == 'Existing' && _selectedClientId != null) {
          final clientInfo = await _resolveClientEmail(_selectedClientId!);
          if (clientInfo != null) {
            emailToSend = clientInfo['email'];
            customerNameForEmail = clientInfo['name'];
          }
        } else if (_customerType == 'New' &&
            _emailController.text.trim().isNotEmpty) {
          emailToSend = _emailController.text.trim();
          customerNameForEmail = _customerNameController.text.trim();
        }
      }

      if (emailToSend == null || customerNameForEmail == null) return;

      // Get firm name
      String firmName = 'Our Firm';
      final firmDetails = Globals.firmDetails;
      if (firmDetails != null) {
        firmName = firmDetails.firmName;
      }

      // For cancellation, use the OLD advocate; otherwise use the current one
      String advocateName = 'Advocate';
      if (isCancellation && oldAppointment.appointmentFor != null) {
        advocateName = await _getAdvocateName(oldAppointment.appointmentFor!);
      } else if (_selectedAppointmentForId != null) {
        advocateName = await _getAdvocateName(_selectedAppointmentForId!);
      }

      final appointmentDateStr = DateFormat(
        'EEEE, MMM d, yyyy',
      ).format(_selectedAppointmentDate!);
      final startTimeStr = DateFormat('h:mm a').format(_selectedFromTime!);
      final endTimeStr = DateFormat('h:mm a').format(_selectedToTime!);

      String htmlBody;
      String subject;

      if (actionType == 'cancelled') {
        // For cancellation, use old appointment data if provided
        final oldDateStr = oldAppointment?.appointmentDate != null
            ? DateFormat(
                'EEEE, MMM d, yyyy',
              ).format(oldAppointment!.appointmentDate!)
            : appointmentDateStr;
        final oldStartTimeStr = oldAppointment?.fromTime != null
            ? DateFormat('h:mm a').format(oldAppointment!.fromTime!)
            : startTimeStr;
        final oldEndTimeStr = oldAppointment?.toTime != null
            ? DateFormat('h:mm a').format(oldAppointment!.toTime!)
            : endTimeStr;

        subject = 'Appointment Cancelled - $firmName';
        htmlBody = appointmentCancelledTemplate(
          customerName: customerNameForEmail,
          appointmentDate: oldDateStr,
          startTime: oldStartTimeStr,
          endTime: oldEndTimeStr,
          firmName: firmName,
          advocateName: advocateName,
          firmDetails: firmDetails,
        );
      } else if (actionType == 'rescheduled' &&
          oldAppointmentForReschedule != null) {
        final oldDateStr = DateFormat(
          'EEEE, MMM d, yyyy',
        ).format(oldAppointmentForReschedule.appointmentDate!);
        final oldStartTimeStr = DateFormat(
          'h:mm a',
        ).format(oldAppointmentForReschedule.fromTime!);
        final oldEndTimeStr = DateFormat(
          'h:mm a',
        ).format(oldAppointmentForReschedule.toTime!);

        subject = 'Appointment Rescheduled - $firmName';
        htmlBody = appointmentRescheduledTemplate(
          customerName: customerNameForEmail,
          oldAppointmentDate: oldDateStr,
          oldStartTime: oldStartTimeStr,
          oldEndTime: oldEndTimeStr,
          newAppointmentDate: appointmentDateStr,
          newStartTime: startTimeStr,
          newEndTime: endTimeStr,
          firmName: firmName,
          advocateName: advocateName,
          firmDetails: firmDetails,
          message: _messageController.text,
        );
      } else {
        subject = 'Appointment Confirmation - $firmName';
        htmlBody = appointmentBookedTemplate(
          customerName: customerNameForEmail,
          appointmentDate: appointmentDateStr,
          startTime: startTimeStr,
          endTime: endTimeStr,
          firmName: firmName,
          advocateName: advocateName,
          firmDetails: firmDetails,
          message: _messageController.text,
        );
      }

      Supabase.instance.client.functions
          .invoke(
            'send_email',
            body: {
              'to': emailToSend,
              'subject': subject,
              'html': htmlBody,
              'skip_user_check': true,
            },
          )
          .then((response) {
            if (response.status != 200) {
              debugPrint(
                'Appointment $actionType email may have failed for $emailToSend. '
                'Status: ${response.status}, Response: ${response.data}',
              );
            } else {
              debugPrint('Appointment $actionType email sent to $emailToSend');
            }
          })
          .catchError((e) {
            // Monthly email limit / inactive plan: say so; the save stands.
            if (!EmailQuota.handleSendError(e)) {
              debugPrint('Error sending appointment $actionType email: $e');
            }
          });
    } catch (e) {
      debugPrint('Error preparing appointment $actionType email: $e');
    }
  }

  /// Send notification to advocate based on action type
  Future<void> _sendAdvocateNotification(
    List<SyncOp> ops,
    String advocateId,
    String actionType,
    Appointment? oldAppointment,
  ) async {
    try {
      // Get the user_id (auth UUID) for the advocate
      AppUser? advocateUser;

      // Try to find in loaded users first
      try {
        advocateUser = _availableUsers.firstWhere((u) => u.id == advocateId);
      } catch (e) {
        // If not found, load from database
        final db = AppDatabase.instance;
        final users = await (db.select(
          db.appUsers,
        )..where((t) => t.id.equals(advocateId))).get();
        if (users.isNotEmpty) {
          advocateUser = users.first;
        }
      }

      if (advocateUser == null || advocateUser.userId == null) return;

      final appointmentDateStr = DateFormat(
        'EEEE, MMM d, yyyy',
      ).format(_selectedAppointmentDate!);
      final timeStr =
          '${DateFormat('h:mm a').format(_selectedFromTime!)} - ${DateFormat('h:mm a').format(_selectedToTime!)}';

      String title;
      String text;

      if (actionType == 'cancelled') {
        final oldDateStr =
            oldAppointment != null && oldAppointment.appointmentDate != null
            ? DateFormat(
                'EEEE, MMM d, yyyy',
              ).format(oldAppointment.appointmentDate!)
            : appointmentDateStr;
        final oldTimeStr =
            oldAppointment != null && oldAppointment.fromTime != null
            ? '${DateFormat('h:mm a').format(oldAppointment.fromTime!)} - ${DateFormat('h:mm a').format(oldAppointment.toTime!)}'
            : timeStr;

        title = 'Appointment Cancelled';
        text =
            'The appointment on $oldDateStr from $oldTimeStr has been cancelled.';
      } else if (actionType == 'rescheduled') {
        final oldDateStr =
            oldAppointment != null && oldAppointment.appointmentDate != null
            ? DateFormat(
                'EEEE, MMM d, yyyy',
              ).format(oldAppointment.appointmentDate!)
            : appointmentDateStr;
        final oldTimeStr =
            oldAppointment != null && oldAppointment.fromTime != null
            ? '${DateFormat('h:mm a').format(oldAppointment.fromTime!)} - ${DateFormat('h:mm a').format(oldAppointment.toTime!)}'
            : timeStr;

        title = 'Appointment Rescheduled';
        text =
            'Your appointment has been rescheduled from $oldDateStr ($oldTimeStr) to $appointmentDateStr ($timeStr).';
      } else {
        title = 'New Appointment Scheduled';
        text =
            'You have a new appointment on $appointmentDateStr from $timeStr.';
      }

      ops.add(
        SyncOp(
          tableName: 'notifications',
          type: SyncType.insert,
          data: {
            'id': const Uuid().v4(),
            'title': title,
            'text': text,
            'route_page':
                'calendar_appointments:${_selectedAppointmentDate?.toIso8601String().split('T').first ?? ''}',
            'send_to': [advocateUser.userId],
          },
        ),
      );

      debugPrint('Advocate notification ($actionType) created for $advocateId');
    } catch (e) {
      debugPrint('Error creating advocate notification: $e');
    }
  }

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;

    // Trigger form validation
    final isValid = _formKey.currentState?.validate() ?? false;
    setState(() {});

    if (!isValid) {
      ToastService.show(
        'Please fill all required fields correctly',
        type: ToastType.error,
      );
      return;
    }

    // Validate required fields
    if (_customerType == null) {
      ToastService.show('Please select customer type', type: ToastType.error);
      return;
    }

    if (_customerType == 'Existing' && _selectedClientId == null) {
      ToastService.show('Please select a client', type: ToastType.error);
      return;
    }

    if (_customerType == 'New') {
      if (_customerNameController.text.trim().isEmpty) {
        ToastService.show('Please enter customer name', type: ToastType.error);
        return;
      }
      if (_phoneController.text.trim().isEmpty) {
        ToastService.show('Please enter phone number', type: ToastType.error);
        return;
      }
    }

    if (_selectedAppointmentDate == null) {
      ToastService.show(
        'Please select appointment date',
        type: ToastType.error,
      );
      return;
    }

    if (_appointmentDateTimeController.text.trim().isEmpty) {
      ToastService.show(
        'Please select appointment date and time',
        type: ToastType.error,
      );
      return;
    }

    if (_selectedAppointmentForId == null) {
      ToastService.show(
        'Please select user for appointment',
        type: ToastType.error,
      );
      return;
    }

    // No changes in edit mode
    if (widget.edit && !_checkHasChanges()) {
      Navigator.pop(context);
      return;
    }

    setState(() => _isSaving = true);

    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) {
        throw Exception('Firm ID not found');
      }

      final id = widget.appointment?.id ?? const Uuid().v4();
      final createdBy = Globals.userDetails?.id;

      // Prepare date/time values correctly:
      // - appointment_date: date only (time set to 00:00:00 UTC)
      // - from_time and to_time: full DateTime in UTC with selected date + time
      final appointmentDateUTC = DateTime.utc(
        _selectedAppointmentDate!.year,
        _selectedAppointmentDate!.month,
        _selectedAppointmentDate!.day,
        0,
        0,
        0,
        0,
      );

      // Create DateTime with selected date and time in local timezone, then convert to UTC
      final fromTimeLocal = DateTime(
        _selectedAppointmentDate!.year,
        _selectedAppointmentDate!.month,
        _selectedAppointmentDate!.day,
        _selectedFromTime!.hour,
        _selectedFromTime!.minute,
        _selectedFromTime!.second,
        _selectedFromTime!.millisecond,
      );
      final fromTimeUTC = fromTimeLocal.toUtc();

      final toTimeLocal = DateTime(
        _selectedAppointmentDate!.year,
        _selectedAppointmentDate!.month,
        _selectedAppointmentDate!.day,
        _selectedToTime!.hour,
        _selectedToTime!.minute,
        _selectedToTime!.second,
        _selectedToTime!.millisecond,
      );
      final toTimeUTC = toTimeLocal.toUtc();

      // For now, implement direct insert/update
      // You can add approval logic similar to hearing dates if needed
      List<SyncOp> ops = [];

      if (widget.edit) {
        ops.add(
          SyncOp(
            tableName: 'appointments',
            type: SyncType.update,
            description: 'Updated appointment',
            data: {
              'id': id,
              'customer_type': _customerType,
              if (_customerType == 'Existing') 'client_id': _selectedClientId,
              if (_customerType == 'New')
                'customer_name': _customerNameController.text.trim(),
              if (_customerType == 'New')
                'customer_phone_number': _phoneController.text.trim(),
              if (_customerType == 'New')
                'customer_email': _emailController.text.trim().isNotEmpty
                    ? _emailController.text.trim()
                    : null,
              'appointment_date': appointmentDateUTC,
              'from_time': fromTimeUTC,
              'to_time': toTimeUTC,
              'appointment_for': _selectedAppointmentForId,
              'message': _messageController.text.trim().isNotEmpty
                  ? _messageController.text.trim()
                  : null,
              'firm_id': firmId,
              'created_by': createdBy,
            },
          ),
        );

        // For edit mode, determine what changed and send appropriate emails/notifications
        await _handleEditNotificationsAndEmails(
          ops,
          id,
          firmId,
          appointmentDateUTC,
          fromTimeUTC,
          toTimeUTC,
        );
      } else {
        ops.add(
          SyncOp(
            tableName: 'appointments',
            type: SyncType.insert,
            description: 'Created new appointment',
            data: {
              'id': id,
              'customer_type': _customerType,
              if (_customerType == 'Existing') 'client_id': _selectedClientId,
              if (_customerType == 'New')
                'customer_name': _customerNameController.text.trim(),
              if (_customerType == 'New')
                'customer_phone_number': _phoneController.text.trim(),
              if (_customerType == 'New')
                'customer_email': _emailController.text.trim().isNotEmpty
                    ? _emailController.text.trim()
                    : null,
              'appointment_date': appointmentDateUTC,
              'from_time': fromTimeUTC,
              'to_time': toTimeUTC,
              'appointment_for': _selectedAppointmentForId,
              'message': _messageController.text.trim().isNotEmpty
                  ? _messageController.text.trim()
                  : null,
              'firm_id': firmId,
              'created_by': createdBy,
            },
          ),
        );

        // For new appointments, send notification and email
        if (_selectedAppointmentForId != null && createdBy != null) {
          // Only send notification if appointment_for is different from created_by
          if (_selectedAppointmentForId != createdBy) {
            // Get the user_id (auth UUID) for the appointment_for user
            try {
              final appointmentForUser = _availableUsers.firstWhere(
                (u) => u.id == _selectedAppointmentForId,
              );

              if (appointmentForUser.userId != null) {
                // Create notification for the appointment_for user
                final appointmentDateStr = DateFormat(
                  'EEEE, MMM d, yyyy',
                ).format(_selectedAppointmentDate!);
                final timeStr =
                    '${DateFormat('h:mm a').format(_selectedFromTime!)} - ${DateFormat('h:mm a').format(_selectedToTime!)}';

                ops.add(
                  SyncOp(
                    tableName: 'notifications',
                    type: SyncType.insert,
                    data: {
                      'id': const Uuid().v4(),
                      'title': 'New Appointment Scheduled',
                      'text':
                          'You have a new appointment on $appointmentDateStr from $timeStr.',
                      'route_page':
                          'calendar_appointments:${_selectedAppointmentDate?.toIso8601String().split('T').first ?? ''}',
                      'send_to': [appointmentForUser.userId],
                    },
                  ),
                );
              }
            } catch (e) {
              debugPrint('Error creating notification: $e');
            }
          }
        }

        // Send email if client has email or new customer email is provided
        String? emailToSend;
        String? customerNameForEmail;

        if (_customerType == 'Existing' && _selectedClientId != null) {
          final clientInfo = await _resolveClientEmail(_selectedClientId!);
          if (clientInfo != null) {
            emailToSend = clientInfo['email'];
            customerNameForEmail = clientInfo['name'];
          }
        } else if (_customerType == 'New' &&
            _emailController.text.trim().isNotEmpty) {
          emailToSend = _emailController.text.trim();
          customerNameForEmail = _customerNameController.text.trim();
        }

        if (emailToSend != null && customerNameForEmail != null) {
          try {
            final appointmentDateStr = DateFormat(
              'EEEE, MMM d, yyyy',
            ).format(_selectedAppointmentDate!);
            final startTimeStr = DateFormat(
              'h:mm a',
            ).format(_selectedFromTime!);
            final endTimeStr = DateFormat('h:mm a').format(_selectedToTime!);

            // Get firm name and advocate name
            String firmName = 'Our Firm';
            String advocateName = 'Advocate';

            final firmDetails = Globals.firmDetails;
            if (firmDetails != null) {
              firmName = firmDetails.firmName;
            }

            if (_selectedAppointmentForId != null) {
              advocateName = await _getAdvocateName(_selectedAppointmentForId!);
            }

            final htmlBody = appointmentBookedTemplate(
              customerName: customerNameForEmail,
              appointmentDate: appointmentDateStr,
              startTime: startTimeStr,
              endTime: endTimeStr,
              firmName: firmName,
              advocateName: advocateName,
              firmDetails: firmDetails,
              message: _messageController.text,
            );

            // Send email via edge function
            Supabase.instance.client.functions
                .invoke(
                  'send_email',
                  body: {
                    'to': emailToSend,
                    'subject': 'Appointment Confirmation - $firmName',
                    'html': htmlBody,
                    'skip_user_check': true,
                  },
                )
                .then((emailResponse) {
                  if (emailResponse.status != 200) {
                    debugPrint(
                      'Appointment confirmation email may have failed for '
                      '$emailToSend. Status: ${emailResponse.status}',
                    );
                  } else {
                    debugPrint(
                      'Appointment confirmation email sent to $emailToSend',
                    );
                  }
                })
                .catchError((e) {
                  // Monthly email limit / inactive plan: say so; the save stands.
                  if (!EmailQuota.handleSendError(e)) {
                    debugPrint('Error sending appointment email: $e');
                  }
                });
          } catch (e) {
            debugPrint('Error preparing appointment email: $e');
            // Don't fail the appointment creation if email fails
          }
        }
      }

      if (!mounted) return;
      await LocalToCloud.syncData(
        context: context,
        ops: ops,
        onPop: () {
          ToastService.show(
            widget.edit
                ? 'Appointment updated successfully'
                : 'Appointment created successfully',
            type: ToastType.success,
          );
          widget.onCreated?.call();
          // Close the drawer/dialog if still open
          if (mounted && Navigator.canPop(context)) {
            Navigator.pop(context);
          }
        },
      );
    } catch (e) {
      if (!mounted) return;
      ToastService.show(
        'Failed to save appointment: $e',
        type: ToastType.error,
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }
}
