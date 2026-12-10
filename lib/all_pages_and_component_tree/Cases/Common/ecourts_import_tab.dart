import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide Column;
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../Global/functions/user_permission.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/widgets/custom_dropdown.dart';
import '../../../database/database.dart';
import '../../../database/local_to_cloud.dart';
import '../../../services/globals.dart';
import 'Functions/case_import.dart';
import 'import_widgets.dart';

/// eCourts tab of Import Cases: choosing the myCases.txt the eCourts Services
/// app exports imports its cases straight away — linked to the firm's
/// clients, with the chosen advocate and their hearing dates.
class ECourtsImportTab extends StatefulWidget {
  const ECourtsImportTab({super.key, this.onImportingChanged});

  /// Called when an import starts and when it ends, so the drawer can warn
  /// before it is closed mid-upload.
  final ValueChanged<bool>? onImportingChanged;

  @override
  State<ECourtsImportTab> createState() => _ECourtsImportTabState();
}

class _ECourtsImportTabState extends State<ECourtsImportTab>
    with AutomaticKeepAliveClientMixin {
  bool _isImporting = false;

  /// The side the firm is on when neither party is one of its clients yet.
  String _defaultSide = 'Applicant';
  List<AppUser> _advocates = [];
  String? _advocateId;

  String? _fileName;

  /// Why nothing from the last file was imported.
  String? _error;

  /// What the last file held, and whether it was imported.
  CaseImportPlan? _plan;
  bool _imported = false;

  /// CNR (or case number) of each case in the last file, by position.
  Map<int, String> _caseLabels = {};

  // Keeps the last result when switching import tabs.
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loadAdvocates();
  }

  /// The advocates the cases can be assigned to — like the Add Case form,
  /// only yourself without "view all" on cases — with yourself preselected.
  Future<void> _loadAdvocates() async {
    final user = Globals.userDetails;
    final firmId = Globals.firmDetails?.id;
    if (user == null || firmId == null) return;

    final db = AppDatabase.instance;
    var advocates =
        await (db.select(db.appUsers)
              ..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.hasEnrolementNo.equals(true) &
                    t.terminated.equals(false) &
                    t.rowDeleted.equals(false),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.name)]))
            .get();
    final permission = await userPermission('cases');
    if (!permission.hasCanViewAll) {
      advocates = advocates
          .where((a) => a.userId != null && a.userId == user.userId)
          .toList();
    }
    if (!mounted) return;
    setState(() {
      _advocates = advocates;
      _advocateId =
          advocates.where((a) => a.id == user.id).firstOrNull?.id ??
          (advocates.length == 1 ? advocates.first.id : null);
    });
  }

  Future<void> _pickAndImport() async {
    if (_isImporting) return;
    if (!Globals.checkInternetWithToast()) return;
    setState(() => _isImporting = true);
    widget.onImportingChanged?.call(true);

    String? fileName;
    var saving = false;
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['txt'],
        allowMultiple: false,
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      fileName = file.name;
      if (!file.name.toLowerCase().endsWith('.txt')) {
        ToastService.show(
          'Only .txt files are accepted',
          type: ToastType.error,
        );
        return;
      }
      final content = file.bytes != null
          ? utf8.decode(file.bytes!, allowMalformed: true)
          : (file.path != null ? await File(file.path!).readAsString() : null);
      if (content == null || content.trim().isEmpty) {
        ToastService.show('The selected file is empty', type: ToastType.error);
        return;
      }

      final parsed = await readECourtsExport(
        content,
        defaultSide: _defaultSide,
      );
      final plan = await planCaseImport(parsed, advocateId: _advocateId);
      if (plan.canImport) {
        saving = true;
        await LocalToCloud.insertAll(buildCaseImportOps(plan));
        ToastService.show(plan.summary, type: ToastType.success);
      }
      if (!mounted) return;
      setState(() {
        _fileName = file.name;
        _plan = plan;
        _imported = plan.canImport;
        _error = null;
        _caseLabels = {
          for (final row in parsed.rows)
            row.rowNumber: row['cnr_number'] ?? row.label,
        };
      });
    } on CaseImportException catch (e) {
      _showFailure(fileName, e.message);
    } catch (e) {
      debugPrint('eCourts import error: $e');
      if (saving) {
        ToastService.show(
          'Import failed, nothing was saved',
          type: ToastType.error,
        );
        _showFailure(
          fileName,
          'Import failed and nothing was saved. Check your internet '
          'connection and try again.\n$e',
        );
      } else {
        _showFailure(fileName, 'Could not read the file: $e');
      }
    } finally {
      widget.onImportingChanged?.call(false);
      if (mounted) setState(() => _isImporting = false);
    }
  }

  void _showFailure(String? fileName, String message) {
    if (!mounted) return;
    setState(() {
      _fileName = fileName;
      _plan = null;
      _imported = false;
      _error = message;
    });
  }

  /// [issues] with each case's CNR (or number) as its first line, since an
  /// eCourts file has no row numbers to point at.
  List<CaseImportIssue> _labelled(List<CaseImportIssue> issues) => [
    for (final issue in issues)
      CaseImportIssue(issue.rowNumber, [
        ?_caseLabels[issue.rowNumber],
        ...issue.messages,
      ]),
  ];

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final plan = _plan;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildInstructionCard(theme, colorScheme),
          const SizedBox(height: 16),
          _buildSettingsCard(theme, colorScheme),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _isImporting ? null : _pickAndImport,
            style:
                FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30),
                  ),
                ).copyWith(
                  mouseCursor: WidgetStateProperty.all(
                    SystemMouseCursors.click,
                  ),
                ),
            icon: _isImporting
                ? const ImportButtonSpinner()
                : const Icon(Icons.folder_open_rounded),
            label: Text(
              _isImporting
                  ? 'Importing…'
                  : (_fileName == null
                        ? 'Choose .txt file'
                        : 'Choose another file'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 12),
          Text.rich(
            TextSpan(
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              children: [
                const TextSpan(text: 'Supports '),
                TextSpan(
                  text: 'myCases.txt',
                  style: TextStyle(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const TextSpan(text: ' (District Courts) and '),
                TextSpan(
                  text: 'hcMyCases.txt',
                  style: TextStyle(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const TextSpan(
                  text:
                      ' exported by the eCourts Services app. The cases are '
                      'imported as soon as you choose the file.',
                ),
              ],
            ),
            textAlign: TextAlign.center,
          ),
          if (_error != null) ...[
            const SizedBox(height: 20),
            ImportNotice(
              icon: Icons.error_outline_rounded,
              color: colorScheme.error,
              title: _fileName,
              message: _error!,
            ),
          ],
          if (plan != null) ...[
            const SizedBox(height: 20),
            ..._buildResult(plan, colorScheme),
          ],
        ],
      ),
    );
  }

  Widget _buildInstructionCard(ThemeData theme, ColorScheme colorScheme) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Icon(
            Icons.description_outlined,
            size: 40,
            color: colorScheme.onSurface.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 12),
          Text(
            'Import from eCourts Services App',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Open the eCourts Services app → My Cases → tap the menu → '
            'Export Cases.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          Text.rich(
            TextSpan(
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              children: [
                const TextSpan(text: 'The app will save a '),
                TextSpan(
                  text: 'myCases.txt',
                  style: TextStyle(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const TextSpan(
                  text:
                      ' file (JSON format) to your phone. Select that file '
                      'below to import all your cases into Avdok.',
                ),
              ],
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  /// What the export doesn't say: the firm's side and its advocate.
  Widget _buildSettingsCard(ThemeData theme, ColorScheme colorScheme) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CustomDropdown<String>(
            value: _defaultSide,
            title: 'Your firm represents',
            hintText: 'Select side',
            validate: false,
            readOnly: _isImporting,
            items: const [
              DropdownMenuItem(
                value: 'Applicant',
                child: Text('Applicant / Petitioner'),
              ),
              DropdownMenuItem(value: 'Respondent', child: Text('Respondent')),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _defaultSide = value);
            },
          ),
          const SizedBox(height: 6),
          Text(
            'Used when neither party is one of your clients yet; otherwise '
            "the client's side is used.",
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          CustomDropdown<String>(
            value: _advocateId,
            title: 'Advocate for these cases',
            hintText: _advocates.isEmpty ? 'No advocates' : 'Select advocate',
            validate: false,
            readOnly: _isImporting,
            items: [
              for (final advocate in _advocates)
                DropdownMenuItem(
                  value: advocate.id,
                  child: Text(advocate.name ?? ''),
                ),
            ],
            onChanged: (value) => setState(() => _advocateId = value),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildResult(CaseImportPlan plan, ColorScheme colorScheme) {
    return [
      if (_imported)
        ImportNotice(
          icon: Icons.check_circle_outline_rounded,
          color: Colors.green.shade700,
          title: plan.summary,
          message: 'They are in your cases list now, from $_fileName.',
        )
      else if (plan.caseCount == 0)
        ImportNotice(
          icon: Icons.info_outline_rounded,
          color: colorScheme.onSurfaceVariant,
          title: _fileName,
          message: plan.skipped.isNotEmpty && plan.errors.isEmpty
              ? 'Nothing new to import: every case in this file is already '
                    'in Avdok.'
              : 'Nothing was imported. See the cases listed below.',
        )
      else
        for (final blocker in plan.blockers) ...[
          ImportNotice(
            icon: Icons.block_rounded,
            color: colorScheme.error,
            title: 'Nothing was imported',
            message: blocker,
          ),
          const SizedBox(height: 12),
        ],
      if (plan.errors.isNotEmpty) ...[
        const SizedBox(height: 20),
        ImportIssueList(
          title: 'Not imported',
          issues: _labelled(plan.errors),
          color: colorScheme.error,
          itemLabel: 'Case',
        ),
      ],
      if (plan.skipped.isNotEmpty) ...[
        const SizedBox(height: 20),
        ImportIssueList(
          title: 'Skipped — already in Avdok',
          issues: _labelled(plan.skipped),
          color: colorScheme.onSurfaceVariant,
          itemLabel: 'Case',
        ),
      ],
    ];
  }
}
