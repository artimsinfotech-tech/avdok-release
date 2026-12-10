import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../services/globals.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/widgets/custom_dropdown.dart';
import '../../../Global/widgets/custom_textfield.dart';

class AddSupportDialog extends StatefulWidget {
  const AddSupportDialog({super.key, this.asBottomSheet = false});

  final bool asBottomSheet;

  @override
  State<AddSupportDialog> createState() => _AddSupportDialogState();

  /// Shows the ticket form and returns `true` if a ticket was successfully
  /// submitted. Opens as a centered dialog by default, or as a modal bottom
  /// sheet (with safe area) when [asBottomSheet] is true.
  static Future<bool> show(BuildContext context, {bool? asBottomSheet}) async {
    final useBottomSheet = asBottomSheet ?? AppBreakpoints.isCompact(context);
    final result = useBottomSheet
        ? await showModalBottomSheet<bool>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            isDismissible: false,
            enableDrag: false,
            backgroundColor: Colors.transparent,
            builder: (_) => const AddSupportDialog(asBottomSheet: true),
          )
        : await showDialog<bool>(
            context: context,
            barrierDismissible: true,
            builder: (_) => const AddSupportDialog(),
          );
    return result == true;
  }
}

class _AddSupportDialogState extends State<AddSupportDialog> {
  final SupabaseClient _supa = Supabase.instance.client;
  final _formKey = GlobalKey<FormState>();
  final _subjectController = TextEditingController();
  final _descriptionController = TextEditingController();
  String _selectedCategory = 'General';
  String _selectedPriority = 'Medium';
  bool _isSubmitting = false;

  static const List<String> _categories = [
    'General',
    'Bug Report',
    'Feature Request',
    'Billing',
    'Account Issue',
    'Other',
  ];

  static const List<String> _priorities = ['Low', 'Medium', 'High', 'Urgent'];

  @override
  void dispose() {
    _subjectController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _submitTicket() async {
    if (!Globals.checkInternetWithToast()) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSubmitting = true);

    final userId = _supa.auth.currentUser?.id;
    final firmId = Globals.firmDetails?.id;

    try {
      await _supa.from('support_tickets').insert({
        'user_id': userId,
        'firm_id': firmId,
        'subject': _subjectController.text.trim(),
        'category': _selectedCategory,
        'description': _descriptionController.text.trim(),
        'priority': _selectedPriority,
      });

      if (mounted) {
        ToastService.show(
          'Support ticket submitted successfully',
          type: ToastType.success,
        );
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        ToastService.show(
          'Failed to submit ticket. Please try again.',
          type: ToastType.error,
        );
      }
    }
  }

  List<DropdownMenuItem<String>> _categoryItems() {
    return _categories
        .map((c) => DropdownMenuItem(value: c, child: Text(c)))
        .toList();
  }

  List<DropdownMenuItem<String>> _priorityItems() {
    return _priorities
        .map((p) => DropdownMenuItem(value: p, child: Text(p)))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final content = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: widget.asBottomSheet
            ? const BorderRadius.only(
                topLeft: Radius.circular(20),
                topRight: Radius.circular(20),
              )
            : BorderRadius.circular(20),
      ),
      constraints: BoxConstraints(
        maxWidth: widget.asBottomSheet ? double.infinity : 520,
        maxHeight: widget.asBottomSheet
            ? double.infinity
            : MediaQuery.of(context).size.height * 0.75,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: widget.asBottomSheet
              ? MainAxisSize.max
              : MainAxisSize.min,
          children: [
            // ── Header ──
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: colorScheme.outline.withValues(alpha: 0.8),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.support_agent_rounded,
                    color: colorScheme.tertiary,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'New Support Ticket',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    icon: const Icon(Icons.close_rounded),
                    splashRadius: 20,
                  ),
                ],
              ),
            ),

            // ── Body ──
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Category & Priority
                    Row(
                      children: [
                        Expanded(
                          child: CustomDropdown<String>(
                            value: _selectedCategory,
                            items: _categoryItems(),
                            onChanged: (val) {
                              if (val != null) {
                                setState(() => _selectedCategory = val);
                              }
                            },
                            hintText: 'Category',
                            isRequired: true,
                            title: 'Category',
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: CustomDropdown<String>(
                            value: _selectedPriority,
                            items: _priorityItems(),
                            onChanged: (val) {
                              if (val != null) {
                                setState(() => _selectedPriority = val);
                              }
                            },
                            hintText: 'Priority',
                            isRequired: true,
                            title: 'Priority',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Subject
                    CustomTextField(
                      controller: _subjectController,
                      hintText: 'Subject',
                      title: 'Subject',
                      isRequired: true,
                      validate: true,
                      capitalization: TextCapitalization.sentences,
                    ),
                    const SizedBox(height: 16),

                    // Description
                    CustomTextField(
                      controller: _descriptionController,
                      hintText: 'Describe your issue or request...',
                      title: 'Description',
                      isRequired: true,
                      validate: true,
                      minLines: 4,
                      maxLines: 6,
                      capitalization: TextCapitalization.sentences,
                    ),
                  ],
                ),
              ),
            ),

            // ── Footer ──
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Full-width divider
                Divider(
                  height: 1,
                  thickness: 1,
                  color: colorScheme.outline.withValues(alpha: 0.8),
                ),
                // Button container with padding
                Container(
                  padding: EdgeInsets.only(
                    left: 24,
                    right: 24,
                    top: 16,
                    bottom: widget.asBottomSheet
                        ? 16 + MediaQuery.of(context).padding.bottom
                        : 16,
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _isSubmitting ? null : _submitTicket,
                      icon: _isSubmitting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.add_rounded, size: 20),
                      label: Text(
                        _isSubmitting ? 'Submitting...' : 'Submit Ticket',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: colorScheme.primary,
                        foregroundColor: colorScheme.onPrimary,
                        disabledBackgroundColor: colorScheme.primary.withValues(
                          alpha: 0.5,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 14,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    return widget.asBottomSheet
        ? Align(alignment: Alignment.bottomCenter, child: content)
        : Dialog(
            clipBehavior: Clip.antiAlias,
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 40,
              vertical: 24,
            ),
            child: content,
          );
  }
}
