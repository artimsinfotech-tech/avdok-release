import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';

import '../../../../Global/functions/case_picker_sync.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';

/// "Tag case (optional)" on the bill form: pick the case the bill is for.
///
/// Lists the firm's cases (newest first, searchable); under partial sync the
/// list is completed through [CasePickerSync]. A tagged case that is not on
/// this device yet is still kept as the selection.
class InvoiceCaseTagField extends StatefulWidget {
  final String? caseId;
  final ValueChanged<String?> onChanged;
  final bool enabled;
  final Color? fillColor;

  /// Label above the field; null for none (the list filter).
  final String? title;
  final String clearTooltip;

  const InvoiceCaseTagField({
    super.key,
    required this.caseId,
    required this.onChanged,
    this.enabled = true,
    this.fillColor,
    this.title = 'Tag Case (optional)',
    this.clearTooltip = 'Delete case tag',
  });

  @override
  State<InvoiceCaseTagField> createState() => _InvoiceCaseTagFieldState();
}

class _InvoiceCaseTagFieldState extends State<InvoiceCaseTagField> {
  List<Case> _cases = [];
  List<Client> _clients = [];
  bool _loading = true;
  late final _caseSync = CasePickerSync(() {
    if (mounted) _load(quiet: true);
  });

  @override
  void initState() {
    super.initState();
    _load().then((_) => _caseSync.start());
  }

  @override
  void dispose() {
    _caseSync.dispose();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet && mounted) setState(() => _loading = true);
    try {
      final db = AppDatabase.instance;
      final firmId = Globals.firmDetails?.id;
      if (firmId != null) {
        final cases =
            await (db.select(db.cases)
                  ..where(
                    (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
                  )
                  ..orderBy([
                    (t) => OrderingTerm(
                      expression: t.caseFillingDate,
                      mode: OrderingMode.desc,
                    ),
                  ]))
                .get();
        final clients =
            await (db.select(db.clients)..where(
                  (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
                ))
                .get();
        if (mounted) {
          setState(() {
            _cases = cases;
            _clients = clients;
          });
        }
      }
    } catch (e) {
      debugPrint('InvoiceCaseTagField: could not load cases: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String? _clientName(String? id) {
    if (id == null) return null;
    return _clients.where((c) => c.id == id).firstOrNull?.name;
  }

  /// "Applicant vs Respondent (case number)", the client side resolved from
  /// the client record, the other side as typed on the case.
  String _label(Case c) {
    String? applicant = c.applicantName;
    String? respondent = c.respondentName;
    if (c.courtProceeding == 'Applicant') {
      applicant = _clientName(c.applicantClientId);
    } else if (c.courtProceeding == 'Respondent') {
      respondent = _clientName(c.respondentClientId);
    }
    final star = c.courtProceeding == 'Applicant' ? ' ★' : '';
    final star2 = c.courtProceeding == 'Respondent' ? ' ★' : '';
    return '${applicant ?? 'N/A'}$star vs ${respondent ?? 'N/A'}$star2'
        ' (${c.caseNumber ?? 'No Case Number'})';
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.caseId;
    final known = selected != null && _cases.any((c) => c.id == selected);
    return Row(
      crossAxisAlignment: widget.title == null
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.end,
      children: [
        Expanded(
          child: CustomDropdown<String>(
            // A tagged case that is not on this device yet has no menu item.
            value: known ? selected : null,
            title: widget.title,
            hintText: selected != null && !known
                ? (_loading ? 'Loading case…' : 'Tagged case')
                : 'Select a case',
            isRequired: false,
            isLoading: _loading,
            showSearch: true,
            searchHintText: 'Search cases...',
            fillColor: widget.fillColor,
            menuMaxHeight: 400,
            readOnly: !widget.enabled,
            onSearchChanged: _caseSync.onSearch,
            searchTextBuilder: (item) =>
                _label(_cases.firstWhere((c) => c.id == item.value)),
            items: [
              for (final c in _cases)
                DropdownMenuItem<String>(
                  value: c.id,
                  child: Text(
                    _label(c),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: widget.onChanged,
          ),
        ),
        if (selected != null && widget.enabled) ...[
          const SizedBox(width: 8),
          Tooltip(
            message: widget.clearTooltip,
            child: IconButton(
              onPressed: () => widget.onChanged(null),
              icon: Icon(
                Icons.delete_outline_rounded,
                size: 20,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
