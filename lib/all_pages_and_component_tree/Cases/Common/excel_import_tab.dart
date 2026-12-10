import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../Global/toast/toast_service.dart';
import '../../../Global/widgets/custom_dropdown.dart';
import '../../../database/database.dart';
import '../../../database/local_to_cloud.dart';
import '../../../services/designation_service.dart';
import '../../../services/globals.dart';
import 'Functions/case_import.dart';
import 'import_widgets.dart';

/// Excel tab of Import Cases: download the blank format, upload the filled-in
/// copy, review which clients and advocates it links to or adds, then import.
class ExcelImportTab extends StatefulWidget {
  const ExcelImportTab({super.key, this.onImportingChanged});

  /// Called when an import starts and when it ends, so the drawer can warn
  /// before it is closed mid-upload.
  final ValueChanged<bool>? onImportingChanged;

  @override
  State<ExcelImportTab> createState() => _ExcelImportTabState();
}

class _ExcelImportTabState extends State<ExcelImportTab>
    with AutomaticKeepAliveClientMixin {
  static const _formatFileName = 'Avdok Case Import Format';

  bool _isDownloading = false;
  bool _isReading = false;
  bool _isImporting = false;
  bool _isDownloadingErrors = false;

  String? _fileName;
  Uint8List? _fileBytes;
  ParsedCaseImport? _parsed;
  CaseImportPlan? _plan;

  /// Why the uploaded file can't be used at all.
  String? _fileError;

  /// Why the last import attempt failed (nothing was saved).
  String? _importError;

  /// What the last successful import did.
  String? _importSummary;

  /// Rows of the imported file that were left out, kept on screen after the
  /// import so the user can still see (and download) what needs fixing.
  List<CaseImportIssue> _leftoverErrors = const [];
  List<CaseImportIssue> _leftoverSkipped = const [];

  List<DesignationData> _designations = [];
  String? _designationId;

  // Keeps the uploaded file and its review when switching import tabs.
  @override
  bool get wantKeepAlive => true;

  bool get _isBusy =>
      _isDownloading || _isDownloadingErrors || _isReading || _isImporting;

  Future<void> _downloadFormat() async {
    if (_isBusy) return;
    setState(() => _isDownloading = true);
    try {
      final message = await _saveFormat(
        buildCaseImportTemplate(),
        baseName: _formatFileName,
        what: 'Excel format',
      );
      if (message != null) {
        ToastService.show(message, type: ToastType.success);
      }
    } catch (e) {
      debugPrint('Case import format download error: $e');
      ToastService.show(
        'Could not download the Excel format: $e',
        type: ToastType.error,
      );
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  /// Saves the format where a download is expected: the browser's downloads
  /// on web, the system "Save to" sheet on phones, and the Downloads folder
  /// on desktop (the sandboxed macOS app may only write there). Returns a
  /// message saying where, or null if the user cancelled.
  Future<String?> _saveFormat(
    Uint8List bytes, {
    required String baseName,
    required String what,
  }) async {
    final fileName = '$baseName.xlsx';
    if (kIsWeb) {
      await FilePicker.saveFile(fileName: fileName, bytes: bytes);
      return '$what downloaded';
    }
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      final path = await FilePicker.saveFile(
        dialogTitle: 'Save $what',
        fileName: fileName,
        bytes: bytes,
      );
      return path == null ? null : '$what saved';
    }

    final dir =
        await getDownloadsDirectory() ??
        await getApplicationDocumentsDirectory();
    var path = p.join(dir.path, fileName);
    for (var i = 1; File(path).existsSync(); i++) {
      path = p.join(dir.path, '$baseName ($i).xlsx');
    }
    await File(path).writeAsBytes(bytes);
    return '$what saved to $path';
  }

  /// Downloads a copy of the format holding only the rows that weren't
  /// imported, with the reason beside each, to correct and upload again.
  Future<void> _downloadErrorRows() async {
    final bytes = _fileBytes;
    final errors = _plan?.errors ?? _leftoverErrors;
    if (bytes == null || errors.isEmpty || _isBusy) return;
    setState(() => _isDownloadingErrors = true);
    try {
      final base = p.basenameWithoutExtension(_fileName ?? 'cases');
      final message = await _saveFormat(
        buildCaseImportErrorFile(bytes, errors),
        baseName: '$base - rows to fix',
        what: 'Rows to fix',
      );
      if (message != null) {
        ToastService.show(message, type: ToastType.success);
      }
    } catch (e) {
      debugPrint('Case import error rows download error: $e');
      ToastService.show(
        'Could not download the rows to fix: $e',
        type: ToastType.error,
      );
    } finally {
      if (mounted) setState(() => _isDownloadingErrors = false);
    }
  }

  Future<void> _pickFile() async {
    if (_isBusy) return;
    setState(() => _isReading = true);

    String? fileName;
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
        allowMultiple: false,
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      fileName = file.name;
      if (!file.name.toLowerCase().endsWith('.xlsx')) {
        ToastService.show(
          'Only .xlsx Excel files are accepted',
          type: ToastType.error,
        );
        return;
      }
      final bytes =
          file.bytes ??
          (file.path != null ? await File(file.path!).readAsBytes() : null);
      if (bytes == null || bytes.isEmpty) {
        ToastService.show('The selected file is empty', type: ToastType.error);
        return;
      }

      final parsed = parseCaseImportFile(bytes);
      final plan = await planCaseImport(parsed);
      await _loadDesignationsFor(plan);
      if (!mounted) return;
      setState(() {
        _fileName = file.name;
        _fileBytes = bytes;
        _parsed = parsed;
        _plan = plan;
        _fileError = null;
        _importError = null;
        _importSummary = null;
        _leftoverErrors = const [];
        _leftoverSkipped = const [];
      });
    } on CaseImportException catch (e) {
      if (!mounted) return;
      setState(() {
        _fileName = fileName;
        _fileBytes = null;
        _parsed = null;
        _plan = null;
        _fileError = e.message;
        _importError = null;
        _importSummary = null;
        _leftoverErrors = const [];
        _leftoverSkipped = const [];
      });
    } catch (e) {
      debugPrint('Case import file read error: $e');
      ToastService.show('Could not read the file: $e', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _isReading = false);
    }
  }

  /// New advocates are added as employees, which need a designation: offer
  /// every one except Admin, and preselect it when there's only one.
  Future<void> _loadDesignationsFor(CaseImportPlan plan) async {
    if (plan.newAdvocates.isEmpty || _designations.isNotEmpty) return;
    _designations = (await DesignationService.getDesignations())
        .where((d) => d.designationName?.trim().toLowerCase() != 'admin')
        .toList();
    if (_designations.length == 1) _designationId = _designations.first.id;
  }

  Future<void> _import() async {
    final parsed = _parsed;
    final plan = _plan;
    if (parsed == null || plan == null || !plan.canImport || _isBusy) return;
    if (plan.newAdvocates.isNotEmpty && _designationId == null) {
      ToastService.show(
        'Choose a designation for the new advocates',
        type: ToastType.error,
      );
      return;
    }
    if (!Globals.checkInternetWithToast()) return;

    setState(() {
      _isImporting = true;
      _importError = null;
    });
    widget.onImportingChanged?.call(true);
    try {
      await LocalToCloud.insertAll(
        buildCaseImportOps(plan, advocateDesignationId: _designationId),
      );
      final summary = plan.summary;
      ToastService.show(summary, type: ToastType.success);
      if (!mounted) return;
      setState(() {
        _parsed = null;
        _plan = null;
        _importSummary = summary;
        _leftoverErrors = plan.errors;
        _leftoverSkipped = plan.skipped;
      });
    } catch (e) {
      debugPrint('Case import error: $e');
      ToastService.show(
        'Import failed, nothing was saved',
        type: ToastType.error,
      );
      // Plan again, so a retry gets fresh IDs for any new clients/advocates.
      CaseImportPlan? fresh;
      try {
        fresh = await planCaseImport(parsed);
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _plan = fresh;
        _importError =
            'Import failed and nothing was saved. Check your internet '
            'connection and try again.\n$e';
      });
    } finally {
      widget.onImportingChanged?.call(false);
      if (mounted) setState(() => _isImporting = false);
    }
  }

  /// "8 last hearings and 5 next hearings will be added".
  String _hearingDetail(CaseImportPlan plan) {
    final parts = [
      if (plan.pastHearingCount > 0)
        importCount(plan.pastHearingCount, 'last hearing'),
      if (plan.upcomingHearingCount > 0)
        importCount(plan.upcomingHearingCount, 'next hearing'),
    ];
    return parts.isEmpty
        ? 'None in this file'
        : '${parts.join(' and ')} will be added';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final plan = _plan;

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight - 40),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildIntroCard(theme, colorScheme),
                const SizedBox(height: 16),
                // Onboarding steps — hidden once a file has been uploaded.
                if (_fileName == null) ...[
                  _buildStepsCard(theme, colorScheme),
                  const SizedBox(height: 16),
                ],
                if (_fileName != null) _buildActionButtons(),
                if (_importSummary != null) ...[
                  const SizedBox(height: 20),
                  _buildDoneCard(theme, colorScheme),
                  ..._buildIssueLists(
                    _leftoverErrors,
                    _leftoverSkipped,
                    colorScheme,
                  ),
                ],
                if (_fileError != null) ...[
                  const SizedBox(height: 20),
                  ImportNotice(
                    icon: Icons.error_outline_rounded,
                    color: colorScheme.error,
                    title: _fileName,
                    message: _fileError!,
                  ),
                ],
                if (plan != null) ...[
                  const SizedBox(height: 24),
                  ..._buildReview(plan, theme, colorScheme),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildIntroCard(ThemeData theme, ColorScheme colorScheme) {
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
            Icons.grid_on_outlined,
            size: 40,
            color: colorScheme.onSurface.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 12),
          Text(
            'Import via Excel',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Import cases in bulk using a ready-made Excel format. Download '
            'the blank format, fill it in and upload it back here.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStepsCard(ThemeData theme, ColorScheme colorScheme) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'How it works',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 16),
          ImportStep(
            index: 1,
            title: 'Download the Excel format',
            subtitle:
                'A blank sheet with a column for every case detail, '
                'dropdowns for fixed values and an Instructions sheet.',
            action: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _isBusy ? null : _downloadFormat,
                style:
                    OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 16,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ).copyWith(
                      mouseCursor: WidgetStateProperty.all<MouseCursor>(
                        SystemMouseCursors.click,
                      ),
                    ),
                icon: _isDownloading
                    ? const ImportButtonSpinner()
                    : const Icon(Icons.download_rounded),
                label: const Text(
                  'Download Excel Format',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
          const ImportStep(
            index: 2,
            title: 'Fill in your cases',
            subtitle:
                'One case per row. Court Proceeding is the side your firm '
                'represents; name its client and advocate.',
          ),
          ImportStep(
            index: 3,
            title: 'Upload it back',
            subtitle:
                'Clients and advocates are matched with yours by name, and '
                'missing ones are added. You review it all before importing.',
            action: _buildActionButtons(),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons() {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(30),
    );
    const padding = EdgeInsets.symmetric(vertical: 16);
    const labelStyle = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);
    final cursor = WidgetStateProperty.all<MouseCursor>(
      SystemMouseCursors.click,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          onPressed: _isBusy ? null : _pickFile,
          style: FilledButton.styleFrom(
            padding: padding,
            shape: shape,
          ).copyWith(mouseCursor: cursor),
          icon: _isReading
              ? const ImportButtonSpinner()
              : const Icon(Icons.upload_file_rounded),
          label: const Text('Upload Excel File', style: labelStyle),
        ),
      ],
    );
  }

  Widget _buildDoneCard(ThemeData theme, ColorScheme colorScheme) {
    return ImportNotice(
      icon: Icons.check_circle_outline_rounded,
      color: Colors.green.shade700,
      title: _importSummary,
      message:
          'They are in your cases list now. Upload another file to import '
          'more.',
    );
  }

  List<Widget> _buildReview(
    CaseImportPlan plan,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final needsDesignation =
        plan.newAdvocates.isNotEmpty && _designationId == null;

    return [
      Row(
        children: [
          Icon(
            Icons.description_outlined,
            size: 18,
            color: colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _fileName ?? '',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          ImportCountChip(
            label: '${plan.caseCount} ready to import',
            color: Colors.green.shade700,
          ),
          if (plan.skipped.isNotEmpty)
            ImportCountChip(
              label: '${plan.skipped.length} already in Avdok',
              color: colorScheme.onSurfaceVariant,
            ),
          if (plan.errors.isNotEmpty)
            ImportCountChip(
              label: '${plan.errors.length} with errors',
              color: colorScheme.error,
            ),
        ],
      ),
      if (plan.caseCount == 0) ...[
        const SizedBox(height: 16),
        ImportNotice(
          icon: Icons.info_outline_rounded,
          color: colorScheme.onSurfaceVariant,
          message:
              'Nothing to import. Fix the rows listed below and upload the '
              'file again.',
        ),
      ],
      for (final blocker in plan.blockers) ...[
        const SizedBox(height: 12),
        ImportNotice(
          icon: Icons.block_rounded,
          color: colorScheme.error,
          message: blocker,
        ),
      ],
      if (plan.caseCount > 0) ...[
        const SizedBox(height: 16),
        _buildLinksCard(plan, theme, colorScheme),
        if (_importError != null) ...[
          const SizedBox(height: 12),
          ImportNotice(
            icon: Icons.error_outline_rounded,
            color: colorScheme.error,
            message: _importError!,
          ),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: plan.canImport && !_isBusy && !needsDesignation
              ? _import
              : null,
          style:
              FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30),
                ),
              ).copyWith(
                mouseCursor: WidgetStateProperty.all(SystemMouseCursors.click),
              ),
          icon: _isImporting
              ? const ImportButtonSpinner()
              : const Icon(Icons.playlist_add_check_rounded),
          label: Text(
            _isImporting
                ? 'Importing…'
                : 'Import ${importCount(plan.caseCount, 'case')}',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
        if (_isImporting) ...[
          const SizedBox(height: 8),
          Text(
            'You can close this panel; the import carries on and you will '
            'be notified when it finishes.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
      ..._buildIssueLists(plan.errors, plan.skipped, colorScheme),
    ];
  }

  /// The rows that weren't imported (with the download button on top) and the
  /// ones skipped as already in Avdok.
  List<Widget> _buildIssueLists(
    List<CaseImportIssue> errors,
    List<CaseImportIssue> skipped,
    ColorScheme colorScheme,
  ) {
    return [
      if (errors.isNotEmpty) ...[
        const SizedBox(height: 20),
        ImportIssueList(
          title: 'Not imported — fix these rows and upload again',
          issues: errors,
          color: colorScheme.error,
          action: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _isBusy ? null : _downloadErrorRows,
              icon: _isDownloadingErrors
                  ? const ImportButtonSpinner()
                  : const Icon(Icons.download_rounded, size: 18),
              label: Text(
                'Download ${importCount(errors.length, 'row')} to fix',
              ),
            ),
          ),
        ),
      ],
      if (skipped.isNotEmpty) ...[
        const SizedBox(height: 20),
        ImportIssueList(
          title: 'Skipped — already in Avdok',
          issues: skipped,
          color: colorScheme.onSurfaceVariant,
        ),
      ],
    ];
  }

  Widget _buildLinksCard(
    CaseImportPlan plan,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Clients, advocates and hearings',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          _SummaryRow(
            icon: Icons.people_outline_rounded,
            title: 'Clients',
            detail: _SummaryRow.linkDetail(
              plan.matchedClients,
              plan.newClients.length,
              'will be added as new clients',
            ),
            newNames: [for (final client in plan.newClients) client.name],
          ),
          const SizedBox(height: 12),
          _SummaryRow(
            icon: Icons.gavel_rounded,
            title: 'Advocates',
            detail: _SummaryRow.linkDetail(
              plan.matchedAdvocates,
              plan.newAdvocates.length,
              'will be added as new employees',
            ),
            newNames: [for (final advocate in plan.newAdvocates) advocate.name],
          ),
          const SizedBox(height: 12),
          _SummaryRow(
            icon: Icons.event_note_outlined,
            title: 'Hearings',
            detail: _hearingDetail(plan),
          ),
          if (plan.newAdvocates.isNotEmpty) ...[
            const SizedBox(height: 16),
            CustomDropdown<String>(
              value: _designationId,
              title: 'Designation for new advocates',
              hintText: _designations.isEmpty
                  ? 'No designations yet — add one under People'
                  : 'Select designation',
              isRequired: true,
              validate: false,
              readOnly: _isImporting,
              items: [
                for (final designation in _designations)
                  DropdownMenuItem(
                    value: designation.id,
                    child: Text(designation.designationName ?? ''),
                  ),
              ],
              onChanged: (value) => setState(() => _designationId = value),
            ),
          ],
        ],
      ),
    );
  }
}

/// One line of the review card: what happens to the file's clients,
/// advocates or hearings, plus the names of any new records.
class _SummaryRow extends StatelessWidget {
  static const _maxNames = 12;

  final IconData icon;
  final String title;
  final String detail;
  final List<String> newNames;

  const _SummaryRow({
    required this.icon,
    required this.title,
    required this.detail,
    this.newNames = const [],
  });

  /// "3 matched with existing · 2 will be added as new clients".
  static String linkDetail(int matched, int added, String addedLabel) {
    final counts = [
      if (matched > 0) '$matched matched with existing',
      if (added > 0) '$added $addedLabel',
    ];
    return counts.isEmpty ? 'None in this file' : counts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final shown = newNames.take(_maxNames).join(', ');
    final more = newNames.length - _maxNames;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                detail,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              if (newNames.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'New: $shown${more > 0 ? ' and $more more' : ''}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
