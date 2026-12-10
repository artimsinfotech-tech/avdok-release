import 'package:material_ui/material_ui.dart';

import '../../../../database/database.dart';
import '../../Accounts/Invoice/Common/invoice_reference_details.dart';

/// An optional invoice column in the General Ledger and Sale Analysis
/// reports: the four reference details plus the invoice subject.
enum ReportExtraColumn {
  fileNumber(InvoiceReferenceField.fileNumber),
  sourcingPersonName(InvoiceReferenceField.sourcingPersonName),
  sourcingPersonPhoneNumber(InvoiceReferenceField.sourcingPersonPhoneNumber),
  loanAccountNumber(InvoiceReferenceField.loanAccountNumber),
  subject(null);

  const ReportExtraColumn(this._reference);

  final InvoiceReferenceField? _reference;

  /// Name in the dialog and the Excel header.
  String get label => _reference?.label ?? 'Subject';

  /// Shorter header used in the PDF.
  String get printLabel => _reference?.printLabel ?? 'Subject';

  /// Free text that runs long: wider column, left-aligned.
  bool get isLongText => _reference == null;

  /// Relative width of the PDF column.
  int get pdfFlex => isLongText ? 4 : 2;

  /// The value typed on [invoice], trimmed; empty when there is none.
  String valueOf(Invoice invoice) => ((_reference?.valueOf(invoice) ??
              (this == subject ? invoice.subject : null)) ??
          '')
      .trim();
}

/// The extra invoice columns the user last chose for General Ledger and Sale
/// Analysis exports. Kept for the session so repeated exports start from it.
Set<ReportExtraColumn> _lastChoice = {};

/// Asks which invoice reference columns (file number, sourcing person, loan
/// account, sourcing person phone) to add to a report export.
///
/// Returns the chosen fields (possibly empty), or null when the user cancels.
Future<Set<ReportExtraColumn>?> showReportExtraColumnsDialog(
  BuildContext context,
) {
  return showDialog<Set<ReportExtraColumn>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ReportExtraColumnsDialog(initial: _lastChoice),
  );
}

class _ReportExtraColumnsDialog extends StatefulWidget {
  final Set<ReportExtraColumn> initial;

  const _ReportExtraColumnsDialog({required this.initial});

  @override
  State<_ReportExtraColumnsDialog> createState() =>
      _ReportExtraColumnsDialogState();
}

class _ReportExtraColumnsDialogState extends State<_ReportExtraColumnsDialog> {
  late final Set<ReportExtraColumn> _selected = {...widget.initial};

  bool get _allSelected =>
      _selected.length == ReportExtraColumn.values.length;

  void _toggleAll() {
    setState(() {
      if (_allSelected) {
        _selected.clear();
      } else {
        _selected.addAll(ReportExtraColumn.values);
      }
    });
  }

  void _continue() {
    _lastChoice = {..._selected};
    Navigator.pop(context, {..._selected});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Container(
        width: 440,
        decoration: BoxDecoration(
          color: theme.scaffoldBackgroundColor,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.5)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.2),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        clipBehavior: Clip.hardEdge,
        child: Material(
          color: Colors.transparent,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header — no close button; Cancel is in the footer.
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.6,
                  ),
                  border: Border(
                    bottom: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.3),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: colorScheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.view_column_rounded,
                        color: colorScheme.primary,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Extra Columns',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${_selected.length} of ${ReportExtraColumn.values.length} selected',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: _toggleAll,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        backgroundColor: _allSelected
                            ? colorScheme.primary.withValues(alpha: 0.1)
                            : colorScheme.surface,
                        foregroundColor: colorScheme.primary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: BorderSide(
                            color: colorScheme.primary.withValues(alpha: 0.25),
                          ),
                        ),
                      ),
                      icon: Icon(
                        _allSelected
                            ? Icons.deselect_rounded
                            : Icons.select_all_rounded,
                        size: 16,
                      ),
                      label: Text(
                        _allSelected ? 'Deselect All' : 'Select All',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Choose the invoice details (including the subject) to show as extra columns in the report.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              ),
              for (final field in ReportExtraColumn.values)
                CheckboxListTile(
                  value: _selected.contains(field),
                  onChanged: (v) => setState(() {
                    if (v == true) {
                      _selected.add(field);
                    } else {
                      _selected.remove(field);
                    }
                  }),
                  title: Text(
                    field.label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: _selected.contains(field)
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                  controlAffinity: ListTileControlAffinity.leading,
                  activeColor: colorScheme.primary,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                ),
              const SizedBox(height: 8),
              // Footer
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest,
                  border: Border(
                    top: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.5),
                    ),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: _continue,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: colorScheme.primary,
                        foregroundColor: colorScheme.onPrimary,
                      ),
                      child: const Text('Continue'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The extra column values typed on [invoice], for the columns that have a
/// value.
Map<ReportExtraColumn, String> invoiceReferences(Invoice invoice) => {
  for (final column in ReportExtraColumn.values)
    if (column.valueOf(invoice).isNotEmpty) column: column.valueOf(invoice),
};

/// [picked] in the fixed column order used by every report.
List<ReportExtraColumn> orderedExtraColumns(Set<ReportExtraColumn> picked) =>
    ReportExtraColumn.values.where(picked.contains).toList();
