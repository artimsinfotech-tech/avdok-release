import 'package:avdok/services/email_quota.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../database/database.dart';
import '../../../../Global/functions/mail_app_share.dart';
import '../../../../Global/functions/send_email_with_attachments.dart'
    show EmailAttachment;
import '../../../../Global/message_body/mail_app_text_bodies.dart';
import '../../../../Global/message_body/payslip_generated_body.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../services/globals.dart';

class SendPayslipViaEmailComp extends StatefulWidget {
  final String? employeeId;
  final AppUser? employee;
  final DateTime month;
  final String? netPay;
  final Uint8List? pdfBytes;

  const SendPayslipViaEmailComp({
    super.key,
    this.employeeId,
    this.employee,
    required this.month,
    this.netPay,
    this.pdfBytes,
  });

  static Future<bool?> show({
    required BuildContext context,
    String? employeeId,
    AppUser? employee,
    required DateTime month,
    String? netPay,
    Uint8List? pdfBytes,
  }) {
    return showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (context) => SendPayslipViaEmailComp(
        employeeId: employeeId,
        employee: employee,
        month: month,
        netPay: netPay,
        pdfBytes: pdfBytes,
      ),
    );
  }

  @override
  State<SendPayslipViaEmailComp> createState() =>
      _SendPayslipViaEmailCompState();
}

class _SendPayslipViaEmailCompState extends State<SendPayslipViaEmailComp> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _emailController = TextEditingController();
  bool _isLoading = false;
  bool _isSending = false;
  AppUser? _employee;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _employee = widget.employee;
    if (_employee != null) {
      _initializeEmail();
    } else if (widget.employeeId != null) {
      _loadEmployee();
    }
  }

  void _initializeEmail() {
    if (_employee == null) return;
    _emailController.text = _employee!.email ?? '';
  }

  Future<void> _loadEmployee() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final db = AppDatabase.instance;
      final emp = await (db.select(
        db.appUsers,
      )..where((t) => t.id.equals(widget.employeeId!))).getSingleOrNull();
      if (mounted) {
        setState(() {
          _employee = emp;
          _isLoading = false;
        });
        _initializeEmail();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'Failed to load employee details';
        });
      }
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _handleSend() async {
    if (!Globals.checkInternetWithToast()) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _isSending = true);
    try {
      final email = _emailController.text.trim();
      final employeeName = _employee?.name ?? 'Employee';
      final firmName = Globals.firmDetails?.firmName ?? 'Avdok';
      final monthLabel = DateFormat('MMMM yyyy').format(widget.month);
      final netPay = widget.netPay ?? '';

      final htmlBody = payslipGeneratedTemplate(
        employeeName: employeeName,
        monthYear: monthLabel,
        netPay: netPay,
        firmName: firmName,
        employeeId: _employee?.employeeId,
      );

      final body = <String, dynamic>{
        'to': email,
        'subject': 'Payslip for $monthLabel from $firmName',
        'html': htmlBody,
        'skip_user_check': true,
      };

      if (widget.pdfBytes != null) {
        final safeName = employeeName.replaceAll(RegExp(r'\s+'), '_');
        final monthKey = DateFormat('yyyy_MM').format(widget.month);
        body['attachments'] = [
          {
            'filename': 'payslip_${monthKey}_$safeName.pdf',
            'content': base64Encode(widget.pdfBytes!),
            'encoding': 'base64',
            'contentType': 'application/pdf',
          },
        ];
      }

      final response = await Supabase.instance.client.functions.invoke(
        'send_email',
        body: body,
      );

      if (!mounted) return;

      if (response.status == 200) {
        ToastService.show('Payslip sent to $email', type: ToastType.success);
        Navigator.of(context).pop(true);
      } else {
        ToastService.show('Failed to send email', type: ToastType.error);
      }
    } catch (e) {
      // Monthly email limit / inactive plan already explained in a dialog.
      if (mounted && !EmailQuota.handleSendError(e)) {
        ToastService.show('Error sending email: $e', type: ToastType.error);
      }
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  /// "Send from my email app": opens the user's own mail app (Android /
  /// iOS) with the payslip prefilled. Nothing is sent by Avdok.
  Future<void> _handleOpenMailApp() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final box = context.findRenderObject() as RenderBox?;
    final origin = (box != null && box.hasSize)
        ? box.localToGlobal(Offset.zero) & box.size
        : null;

    setState(() => _isSending = true);
    try {
      final email = _emailController.text.trim();
      final employeeName = _employee?.name ?? 'Employee';
      final firmName = Globals.firmDetails?.firmName ?? 'Avdok';
      final monthLabel = DateFormat('MMMM yyyy').format(widget.month);

      final safeName = employeeName.replaceAll(RegExp(r'\s+'), '_');
      final monthKey = DateFormat('yyyy_MM').format(widget.month);

      final opened = await MailAppShare.open(
        to: email,
        subject: 'Payslip for $monthLabel from $firmName',
        body: payslipMailText(
          employeeName: employeeName,
          monthYear: monthLabel,
          netPay: widget.netPay ?? '',
          firmName: firmName,
          employeeId: _employee?.employeeId,
        ),
        attachments: [
          if (widget.pdfBytes != null)
            EmailAttachment.pdf(
              'payslip_${monthKey}_$safeName.pdf',
              widget.pdfBytes!,
            ),
        ],
        sharePositionOrigin: origin,
      );
      if (mounted && opened) Navigator.of(context).pop(false);
    } catch (e) {
      if (mounted) {
        ToastService.show(
          'Could not open the email app',
          type: ToastType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: colorScheme.surface,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 40),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 400),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.2)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 20,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colorScheme.primary.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.email_rounded,
                      color: colorScheme.primary,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      'Send via Email',
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              if (_isLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_errorMessage != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    _errorMessage!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colorScheme.error),
                  ),
                )
              else ...[
                Text(
                  'Month: ${DateFormat('MMMM yyyy').format(widget.month)}',
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface.withValues(alpha: 0.7),
                  ),
                ),
                if (widget.netPay != null && widget.netPay!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Net Salary: ₹${widget.netPay}',
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: Colors.green.shade700,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                if (_employee != null) ...[
                  Text(
                    'Recipient: ${_employee!.name ?? "Unknown Employee"}',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.8),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                CustomTextField(
                  controller: _emailController,
                  title: 'Email Address',
                  hintText: 'Enter email address',
                  validate: true,
                  isRequired: true,
                  isEmail: true,
                  fillColor: colorScheme.primary.withValues(alpha: 0.05),
                ),
              ],
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _isSending
                          ? null
                          : () => Navigator.of(context).pop(),
                      style:
                          OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            side: BorderSide(
                              color: colorScheme.outline.withValues(alpha: 0.3),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ).copyWith(
                            mouseCursor: const WidgetStatePropertyAll(
                              SystemMouseCursors.click,
                            ),
                          ),
                      child: Text(
                        'Cancel',
                        style: textTheme.labelLarge?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.7),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: (_isLoading || _isSending)
                          ? null
                          : _handleSend,
                      style:
                          ElevatedButton.styleFrom(
                            backgroundColor: colorScheme.primary,
                            foregroundColor: colorScheme.onPrimary,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ).copyWith(
                            mouseCursor: const WidgetStatePropertyAll(
                              SystemMouseCursors.click,
                            ),
                          ),
                      child: _isSending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              'Send',
                              style: textTheme.labelLarge?.copyWith(
                                color: colorScheme.onPrimary,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
              if (MailAppShare.isSupported &&
                  !_isLoading &&
                  _errorMessage == null) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _isSending ? null : _handleOpenMailApp,
                  icon: const Icon(Icons.outbox_rounded, size: 18),
                  label: const Text('Send from my email app'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    foregroundColor: colorScheme.primary,
                    side: BorderSide(
                      color: colorScheme.primary.withValues(alpha: 0.5),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
