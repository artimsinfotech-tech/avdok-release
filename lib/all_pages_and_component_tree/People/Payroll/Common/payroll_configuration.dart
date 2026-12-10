import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../../../Global/Components/section_card.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../database/database.dart'
    as db
    show AppDatabase, PayrollConfiguration;
import '../../../../database/local_to_cloud.dart';
import '../../../../services/globals.dart';

/// Panel for configuring the firm's Provident Fund (PF) setup with the
/// EPFO Establishment ID.
///
/// Mirrors the Attendance/Loan Configuration panels' layout: a 480-wide
/// end-drawer with a header and a scrollable stack of `_ExpandableSection`s,
/// each wrapping a [SectionCard]. Every change is saved to Supabase
/// (`payroll_configuration`) via `LocalToCloud.savePayrollConfig` — the PF
/// toggle immediately, the EPFO ID on focus loss — and the live value is
/// mirrored into `DashboardCache.payrollConfig` (also restored from
/// SharedPreferences on app start).
///
/// The Payroll Generation & Salary Payment expandable was removed from this
/// panel and its `generation_mode` / `generation_day` / `payment_mode` /
/// `payment_day` columns were dropped from `payroll_configuration` in both
/// Supabase and Drift: payslips are generated on demand from the employee's
/// Payslips tab, with the salary payment date picked in the generation
/// dialog.
///
/// PF rule: the toggle can only stay on when the EPFO Establishment ID is
/// set. Turning it on reveals the text field; closing the section while the
/// ID is missing switches the toggle back off, and the persisted value is
/// only `pf_enabled: true` once an ID exists.
class PayrollConfiguration extends StatefulWidget {
  const PayrollConfiguration({super.key, this.asBottomSheet = false});

  final bool asBottomSheet;

  @override
  State<PayrollConfiguration> createState() => _PayrollConfigurationState();
}

class _PayrollConfigurationState extends State<PayrollConfiguration> {
  // ── Provident Fund (PF) ───────────────────────────────────────────────────
  final _epfoIdController = TextEditingController();
  final _epfoIdFocusNode = FocusNode();

  /// Visual intent of the PF toggle. The *persisted* value is
  /// [_pfEffectiveEnabled] — PF can only stay on when the EPFO
  /// Establishment ID is set.
  bool _pfEnabled = false;

  // ── Expandable section open state ─────────────────────────────────────────
  bool _isPfExpanded = true;

  bool _isSaving = false;

  /// Set when [_saveConfig] is called while another save is in flight.
  /// The latest state is re-saved once the current write finishes, so
  /// rapid changes are never dropped — every change ends with one final
  /// write of the newest state.
  bool _saveQueued = false;

  String _id() => DashboardCache.payrollConfig?.id ?? const Uuid().v4();

  String get _epfoIdText => _epfoIdController.text.trim().toUpperCase();

  /// PF is only really enabled when the EPFO Establishment ID is set.
  bool get _pfEffectiveEnabled => _pfEnabled && _epfoIdText.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _applyConfig(DashboardCache.payrollConfig);
    DashboardCache.payrollConfigNotifier.addListener(_onConfigChanged);
    _epfoIdFocusNode.addListener(_onEpfoIdFocusChanged);
    if (DashboardCache.payrollConfig == null) {
      _loadInitialConfig();
    }
  }

  @override
  void dispose() {
    DashboardCache.payrollConfigNotifier.removeListener(_onConfigChanged);
    _epfoIdFocusNode.removeListener(_onEpfoIdFocusChanged);
    _epfoIdController.dispose();
    _epfoIdFocusNode.dispose();
    super.dispose();
  }

  /// Loads configuration from the local Drift database or Supabase if not
  /// already cached in [DashboardCache.payrollConfig]. If no configuration
  /// exists in either place, initializes and saves the default configuration.
  Future<void> _loadInitialConfig() async {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    try {
      final dbInst = db.AppDatabase.instance;
      final local =
          await (dbInst.select(dbInst.payrollConfigurations)..where(
                (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
              ))
              .getSingleOrNull();
      if (local != null) {
        DashboardCache.payrollConfig = local;
        if (mounted) _applyConfig(local);
        return;
      }
      if (Globals.internet.value) {
        final row = await Supabase.instance.client
            .from('payroll_configuration')
            .select()
            .eq('firm_id', firmId)
            .maybeSingle();
        if (row != null) {
          final cfg = db.PayrollConfiguration(
            id: row['id'] as String,
            createdAt:
                DateTime.tryParse(row['created_at']?.toString() ?? '') ??
                DateTime.now(),
            updatedAt: DateTime.tryParse(row['updated_at']?.toString() ?? ''),
            rowDeleted: row['row_deleted'] as bool? ?? false,
            firmId: row['firm_id'] as String?,
            pfEnabled: row['pf_enabled'] as bool? ?? false,
            epfoEstablishmentId: row['epfo_establishment_id'] as String?,
          );
          DashboardCache.payrollConfig = cfg;
          if (mounted) _applyConfig(cfg);
          return;
        } else {
          // No configuration row in cloud or local — auto-save defaults.
          await _saveConfig();
        }
      }
    } catch (e) {
      debugPrint('Error loading payroll configuration: $e');
    }
  }

  /// Populates the form from the last-known configuration
  /// (cache/prefs/sync); keeps the current defaults when null.
  void _applyConfig(db.PayrollConfiguration? cfg) {
    if (cfg == null) return;
    void apply() {
      _pfEnabled = cfg.pfEnabled;
      _epfoIdController.text = cfg.epfoEstablishmentId ?? '';
    }

    // From initState: set fields directly (build() reads them right after).
    // From the notifier listener: rebuild.
    if (mounted) {
      setState(apply);
    } else {
      apply();
    }
  }

  void _onConfigChanged() {
    if (_isSaving) return;
    _applyConfig(DashboardCache.payrollConfig);
  }

  /// Persists the whole configuration via [LocalToCloud.savePayrollConfig].
  /// PF is only saved as enabled when the EPFO Establishment ID is set.
  ///
  /// Concurrent calls are coalesced: instead of dropping a change made
  /// while a save is running, the newest form state is written again
  /// right after, so the config (and every realtime consumer of it —
  /// the payslip tab's PF tab visibility included) always ends up
  /// matching what the user last selected.
  Future<void> _saveConfig() async {
    if (_isSaving) {
      _saveQueued = true;
      return;
    }
    _isSaving = true;
    try {
      await LocalToCloud.savePayrollConfig({
        'id': _id(),
        'firm_id': Globals.firmDetails?.id,
        'pf_enabled': _pfEffectiveEnabled,
        'epfo_establishment_id': _epfoIdText.isEmpty ? null : _epfoIdText,
      });
    } finally {
      _isSaving = false;
    }
    if (_saveQueued && mounted) {
      _saveQueued = false;
      await _saveConfig();
    }
  }

  // ── Expandable section toggles ────────────────────────────────────────────

  void _togglePfSection() {
    setState(() {
      _isPfExpanded = !_isPfExpanded;
      // PF can only stay enabled while the EPFO Establishment ID is set.
      // Closing the section with the toggle on but the ID missing switches
      // the toggle back off.
      if (!_isPfExpanded && _pfEnabled && _epfoIdText.isEmpty) {
        _pfEnabled = false;
      }
    });
  }

  // ── PF toggle & EPFO ID handlers ──────────────────────────────────────────

  void _onPfToggled(bool value) {
    setState(() => _pfEnabled = value);
    // Persist immediately when the ID already exists (or when switching
    // off). With an empty ID the effective value stays false; it is
    // enforced when the section is collapsed.
    if (_epfoIdText.isNotEmpty) _saveConfig();
  }

  void _onEpfoIdChanged(String value) {
    // Force uppercase — TextCapitalization only shapes the soft keyboard, so
    // hardware keyboards and pasted text are normalised here instead. The
    // cursor is pinned to the end, which is fine for an ID-style field.
    final upper = value.toUpperCase();
    if (upper != value) {
      _epfoIdController.value = _epfoIdController.value.copyWith(
        text: upper,
        selection: TextSelection.collapsed(offset: upper.length),
        composing: TextRange.empty,
      );
    }
    final wasEmpty = _epfoIdText.isEmpty;
    setState(() {});
    final isEmptyNow = _epfoIdText.isEmpty;
    // The effective PF state flips the moment the ID becomes set/unset —
    // persist that transition immediately (no save per keystroke).
    if (_pfEnabled && wasEmpty != isEmptyNow) {
      _saveConfig();
    }
  }

  void _onEpfoIdFocusChanged() {
    if (_epfoIdFocusNode.hasFocus) return;
    if (!Globals.internet.value) return;
    if (_pfEnabled) _saveConfig();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final asSheet = widget.asBottomSheet;

    return SafeArea(
      child: Container(
        width: asSheet ? double.infinity : 480,
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: asSheet
              ? const BorderRadius.only(
                  topLeft: Radius.circular(20),
                  topRight: Radius.circular(20),
                )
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
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(top: 10, bottom: 4),
                  decoration: BoxDecoration(
                    color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            // ── Header ────────────────────────────────────────────────────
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
                            'Payroll Configurations',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'Manage payroll settings',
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

            // ── Body ──────────────────────────────────────────────────────
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _ExpandableSection(
                      title: 'Provident Fund (PF)',
                      icon: Icons.shield_rounded,
                      subtitle: 'PF status & EPFO registration',
                      isExpanded: _isPfExpanded,
                      onToggle: _togglePfSection,
                      child: _buildPfCard(context, theme, colorScheme),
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

  Widget _buildPfCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final isOn = _pfEnabled;
    final idText = _epfoIdText;

    final String statusText;
    final Color statusColor;
    if (isOn && idText.isNotEmpty) {
      statusText = 'PF is enabled — EPFO Establishment ID: $idText';
      statusColor = colorScheme.tertiary;
    } else if (isOn) {
      statusText = 'Enter the EPFO Establishment ID to keep PF enabled';
      statusColor = colorScheme.error;
    } else {
      statusText = 'PF is currently disabled';
      statusColor = colorScheme.onSurfaceVariant;
    }

    return SectionCard(
      title: 'Provident Fund (PF)',
      icon: Icons.shield_rounded,
      children: [
        Text(
          'Choose whether Provident Fund applies to your firm and register '
          'the EPFO Establishment ID used for PF filings and payslips.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          statusText,
          style: theme.textTheme.bodySmall?.copyWith(
            color: statusColor,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),

        // ── PF toggle row ───────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(
                Icons.verified_user_rounded,
                size: 18,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Enable PF',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Switch.adaptive(
                value: _pfEnabled,
                // Same toggle color as the app's other switches
                // (permissions, settings, loan configuration).
                activeTrackColor: colorScheme.tertiary,
                onChanged: _onPfToggled,
              ),
            ],
          ),
        ),

        // The EPFO Establishment ID field is only shown while PF is on.
        if (isOn) ...[
          const SizedBox(height: 12),
          CustomTextField(
            controller: _epfoIdController,
            focusNode: _epfoIdFocusNode,
            title: 'EPFO Establishment ID',
            hintText: 'e.g. MHBAN/1234567/000',
            capitalization: TextCapitalization.characters,
            showLeadingIcon: true,
            leadingIcon: Icons.badge_rounded,
            maxLength: 30,
            validate: false,
            fillColor: colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.3,
            ),
            borderColor: colorScheme.outline.withValues(alpha: 0.5),
            onChanged: _onEpfoIdChanged,
          ),
          if (idText.isEmpty) ...[
            const SizedBox(height: 12),
            const _PfRequiredNotice(),
          ] else ...[
            const SizedBox(height: 12),
            const _ModeTip(
              message:
                  'PF is active for this firm. The EPFO Establishment ID '
                  'will be used on payslips and PF-related filings.',
            ),
          ],
        ],
      ],
    );
  }
}

// ── Notices (attendance-style containers) ──────────────────────────

/// Error notice shown under the EPFO Establishment ID field while the PF
/// toggle is on but the ID is still missing.
class _PfRequiredNotice extends StatelessWidget {
  const _PfRequiredNotice();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.error.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.error.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 16, color: colorScheme.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'PF cannot stay enabled without an EPFO Establishment ID. If '
              'you close this section without entering one, the toggle will '
              'switch back off.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.error,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tertiary tip box shown under the PF section when the ID is set.
class _ModeTip extends StatelessWidget {
  const _ModeTip({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.tertiaryContainer.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.tertiary.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.lightbulb_outline_rounded,
            size: 18,
            color: colorScheme.tertiary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Expandable section (mirrors Attendance Configuration) ─────────────────────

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
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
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
                Padding(padding: const EdgeInsets.all(16), child: child),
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

/// Opens the Payroll Configuration panel as a right-side drawer (web/desktop).
void showPayrollConfiguration(BuildContext context) {
  // Check internet connection first
  if (!Globals.checkInternetWithToast()) return;

  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Payroll Configuration',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, anim1, anim2) => const Align(
      alignment: Alignment.centerRight,
      child: PayrollConfiguration(),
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

/// Opens the Payroll Configuration panel as a full-height modal bottom sheet (phone).
void showPayrollConfigurationSheet(BuildContext context) {
  if (!Globals.checkInternetWithToast()) return;

  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      final cs = Theme.of(sheetContext).colorScheme;
      return FractionallySizedBox(
        heightFactor: 0.9,
        child: Container(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(20),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: const SafeArea(
            child: PayrollConfiguration(asBottomSheet: true),
          ),
        ),
      );
    },
  );
}
