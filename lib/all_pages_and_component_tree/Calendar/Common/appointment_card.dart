import 'package:avdok/services/email_quota.dart';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/globals.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/message_body/appointment_cancelled_body.dart';
import 'add_or_edit_appointment.dart';

class AppointmentCard extends StatefulWidget {
  final Appointment appointment;
  final Client? client;
  final AppUser? appointmentForUser;
  final AppUser? createdByUser;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onDeleted;

  const AppointmentCard({
    super.key,
    required this.appointment,
    this.client,
    this.appointmentForUser,
    this.createdByUser,
    this.onEdit,
    this.onDelete,
    this.onDeleted,
  });

  @override
  State<AppointmentCard> createState() => _AppointmentCardState();
}

class _AppointmentCardState extends State<AppointmentCard> {
  String _getCustomerName() {
    // If clientId exists, fetch from client table
    if (widget.client != null) {
      return widget.client!.name ?? widget.appointment.customerName ?? 'N/A';
    }
    // Otherwise use customerName from appointment
    return widget.appointment.customerName ?? 'N/A';
  }

  String? _getPhoneNumber() {
    // If clientId exists, fetch from client table
    if (widget.client != null && widget.client!.contactNumber1 != null) {
      return widget.client!.contactNumber1;
    }
    // Otherwise use from appointment
    return widget.appointment.customerPhoneNumber;
  }

  String? _getEmail() {
    // If clientId exists, fetch from client table
    if (widget.client != null && widget.client!.email != null) {
      return widget.client!.email;
    }
    // Otherwise use from appointment
    return widget.appointment.customerEmail;
  }

  String _getAppointmentForName() {
    // If appointmentForUser is provided, use it
    if (widget.appointmentForUser != null) {
      return widget.appointmentForUser!.name ?? 'N/A';
    }
    // Otherwise fallback to appointmentFor ID or N/A
    return widget.appointment.appointmentFor ?? 'N/A';
  }

  String _getCreatedByName() {
    // If createdByUser is provided, use it
    if (widget.createdByUser != null) {
      return widget.createdByUser!.name ?? 'N/A';
    }
    // Otherwise fallback to createdBy ID or N/A
    return widget.appointment.createdBy ?? 'N/A';
  }

  String _formatTime(DateTime? dateTime) {
    if (dateTime == null) return '--:--';
    final hour = dateTime.hour > 12 ? dateTime.hour - 12 : dateTime.hour;
    final minute = dateTime.minute.toString().padLeft(2, '0');
    final period = dateTime.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $period';
  }

  String _formatDate(DateTime? dateTime) {
    if (dateTime == null) return 'N/A';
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
    return '${months[dateTime.month - 1]} ${dateTime.day}, ${dateTime.year}';
  }

  Future<void> _handleEdit() async {
    if (!Globals.checkInternetWithToast()) return;

    if (!mounted) return;

    if (AppBreakpoints.isCompact(context)) {
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (context) =>
            AddOrEditAppointment(appointment: widget.appointment, edit: true),
      );
    } else {
      await showGeneralDialog(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Edit Appointment',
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
                child: AddOrEditAppointment(
                  appointment: widget.appointment,
                  edit: true,
                ),
              ),
            ),
          );
        },
        transitionBuilder: (context, animation, secondaryAnimation, child) {
          return SlideTransition(
            position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
                .animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeInOutCubic,
                  ),
                ),
            child: child,
          );
        },
      );
    }
  }

  Future<void> _handleDelete() async {
    if (!Globals.checkInternetWithToast()) return;

    if (!mounted) return;

    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Appointment?',
      message:
          'Are you sure you want to delete this appointment? If the appointment is deleted, the customer will receive an email for cancellation of appointment.',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {},
    );

    if (confirmed != true || !mounted) return;

    try {
      final db = AppDatabase.instance;
      final currentUserId = Globals.userDetails?.id;
      final onDeletedCallback = widget.onDeleted;
      final currentAppointment = widget.appointment;

      // Prepare sync operations
      final ops = <SyncOp>[
        SyncOp(
          tableName: 'appointments',
          type: SyncType.delete,
          description: 'Deleted appointment',
          data: {'id': currentAppointment.id},
        ),
      ];

      // Send cancellation email to customer if email exists
      await _sendCancellationEmail();

      // Send cancellation notification to advocate (appointment_for) if not deleted by themselves
      if (currentAppointment.appointmentFor != null &&
          currentAppointment.appointmentFor != currentUserId) {
        await _sendAdvocateCancellationNotification(ops);
      }

      // Sync to cloud
      await LocalToCloud.syncData(ops: ops, popOnSuccess: false);

      ToastService.show(
        'Appointment deleted successfully',
        type: ToastType.success,
      );

      onDeletedCallback?.call();

      // Soft delete: Update rowDeleted to true
      // This will trigger a UI rebuild that may unmount this card
      await db
          .into(db.appointments)
          .insert(
            currentAppointment.copyWith(rowDeleted: true),
            mode: InsertMode.insertOrReplace,
          );
    } catch (e) {
      ToastService.show(
        'Failed to delete appointment: $e',
        type: ToastType.error,
      );
    }
  }

  /// Send cancellation email to customer
  Future<void> _sendCancellationEmail() async {
    try {
      String? emailToSend;
      String? customerName;

      // Get email from client or appointment
      if (widget.client != null &&
          widget.client!.email != null &&
          widget.client!.email!.trim().isNotEmpty) {
        emailToSend = widget.client!.email!.trim();
        customerName =
            widget.client!.name ??
            widget.appointment.customerName ??
            'Customer';
      } else if (widget.appointment.customerEmail != null &&
          widget.appointment.customerEmail!.trim().isNotEmpty) {
        emailToSend = widget.appointment.customerEmail!.trim();
        customerName = widget.appointment.customerName ?? 'Customer';
      }

      // Fallback: if no email found locally, try Supabase cloud for existing clients
      if (emailToSend == null && widget.appointment.clientId != null) {
        try {
          final response = await Supabase.instance.client
              .from('clients')
              .select('email, name')
              .eq('id', widget.appointment.clientId!)
              .maybeSingle();

          if (response != null && response['email'] != null) {
            final email = (response['email'] as String).trim();
            if (email.isNotEmpty) {
              emailToSend = email;
              customerName =
                  (response['name'] as String?) ??
                  widget.appointment.customerName ??
                  'Customer';
            }
          }
        } catch (e) {
          debugPrint('Error fetching client email from Supabase cloud: $e');
        }
      }

      if (emailToSend == null || customerName == null) {
        debugPrint('No email found for customer, skipping cancellation email');
        return;
      }

      // Get firm and advocate names
      String firmName = 'Our Firm';
      String advocateName = 'Advocate';

      final firmDetails = Globals.firmDetails;
      if (firmDetails != null) {
        firmName = firmDetails.firmName;
      }

      if (widget.appointmentForUser != null) {
        advocateName = widget.appointmentForUser!.name ?? 'Advocate';
      }

      // Format appointment date and time
      final appointmentDateStr = widget.appointment.appointmentDate != null
          ? DateFormat(
              'EEEE, MMM d, yyyy',
            ).format(widget.appointment.appointmentDate!)
          : 'N/A';
      final startTimeStr = widget.appointment.fromTime != null
          ? DateFormat('h:mm a').format(widget.appointment.fromTime!)
          : 'N/A';
      final endTimeStr = widget.appointment.toTime != null
          ? DateFormat('h:mm a').format(widget.appointment.toTime!)
          : 'N/A';

      // Generate email HTML
      final htmlBody = appointmentCancelledTemplate(
        customerName: customerName,
        appointmentDate: appointmentDateStr,
        startTime: startTimeStr,
        endTime: endTimeStr,
        firmName: firmName,
        advocateName: advocateName,
        firmDetails: firmDetails,
      );

      // Send email via edge function
      Supabase.instance.client.functions
          .invoke(
            'send_email',
            body: {
              'to': emailToSend,
              'subject': 'Appointment Cancelled - $firmName',
              'html': htmlBody,
              'skip_user_check': true,
            },
          )
          .then((_) {
            debugPrint('Cancellation email sent to $emailToSend');
          })
          .catchError((e) {
            // Monthly email limit / inactive plan: say so; the deletion stands.
            if (!EmailQuota.handleSendError(e)) {
              debugPrint('Error sending cancellation email: $e');
            }
          });
    } catch (e) {
      debugPrint('Error preparing cancellation email: $e');
      // Don't fail the deletion if email fails
    }
  }

  /// Send cancellation notification to advocate
  Future<void> _sendAdvocateCancellationNotification(List<SyncOp> ops) async {
    try {
      // Get the user_id (auth UUID) for the advocate
      AppUser? advocateUser;

      // Try to use the provided appointmentForUser first
      if (widget.appointmentForUser != null &&
          widget.appointmentForUser!.userId != null) {
        advocateUser = widget.appointmentForUser;
      } else if (widget.appointment.appointmentFor != null) {
        // Load from database if not provided
        final db = AppDatabase.instance;
        final users = await (db.select(
          db.appUsers,
        )..where((t) => t.id.equals(widget.appointment.appointmentFor!))).get();
        if (users.isNotEmpty && users.first.userId != null) {
          advocateUser = users.first;
        }
      }

      if (advocateUser == null || advocateUser.userId == null) {
        debugPrint('No advocate user_id found, skipping notification');
        return;
      }

      // Format appointment date and time
      final appointmentDateStr = widget.appointment.appointmentDate != null
          ? DateFormat(
              'EEEE, MMM d, yyyy',
            ).format(widget.appointment.appointmentDate!)
          : 'N/A';
      final timeStr =
          widget.appointment.fromTime != null &&
              widget.appointment.toTime != null
          ? '${DateFormat('h:mm a').format(widget.appointment.fromTime!)} - ${DateFormat('h:mm a').format(widget.appointment.toTime!)}'
          : 'N/A';

      // Create notification
      ops.add(
        SyncOp(
          tableName: 'notifications',
          type: SyncType.insert,
          data: {
            'id': const Uuid().v4(),
            'title': 'Appointment Cancelled',
            'text':
                'The appointment on $appointmentDateStr from $timeStr has been cancelled.',
            'route_page':
                'calendar_appointments:${widget.appointment.appointmentDate?.toIso8601String().split('T').first ?? ''}',
            'send_to': [advocateUser.userId],
          },
        ),
      );

      debugPrint(
        'Cancellation notification created for advocate ${widget.appointment.appointmentFor}',
      );
    } catch (e) {
      debugPrint('Error creating advocate cancellation notification: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final customerName = _getCustomerName();
    final phoneNumber = _getPhoneNumber();
    final email = _getEmail();
    final appointmentForName = _getAppointmentForName();
    final createdByName = _getCreatedByName();
    final timeSlot =
        '${_formatTime(widget.appointment.fromTime)} - ${_formatTime(widget.appointment.toTime)}';
    final date = _formatDate(widget.appointment.appointmentDate);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colorScheme.outline.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: colorScheme.outline.withValues(alpha: 1),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header with name and action buttons
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  customerName,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                  softWrap: true,
                ),
              ),
              const SizedBox(width: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final isPhone = constraints.maxWidth < 600;
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.onEdit != null)
                        IconButton(
                          onPressed: _handleEdit,
                          icon: Icon(
                            Icons.edit_outlined,
                            size: 18,
                            color: colorScheme.primary,
                          ),
                          tooltip: 'Edit Appointment',
                          padding: EdgeInsets.zero,
                          constraints: BoxConstraints(
                            minWidth: isPhone ? 22 : 32,
                            minHeight: isPhone ? 22 : 32,
                          ),
                        ),
                      if (widget.onDelete != null) ...[
                        const SizedBox(width: 0),
                        IconButton(
                          onPressed: _handleDelete,
                          icon: Icon(
                            Icons.delete_outline,
                            size: 18,
                            color: colorScheme.error,
                          ),
                          tooltip: 'Delete Appointment',
                          padding: EdgeInsets.zero,
                          constraints: BoxConstraints(
                            minWidth: isPhone ? 22 : 32,
                            minHeight: isPhone ? 22 : 32,
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Contact Information
          if (phoneNumber != null || email != null) ...[
            Row(
              children: [
                if (phoneNumber != null) ...[
                  InkWell(
                    onTap: () async {
                      final Uri phoneUri = Uri.parse('tel:$phoneNumber');
                      if (await canLaunchUrl(phoneUri)) {
                        await launchUrl(phoneUri);
                      }
                    },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.phone_outlined,
                          size: 16,
                          color: colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          phoneNumber,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.primary,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (email != null) ...[
                  if (phoneNumber != null) const SizedBox(width: 16),
                  Icon(
                    Icons.email_outlined,
                    size: 16,
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      email,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.7),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
          ],

          // Date and Time Slot
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.calendar_today_rounded,
                      size: 14,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      date,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.tertiary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.access_time_rounded,
                      size: 14,
                      color: colorScheme.tertiary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      timeSlot,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.tertiary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(color: colorScheme.outline.withValues(alpha: 0.8)),
          const SizedBox(height: 8),

          // Appointment For and Created By
          LayoutBuilder(
            builder: (context, constraints) {
              final isPhone = constraints.maxWidth < 600;

              return isPhone
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.person_outline_rounded,
                              size: 16,
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Appointment For: $appointmentForName',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.7,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                      ],
                    )
                  : Row(
                      children: [
                        Icon(
                          Icons.person_outline_rounded,
                          size: 16,
                          color: colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Appointment For: $appointmentForName',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.7,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Icon(
                                Icons.person_add_outlined,
                                size: 16,
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Created By: $createdByName',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.onSurface.withValues(
                                    alpha: 0.7,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
            },
          ),
        ],
      ),
    );
  }
}
