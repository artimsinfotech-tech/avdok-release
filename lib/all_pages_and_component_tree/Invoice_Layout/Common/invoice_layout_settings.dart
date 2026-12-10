import 'bank_account_draft.dart';
import 'image_size.dart';
import '../../Accounts/Invoice/Common/invoice_reference_details.dart';
import 'invoice_number_format.dart';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';

import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/file_viewer.dart' show storageImageProvider;
import '../../../../services/globals.dart';

/// A stateless settings panel for the Invoice Layout page.
/// All state is owned by the parent and passed in via parameters.
class InvoiceLayoutSettings extends StatelessWidget {
  // ── Template & Style ──────────────────────────────────────────────
  final String selectedTemplate;
  final ValueChanged<String> onTemplateChanged;

  final Color selectedAccentColor;
  final List<Map<String, dynamic>> accentColors;
  final TextEditingController customColorCtrl;
  final VoidCallback onShowColorPicker;
  final ValueChanged<Color> onAccentColorSelected;

  final String selectedFontFamily;
  final List<String> fontFamilies;
  final ValueChanged<String> onFontFamilyChanged;

  // ── Invoice Number ────────────────────────────────────────────────
  /// Prefix typed by the user (max [InvoiceNumberFormat.maxPrefixLength]).
  final TextEditingController invoicePrefixCtrl;

  /// Separator / financial-year parts (its prefix is ignored here; the
  /// prefix comes from [invoicePrefixCtrl]).
  final InvoiceNumberFormat invoiceNumberFormat;
  final ValueChanged<InvoiceNumberFormat> onInvoiceNumberFormatChanged;

  // ── Firm Information ──────────────────────────────────────────────
  final bool showLogo;
  final ValueChanged<bool> onShowLogoChanged;

  final bool useCustomLogo;
  final ValueChanged<bool> onUseCustomLogoChanged;
  final Uint8List? customLogoBytes;
  final String? loadedLogoUrl;
  final VoidCallback onPickCustomLogo;
  final VoidCallback onRemoveCustomLogo;
  final int logoSizePercent;
  final ValueChanged<int> onLogoSizeChanged;

  final bool useCustomFirmName;
  final ValueChanged<bool> onUseCustomFirmNameChanged;
  final TextEditingController customFirmNameCtrl;

  final bool useCustomAddress;
  final ValueChanged<bool> onUseCustomAddressChanged;
  final TextEditingController customAddressCtrl;

  final bool useCustomEmail;
  final ValueChanged<bool> onUseCustomEmailChanged;
  final TextEditingController customEmailCtrl;

  final bool useCustomPhone;
  final ValueChanged<bool> onUseCustomPhoneChanged;
  final TextEditingController customPhoneCtrl;

  // ── Terms ─────────────────────────────────────────────────────────
  final bool showTerms;
  final ValueChanged<bool> onShowTermsChanged;
  final TextEditingController termsCtrl;

  // ── Bank Details ──────────────────────────────────────────────────
  final bool showBankDetails;
  final ValueChanged<bool> onShowBankDetailsChanged;
  // One editable card per bank account (the one flagged isDefault is the
  // default). When selectBankOnInvoice is on, the user picks one each time an
  // invoice is saved.
  final List<BankAccountDraft> bankAccounts;
  final VoidCallback onAddBankAccount;
  final ValueChanged<BankAccountDraft> onRemoveBankAccount;
  final ValueChanged<BankAccountDraft> onSetDefaultBankAccount;
  final bool selectBankOnInvoice;
  final ValueChanged<bool> onSelectBankOnInvoiceChanged;

  // ── Payment QR / UPI (per bank account) ───────────────────────────
  /// Pick a QR image for one account.
  final ValueChanged<BankAccountDraft> onPickAccountQr;

  /// Runs [change] (which edits a BankAccountDraft) inside the parent's
  /// setState so the preview and the unsaved-changes check update.
  final void Function(VoidCallback change) onBankAccountsChanged;

  // ── Signature ─────────────────────────────────────────────────────
  final bool enableSignature;
  final ValueChanged<bool> onEnableSignatureChanged;
  final bool showImageSignature;
  final ValueChanged<bool> onShowImageSignatureChanged;
  final Uint8List? signatureBytes;
  final String? loadedSignatureUrl;
  final VoidCallback onPickSignature;
  final VoidCallback onRemoveSignature;
  final int signatureSizePercent;
  final ValueChanged<int> onSignatureSizeChanged;
  final TextEditingController signatoryTitleCtrl;
  final bool showAdvokAdd;
  final ValueChanged<bool> onShowAdvokAddChanged;
  // ── Reference details card ────────────────────────────────────────
  final bool showReferenceDetails;
  final ValueChanged<bool> onShowReferenceDetailsChanged;
  final Set<InvoiceReferenceField> referenceFields;
  final ValueChanged<Set<InvoiceReferenceField>> onReferenceFieldsChanged;
  // ── Table columns ─────────────────────────────────────────────────
  final bool showQtyColumn;
  final ValueChanged<bool> onShowQtyColumnChanged;
  final bool showDiscountColumn;
  final ValueChanged<bool> onShowDiscountColumnChanged;
  // ── GST / PAN ─────────────────────────────────────────────────────
  final bool useCustomGst;
  final ValueChanged<bool> onUseCustomGstChanged;
  final TextEditingController customGstCtrl;
  final bool showPanNumber;
  final ValueChanged<bool> onShowPanNumberChanged;
  // On: saving an invoice asks whether to print the PAN on that bill.
  // Off: the PAN is printed on every bill.
  final bool askPanOnInvoice;
  final ValueChanged<bool> onAskPanOnInvoiceChanged;
  final bool useCustomPan;
  final ValueChanged<bool> onUseCustomPanChanged;
  final TextEditingController customPanCtrl;
  final bool readOnly;

  const InvoiceLayoutSettings({
    super.key,
    required this.selectedTemplate,
    required this.onTemplateChanged,
    required this.selectedAccentColor,
    required this.accentColors,
    required this.customColorCtrl,
    required this.onShowColorPicker,
    required this.onAccentColorSelected,
    required this.selectedFontFamily,
    required this.fontFamilies,
    required this.onFontFamilyChanged,
    required this.invoicePrefixCtrl,
    required this.invoiceNumberFormat,
    required this.onInvoiceNumberFormatChanged,
    required this.showLogo,
    required this.onShowLogoChanged,
    required this.useCustomLogo,
    required this.onUseCustomLogoChanged,
    required this.customLogoBytes,
    this.loadedLogoUrl,
    required this.onPickCustomLogo,
    required this.onRemoveCustomLogo,
    this.logoSizePercent = kImageSizeDefault,
    required this.onLogoSizeChanged,
    required this.useCustomFirmName,
    required this.onUseCustomFirmNameChanged,
    required this.customFirmNameCtrl,
    required this.useCustomAddress,
    required this.onUseCustomAddressChanged,
    required this.customAddressCtrl,
    required this.useCustomEmail,
    required this.onUseCustomEmailChanged,
    required this.customEmailCtrl,
    required this.useCustomPhone,
    required this.onUseCustomPhoneChanged,
    required this.customPhoneCtrl,
    required this.showTerms,
    required this.onShowTermsChanged,
    required this.termsCtrl,
    required this.showBankDetails,
    required this.onShowBankDetailsChanged,
    required this.bankAccounts,
    required this.onAddBankAccount,
    required this.onRemoveBankAccount,
    required this.onSetDefaultBankAccount,
    required this.selectBankOnInvoice,
    required this.onSelectBankOnInvoiceChanged,
    required this.onPickAccountQr,
    required this.onBankAccountsChanged,
    required this.enableSignature,
    required this.onEnableSignatureChanged,
    required this.showImageSignature,
    required this.onShowImageSignatureChanged,
    required this.signatureBytes,
    this.loadedSignatureUrl,
    required this.onPickSignature,
    required this.onRemoveSignature,
    this.signatureSizePercent = kImageSizeDefault,
    required this.onSignatureSizeChanged,
    required this.signatoryTitleCtrl,
    required this.showAdvokAdd,
    required this.onShowAdvokAddChanged,
    required this.showReferenceDetails,
    required this.onShowReferenceDetailsChanged,
    required this.referenceFields,
    required this.onReferenceFieldsChanged,
    required this.showQtyColumn,
    required this.onShowQtyColumnChanged,
    required this.showDiscountColumn,
    required this.onShowDiscountColumnChanged,
    required this.useCustomGst,
    required this.onUseCustomGstChanged,
    required this.customGstCtrl,
    required this.showPanNumber,
    required this.onShowPanNumberChanged,
    required this.askPanOnInvoice,
    required this.onAskPanOnInvoiceChanged,
    required this.useCustomPan,
    required this.onUseCustomPanChanged,
    required this.customPanCtrl,
    this.readOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final content = SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSettingsCard(
            theme,
            colorScheme,
            'Select Template',
            _buildTemplateSelector(colorScheme),
          ),
          const SizedBox(height: 16),
          _buildSettingsCard(
            theme,
            colorScheme,
            'Styling & Accent',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildColorSelector(context, colorScheme),
                const SizedBox(height: 20),
                _buildFontSelector(colorScheme),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _buildSettingsCard(
            theme,
            colorScheme,
            'Invoice Number',
            _buildInvoiceNumberSettings(theme, colorScheme),
          ),
          const SizedBox(height: 16),
          _buildSettingsCard(
            theme,
            colorScheme,
            'Firm Information',
            _buildFirmInformationSettings(context, theme, colorScheme),
          ),
          const SizedBox(height: 16),
          _buildSettingsCard(
            theme,
            colorScheme,
            'Reference Details',
            _buildReferenceDetailsSettings(theme, colorScheme),
          ),
          const SizedBox(height: 16),
          _buildSettingsCard(
            theme,
            colorScheme,
            'Table Columns',
            _buildTableColumnSettings(theme, colorScheme),
          ),
          const SizedBox(height: 16),
          _buildSettingsCard(
            theme,
            colorScheme,
            'Terms & Conditions',
            _buildTermsSettings(theme, colorScheme),
          ),
          const SizedBox(height: 16),
          _buildSettingsCard(
            theme,
            colorScheme,
            'Bank Details & Payment QR / UPI',
            _buildBankDetailsSettings(theme, colorScheme),
          ),
          const SizedBox(height: 16),
          _buildSettingsCard(
            theme,
            colorScheme,
            'Signature',
            _buildSignatureSettings(theme, colorScheme),
          ),
          const SizedBox(height: 16),
          _buildSettingsCard(
            theme,
            colorScheme,
            'Avdok Advertisement',
            _buildAdvertisementSettings(theme, colorScheme),
          ),
        ],
      ),
    );
    if (!readOnly) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => ToastService.show(
        'You do not have permission to edit invoice layout settings.',
        type: ToastType.error,
      ),
      child: AbsorbPointer(child: content),
    );
  }

  // ── Shared card wrapper ────────────────────────────────────────────

  Widget _buildSettingsCard(
    ThemeData theme,
    ColorScheme colorScheme,
    String title,
    Widget child,
  ) {
    return Card(
      color: colorScheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colorScheme.outline.withValues(alpha: 0.5)),
      ),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }

  // ── Toggle row ────────────────────────────────────────────────────

  Widget _buildToggleRow({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => onChanged(!value),
          behavior: HitTestBehavior.opaque,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: value,
                activeTrackColor: colorScheme.tertiary,
                mouseCursor: SystemMouseCursors.click,
                onChanged: onChanged,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Source selector (Default / Custom chips) ──────────────────────

  Widget _buildSourceSelector({
    required ColorScheme colorScheme,
    required String label,
    required bool useCustom,
    required ValueChanged<bool> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Colors.grey,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            ChoiceChip(
              label: const Text('Default'),
              selected: !useCustom,
              selectedColor: colorScheme.primary,
              checkmarkColor: colorScheme.onPrimary,
              mouseCursor: SystemMouseCursors.click,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(100),
              ),
              labelStyle: TextStyle(
                color: !useCustom
                    ? colorScheme.onPrimary
                    : colorScheme.onSurface,
              ),
              onSelected: (selected) {
                if (selected) onChanged(false);
              },
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              label: const Text('Custom'),
              selected: useCustom,
              selectedColor: colorScheme.primary,
              checkmarkColor: colorScheme.onPrimary,
              mouseCursor: SystemMouseCursors.click,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(100),
              ),
              labelStyle: TextStyle(
                color: useCustom
                    ? colorScheme.onPrimary
                    : colorScheme.onSurface,
              ),
              onSelected: (selected) {
                if (selected) onChanged(true);
              },
            ),
          ],
        ),
      ],
    );
  }

  // ── Template selector ─────────────────────────────────────────────

  Widget _buildTemplateSelector(ColorScheme colorScheme) {
    final templates = [
      'Classic',
      'Minimalist',
      'Professional',
      'Bold',
      'Elegant',
      'Corporate',
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final itemWidth = (constraints.maxWidth - 16) / 3;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: templates.map((t) {
            final isSelected = selectedTemplate == t;
            IconData icon;
            switch (t) {
              case 'Classic':
                icon = Icons.article_rounded;
                break;
              case 'Minimalist':
                icon = Icons.notes_rounded;
                break;
              case 'Professional':
                icon = Icons.dashboard_customize_rounded;
                break;
              case 'Bold':
                icon = Icons.layers_rounded;
                break;
              case 'Elegant':
                icon = Icons.auto_awesome_rounded;
                break;
              case 'Corporate':
                icon = Icons.business_center_rounded;
                break;
              default:
                icon = Icons.receipt_long_rounded;
            }
            return InkWell(
              onTap: () => onTemplateChanged(t),
              borderRadius: BorderRadius.circular(12),
              mouseCursor: SystemMouseCursors.click,
              child: SizedBox(
                width: itemWidth,
                height: 72,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? colorScheme.tertiary.withValues(alpha: 0.1)
                        : colorScheme.surface,
                    border: Border.all(
                      color: isSelected
                          ? colorScheme.tertiary
                          : colorScheme.outline,
                      width: isSelected ? 2 : 1,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        icon,
                        color: isSelected
                            ? colorScheme.tertiary
                            : colorScheme.onSurface.withValues(alpha: 0.6),
                        size: 22,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        t,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontWeight: isSelected
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: isSelected
                              ? colorScheme.tertiary
                              : colorScheme.onSurface,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }

  // ── Color selector ────────────────────────────────────────────────

  Widget _buildColorSelector(BuildContext context, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Accent Color',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Colors.grey,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: accentColors.map((colorMap) {
            final isSelected = selectedAccentColor == colorMap['color'];
            return Tooltip(
              message: colorMap['name'],
              child: InkWell(
                onTap: () => onAccentColorSelected(colorMap['color']),
                customBorder: const CircleBorder(),
                mouseCursor: SystemMouseCursors.click,
                child: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: colorMap['color'],
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSelected ? Colors.white : Colors.transparent,
                      width: 2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: colorMap['color'].withValues(alpha: 0.3),
                        blurRadius: 6,
                        spreadRadius: 1,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: isSelected
                      ? const Icon(Icons.check, color: Colors.white, size: 20)
                      : null,
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: CustomTextField(
                controller: customColorCtrl,
                hintText: 'e.g. #4F46E5',
                title: 'Or Enter Custom Hex Color',
                maxLength: 9,
              ),
            ),
            const SizedBox(width: 16),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Preview / Picker',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Colors.grey,
                  ),
                ),
                const SizedBox(height: 8),
                InkWell(
                  onTap: onShowColorPicker,
                  borderRadius: BorderRadius.circular(12),
                  mouseCursor: SystemMouseCursors.click,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: selectedAccentColor,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.grey.shade300),
                      boxShadow: [
                        BoxShadow(
                          color: selectedAccentColor.withValues(alpha: 0.2),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.colorize_rounded,
                      color: selectedAccentColor.computeLuminance() > 0.5
                          ? Colors.black87
                          : Colors.white,
                      size: 20,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  // ── Font selector ─────────────────────────────────────────────────

  Widget _buildFontSelector(ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Typography / Font Family',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Colors.grey,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: fontFamilies.map((font) {
            final isSelected = selectedFontFamily == font;
            return ChoiceChip(
              label: Text(
                font,
                style: TextStyle(
                  fontFamily: font == 'Playfair Display'
                      ? 'Playfair'
                      : (font == 'Roboto Mono' ? 'monospace' : 'sans-serif'),
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
              selected: isSelected,
              selectedColor: colorScheme.primary,
              checkmarkColor: colorScheme.onPrimary,
              mouseCursor: SystemMouseCursors.click,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(100),
              ),
              labelStyle: TextStyle(
                color: isSelected
                    ? colorScheme.onPrimary
                    : colorScheme.onSurface,
              ),
              onSelected: (bool selected) {
                if (selected) onFontFamilyChanged(font);
              },
            );
          }).toList(),
        ),
      ],
    );
  }

  // ── Invoice Number ────────────────────────────────────────────────

  /// The format with the prefix as currently typed.
  InvoiceNumberFormat get _currentNumberFormat => invoiceNumberFormat.copyWith(
    prefix: InvoiceNumberFormat.sanitizePrefix(invoicePrefixCtrl.text),
  );

  Widget _buildInvoiceNumberSettings(ThemeData theme, ColorScheme colorScheme) {
    final now = DateTime.now();
    final fmt = _currentNumberFormat;
    final prefixMissing = fmt.prefix.isEmpty;
    final example = prefixMissing
        ? fmt.copyWith(prefix: InvoiceNumberFormat.defaultPrefix)
        : fmt;
    final editable = example.seriesPrefix(now);
    final running = '${'0' * (InvoiceNumberFormat.minDigits - 1)}1';
    const labelStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: Colors.grey,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Example of the next number; the running number is shown apart
        // because it cannot be changed.
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: colorScheme.primary.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: colorScheme.primary.withValues(alpha: 0.25),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Invoice numbers will look like',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
              const SizedBox(height: 4),
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: editable),
                    TextSpan(
                      text: running,
                      style: TextStyle(color: colorScheme.tertiary),
                    ),
                  ],
                ),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurface,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'The number at the end ($running, 0002 … 0023 … 1234) '
                'increases automatically with every invoice and cannot be '
                'edited. It uses more digits once it passes 9999. It '
                'restarts at $running every financial year.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        CustomTextField(
          controller: invoicePrefixCtrl,
          title: 'Prefix',
          hintText: 'e.g. INV, SBJ',
          isRequired: true,
          isUpperCaseAlphanumeric: true,
          maxLength: InvoiceNumberFormat.maxPrefixLength,
        ),
        const SizedBox(height: 4),
        Text(
          prefixMissing
              ? 'Enter a prefix (1-${InvoiceNumberFormat.maxPrefixLength} letters or digits).'
              : 'Up to ${InvoiceNumberFormat.maxPrefixLength} letters or digits.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: prefixMissing
                ? colorScheme.error
                : colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ),
        const SizedBox(height: 16),
        const Text('Quick Formats', style: labelStyle),
        const SizedBox(height: 8),
        _buildChipGroup<InvoiceNumberFormat>(
          colorScheme: colorScheme,
          options: InvoiceNumberFormat.presets,
          isSelected: (p) => p.sameShapeAs(fmt),
          label: (p) => p.copyWith(prefix: example.prefix).format(now, 1),
          onSelected: (p) => onInvoiceNumberFormatChanged(
            invoiceNumberFormat.copyWith(
              separator: p.separator,
              showFy: p.showFy,
              fySeparator: p.fySeparator,
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text('Separator', style: labelStyle),
        const SizedBox(height: 8),
        _buildChipGroup<String>(
          colorScheme: colorScheme,
          options: InvoiceNumberFormat.separators,
          isSelected: (s) => s == fmt.separator,
          label: (s) => s == '-' ? 'Hyphen  ( - )' : 'Slash  ( / )',
          onSelected: (s) => onInvoiceNumberFormatChanged(
            invoiceNumberFormat.copyWith(separator: s),
          ),
        ),
        const SizedBox(height: 8),
        _buildToggleRow(
          theme: theme,
          colorScheme: colorScheme,
          title: 'Show Financial Year',
          subtitle:
              'Include the current financial year (${fmt.fyLabel(now)}) in the invoice number',
          value: fmt.showFy,
          onChanged: (v) => onInvoiceNumberFormatChanged(
            invoiceNumberFormat.copyWith(showFy: v),
          ),
        ),
        if (fmt.showFy) ...[
          const SizedBox(height: 8),
          const Text('Financial Year Format', style: labelStyle),
          const SizedBox(height: 8),
          _buildChipGroup<String>(
            colorScheme: colorScheme,
            options: InvoiceNumberFormat.fySeparators,
            isSelected: (f) => f == fmt.fySeparator,
            label: (f) => fmt.copyWith(fySeparator: f).fyLabel(now),
            onSelected: (f) => onInvoiceNumberFormatChanged(
              invoiceNumberFormat.copyWith(fySeparator: f),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildChipGroup<T>({
    required ColorScheme colorScheme,
    required List<T> options,
    required bool Function(T) isSelected,
    required String Function(T) label,
    required ValueChanged<T> onSelected,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: options.map((o) {
        final selected = isSelected(o);
        return ChoiceChip(
          label: Text(label(o)),
          selected: selected,
          selectedColor: colorScheme.primary,
          checkmarkColor: colorScheme.onPrimary,
          mouseCursor: SystemMouseCursors.click,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(100),
          ),
          labelStyle: TextStyle(
            color: selected ? colorScheme.onPrimary : colorScheme.onSurface,
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
          ),
          onSelected: (v) {
            if (v) onSelected(o);
          },
        );
      }).toList(),
    );
  }

  // ── Firm Information ──────────────────────────────────────────────

  /// "Size  [–]  100%  [+]" control for an image. Each tap moves the size by
  /// [kImageSizeStep] percent within [kImageSizeMin]..[kImageSizeMax].
  Widget _buildSizeControl({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required String label,
    required int percent,
    required ValueChanged<int> onChanged,
  }) {
    final value = normalizeImageSize(percent);
    final canShrink = value > kImageSizeMin;
    final canGrow = value < kImageSizeMax;

    Widget stepButton(IconData icon, String tooltip, VoidCallback? onTap) {
      return Tooltip(
        message: tooltip,
        child: SizedBox(
          width: 32,
          height: 32,
          // The theme's orange accent (AppColors.*Accent = colorScheme.tertiary);
          // `primary` in this theme is near-black / near-white.
          child: IconButton.filled(
            padding: EdgeInsets.zero,
            iconSize: 18,
            onPressed: onTap,
            style: IconButton.styleFrom(
              backgroundColor: colorScheme.tertiary,
              foregroundColor: colorScheme.onTertiary,
              disabledBackgroundColor: colorScheme.tertiary.withValues(
                alpha: 0.3,
              ),
              disabledForegroundColor: colorScheme.onTertiary.withValues(
                alpha: 0.6,
              ),
            ),
            icon: Icon(icon),
          ),
        ),
      );
    }

    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface,
            ),
          ),
        ),
        stepButton(
          Icons.remove_rounded,
          'Smaller',
          canShrink ? () => onChanged(value - kImageSizeStep) : null,
        ),
        SizedBox(
          width: 56,
          child: Text(
            '$value%',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
        stepButton(
          Icons.add_rounded,
          'Larger',
          canGrow ? () => onChanged(value + kImageSizeStep) : null,
        ),
      ],
    );
  }

  Widget _buildFirmInformationSettings(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildToggleRow(
          theme: theme,
          colorScheme: colorScheme,
          title: 'Show Firm Logo',
          subtitle: 'Render monogram/logo in invoice header',
          value: showLogo,
          onChanged: onShowLogoChanged,
        ),
        if (showLogo) ...[
          const SizedBox(height: 8),
          _buildSourceSelector(
            colorScheme: colorScheme,
            label: 'Logo Source',
            useCustom: useCustomLogo,
            onChanged: onUseCustomLogoChanged,
          ),
          const SizedBox(height: 12),
          _buildSizeControl(
            theme: theme,
            colorScheme: colorScheme,
            label: 'Logo Size',
            percent: logoSizePercent,
            onChanged: onLogoSizeChanged,
          ),
          const SizedBox(height: 12),
          if (useCustomLogo) ...[
            if (customLogoBytes != null ||
                (loadedLogoUrl != null && loadedLogoUrl!.isNotEmpty)) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.outline.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: colorScheme.outline.withValues(alpha: 0.3),
                  ),
                ),
                child: Column(
                  children: [
                    Container(
                      height: 80,
                      width: 80,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.05),
                            blurRadius: 4,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: customLogoBytes != null
                            ? Image.memory(
                                customLogoBytes!,
                                width: 80,
                                height: 80,
                                fit: BoxFit.cover,
                              )
                            : Image(
                                image: storageImageProvider(loadedLogoUrl!),
                                width: 80,
                                height: 80,
                                fit: BoxFit.cover,
                                errorBuilder: (context, error, stackTrace) =>
                                    const Icon(
                                      Icons.broken_image_outlined,
                                      size: 28,
                                    ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton.icon(
                          onPressed: onRemoveCustomLogo,
                          icon: Icon(
                            Icons.delete_outline,
                            color: colorScheme.error,
                            size: 18,
                          ),
                          label: Text(
                            'Remove',
                            style: TextStyle(color: colorScheme.error),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          onPressed: onPickCustomLogo,
                          icon: const Icon(
                            Icons.change_circle_outlined,
                            size: 18,
                          ),
                          label: const Text('Change'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: colorScheme.primaryContainer,
                            foregroundColor: colorScheme.onPrimaryContainer,
                            elevation: 0,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ] else ...[
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: onPickCustomLogo,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      vertical: 20,
                      horizontal: 16,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.outline.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: colorScheme.outline.withValues(alpha: 0.6),
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.add_photo_alternate_outlined,
                          size: 28,
                          color: colorScheme.primary.withValues(alpha: 0.8),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Click to upload custom logo image',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Supported formats: PNG, JPG',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ] else ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
              decoration: BoxDecoration(
                color: colorScheme.outline.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline,
                    size: 18,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Using logo from App Settings/Details',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],

        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 16),

        // Firm Name
        _buildSourceSelector(
          colorScheme: colorScheme,
          label: 'Firm Name Source',
          useCustom: useCustomFirmName,
          onChanged: onUseCustomFirmNameChanged,
        ),
        if (useCustomFirmName) ...[
          const SizedBox(height: 12),
          CustomTextField(
            controller: customFirmNameCtrl,
            hintText: 'Enter custom firm name',
            title: 'Custom Firm Name',
            maxLength: 30,
          ),
        ] else ...[
          const SizedBox(height: 8),
          Text(
            'Current: ${Globals.firmDetails?.firmName ?? 'Avdok Law Offices'}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.6),
              fontStyle: FontStyle.italic,
            ),
          ),
        ],

        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 16),

        // Address
        _buildSourceSelector(
          colorScheme: colorScheme,
          label: 'Firm Address Source',
          useCustom: useCustomAddress,
          onChanged: onUseCustomAddressChanged,
        ),
        if (useCustomAddress) ...[
          const SizedBox(height: 12),
          CustomTextField(
            controller: customAddressCtrl,
            hintText: 'Enter custom address',
            title: 'Custom Address',
            minLines: 2,
            maxLines: 4,
            maxLength: 50,
          ),
        ] else ...[
          const SizedBox(height: 8),
          Text(
            'Current: ${_getAppDetailsAddress()}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.6),
              fontStyle: FontStyle.italic,
            ),
          ),
        ],

        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 16),

        // Email
        _buildSourceSelector(
          colorScheme: colorScheme,
          label: 'Firm Email Source',
          useCustom: useCustomEmail,
          onChanged: onUseCustomEmailChanged,
        ),
        if (useCustomEmail) ...[
          const SizedBox(height: 12),
          CustomTextField(
            controller: customEmailCtrl,
            hintText: 'Enter custom email address',
            title: 'Custom Email',
            isEmail: true,
            maxLength: 30,
          ),
        ] else ...[
          const SizedBox(height: 8),
          Text(
            'Current: ${Globals.userDetails?.email ?? 'contact@advoklaw.com'}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.6),
              fontStyle: FontStyle.italic,
            ),
          ),
        ],

        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 16),

        // Phone
        _buildSourceSelector(
          colorScheme: colorScheme,
          label: 'Firm Phone Source',
          useCustom: useCustomPhone,
          onChanged: onUseCustomPhoneChanged,
        ),
        if (useCustomPhone) ...[
          const SizedBox(height: 12),
          CustomTextField(
            controller: customPhoneCtrl,
            hintText: 'Enter custom phone number',
            title: 'Custom Phone',
            maxLength: 10,
            isOnlyNumber: true,
          ),
        ] else ...[
          const SizedBox(height: 8),
          Text(
            'Current: ${Globals.userDetails?.phoneNumber ?? '+91 98765 43210'}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.6),
              fontStyle: FontStyle.italic,
            ),
          ),
        ],

        // ── GST Number ───────────────────────────────────────────────
        if (Globals.firmDetails?.gstNumber != null || useCustomGst) ...[
          const SizedBox(height: 16),
          const Divider(height: 1),
          const SizedBox(height: 16),
          _buildSourceSelector(
            colorScheme: colorScheme,
            label: 'GST Number Source',
            useCustom: useCustomGst,
            onChanged: onUseCustomGstChanged,
          ),
          if (useCustomGst) ...[
            const SizedBox(height: 12),
            CustomTextField(
              controller: customGstCtrl,
              hintText: 'Enter GST Number',
              title: 'Custom GST Number',
              isGst: true,
              capitalization: TextCapitalization.characters,
            ),
          ] else ...[
            const SizedBox(height: 8),
            Text(
              'Current: ${Globals.firmDetails?.gstNumber ?? ''}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.6),
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
        ],

        // ── PAN Number ───────────────────────────────────────────────
        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 16),
        _buildToggleRow(
          theme: theme,
          colorScheme: colorScheme,
          title: 'Show PAN Number',
          subtitle: 'Display PAN number on the invoice',
          value: showPanNumber,
          onChanged: onShowPanNumberChanged,
        ),
        if (showPanNumber) ...[
          _buildToggleRow(
            theme: theme,
            colorScheme: colorScheme,
            title: 'Ask while creating invoice',
            subtitle:
                'Ask whether to show the PAN number every time an invoice is '
                'saved. Off: the PAN is shown on every invoice.',
            value: askPanOnInvoice,
            onChanged: onAskPanOnInvoiceChanged,
          ),
          const SizedBox(height: 8),
          _buildSourceSelector(
            colorScheme: colorScheme,
            label: 'PAN Number Source',
            useCustom: useCustomPan,
            onChanged: onUseCustomPanChanged,
          ),
          if (useCustomPan) ...[
            const SizedBox(height: 12),
            CustomTextField(
              controller: customPanCtrl,
              hintText: 'Enter PAN Number',
              title: 'Custom PAN Number',
              isPan: true,
              capitalization: TextCapitalization.characters,
            ),
          ] else ...[
            const SizedBox(height: 8),
            Text(
              'Current: ${Globals.firmDetails?.pancardNumber ?? ''}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.6),
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
        ],
      ],
    );
  }

  String _getAppDetailsAddress() {
    final firm = Globals.firmDetails;
    if (firm == null) return '404 Court Complex, New Delhi, Delhi 110001';
    final parts = [
      if (firm.landmark != null && firm.landmark!.trim().isNotEmpty)
        firm.landmark!.trim(),
      if (firm.city != null && firm.city!.trim().isNotEmpty) firm.city!.trim(),
      if (firm.state != null && firm.state!.trim().isNotEmpty)
        firm.state!.trim(),
      if (firm.pincode != null && firm.pincode!.trim().isNotEmpty)
        firm.pincode!.trim(),
    ];
    return parts.isEmpty
        ? '404 Court Complex, New Delhi, Delhi 110001'
        : parts.join(', ');
  }

  // ── Terms & Conditions ────────────────────────────────────────────

  Widget _buildTermsSettings(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildToggleRow(
          theme: theme,
          colorScheme: colorScheme,
          title: 'Show Terms & Conditions',
          subtitle: 'Display T&C block on the invoice',
          value: showTerms,
          onChanged: onShowTermsChanged,
        ),
        if (showTerms) ...[
          const SizedBox(height: 12),
          CustomTextField(
            controller: termsCtrl,
            hintText: 'Enter invoice T&C guidelines here...',
            maxLines: 4,
            minLines: 3,
            maxLength: 170,
          ),
          const SizedBox(height: 4),
          Builder(
            builder: (context) {
              final cs = Theme.of(context).colorScheme;
              final ts = Theme.of(context).textTheme;
              return Align(
                alignment: Alignment.centerRight,
                child: Text(
                  '${termsCtrl.text.length}/170',
                  style: ts.bodySmall?.copyWith(
                    color: termsCtrl.text.length > 170
                        ? cs.error
                        : cs.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  // ── Bank Details ──────────────────────────────────────────────────

  Widget _buildBankDetailsSettings(ThemeData theme, ColorScheme colorScheme) {
    final multiple = bankAccounts.length > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildToggleRow(
          theme: theme,
          colorScheme: colorScheme,
          title: 'Show Bank Details',
          subtitle:
              'Display bank account details on invoice. Each account '
              'below also has its own payment QR / UPI.',
          value: showBankDetails,
          onChanged: onShowBankDetailsChanged,
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < bankAccounts.length; i++) ...[
          _buildBankAccountCard(
            theme: theme,
            colorScheme: colorScheme,
            index: i,
            account: bankAccounts[i],
            canRemove: multiple,
          ),
          const SizedBox(height: 12),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: onAddBankAccount,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Add more'),
          ),
        ),
        // Only meaningful with 2+ accounts. With a single account there is
        // nothing to choose, so it is simply the default on every invoice.
        if (multiple) ...[
          const SizedBox(height: 16),
          const Divider(height: 1),
          const SizedBox(height: 12),
          _buildToggleRow(
            theme: theme,
            colorScheme: colorScheme,
            title: 'Select bank account while creating invoice',
            subtitle:
                'Ask which account to show every time an invoice is saved. '
                'Off: every invoice shows the default account.',
            value: selectBankOnInvoice,
            onChanged: onSelectBankOnInvoiceChanged,
          ),
        ],
      ],
    );
  }

  Widget _buildBankAccountCard({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required int index,
    required BankAccountDraft account,
    required bool canRemove,
  }) {
    return Container(
      key: ValueKey(account.id),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.outline.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: account.isDefault
              ? colorScheme.primary.withValues(alpha: 0.6)
              : colorScheme.outline.withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        'Bank Account ${index + 1}',
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                    if (account.isDefault) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          'Default',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (!account.isDefault && canRemove)
                TextButton(
                  onPressed: () => onSetDefaultBankAccount(account),
                  child: const Text('Set as default'),
                ),
              if (canRemove)
                IconButton(
                  tooltip: 'Remove this account',
                  onPressed: () => onRemoveBankAccount(account),
                  icon: Icon(
                    Icons.delete_outline,
                    color: colorScheme.error,
                    size: 20,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: CustomTextField(
                  controller: account.bankName,
                  hintText: 'e.g. State Bank of India',
                  title: 'Bank Name',
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: CustomTextField(
                  controller: account.accountHolderName,
                  hintText: 'e.g. Avdok Law Offices',
                  title: 'Account Holder Name',
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: CustomTextField(
                  controller: account.accountNumber,
                  hintText: 'Account Number',
                  title: 'Account Number',
                  isOnlyNumber: true,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: CustomTextField(
                  controller: account.ifscCode,
                  hintText: 'e.g. SBIN0001234',
                  title: 'IFSC Code',
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1),
          const SizedBox(height: 12),
          Text(
            'Payment QR / UPI',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 8),
          _buildAccountPaymentSection(theme, colorScheme, account),
        ],
      ),
    );
  }

  /// The payment QR / UPI settings of one bank account. Printed in the
  /// invoice's "Scan to pay" box when this account is the one on the bill.
  Widget _buildAccountPaymentSection(
    ThemeData theme,
    ColorScheme colorScheme,
    BankAccountDraft account,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildToggleRow(
          theme: theme,
          colorScheme: colorScheme,
          title: 'Show UPI ID',
          subtitle: 'Print this account\'s UPI ID beside the bank details',
          value: account.showUpi,
          onChanged: (v) => onBankAccountsChanged(() => account.showUpi = v),
        ),
        if (account.showUpi) ...[
          const SizedBox(height: 12),
          CustomTextField(
            controller: account.upiId,
            hintText: 'e.g. firmname@upi',
            title: 'UPI ID',
          ),
        ],
        const SizedBox(height: 12),
        _buildToggleRow(
          theme: theme,
          colorScheme: colorScheme,
          title: 'Show Payment QR Code',
          subtitle:
              'Print a scannable QR (UPI / payment link) for this account',
          value: account.showQr,
          onChanged: (v) => onBankAccountsChanged(() {
            account.showQr = v;
            if (!v) {
              account.qrBytes = null;
              account.qrUrl = null;
            }
          }),
        ),
        if (account.showQr) ...[
          const SizedBox(height: 12),
          if (account.hasQr)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.outline.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: colorScheme.outline.withValues(alpha: 0.3),
                ),
              ),
              child: Column(
                children: [
                  Container(
                    height: 140,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: account.qrBytes != null
                          ? Image.memory(account.qrBytes!, fit: BoxFit.contain)
                          : Image(
                              image: storageImageProvider(account.qrUrl!),
                              fit: BoxFit.contain,
                              errorBuilder: (context, error, stackTrace) =>
                                  const Icon(
                                    Icons.broken_image_outlined,
                                    size: 28,
                                  ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildSizeControl(
                    theme: theme,
                    colorScheme: colorScheme,
                    label: 'QR Code Size',
                    percent: account.qrSizePercent,
                    onChanged: (v) =>
                        onBankAccountsChanged(() => account.qrSizePercent = v),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton.icon(
                        onPressed: () => onBankAccountsChanged(() {
                          account.qrBytes = null;
                          account.qrUrl = null;
                        }),
                        icon: Icon(
                          Icons.delete_outline,
                          color: colorScheme.error,
                          size: 18,
                        ),
                        label: Text(
                          'Remove',
                          style: TextStyle(color: colorScheme.error),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        onPressed: () => onPickAccountQr(account),
                        icon: const Icon(
                          Icons.change_circle_outlined,
                          size: 18,
                        ),
                        label: const Text('Change'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: colorScheme.primaryContainer,
                          foregroundColor: colorScheme.onPrimaryContainer,
                          elevation: 0,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            )
          else
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => onPickAccountQr(account),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    vertical: 24,
                    horizontal: 16,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.outline.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: colorScheme.outline.withValues(alpha: 0.6),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.qr_code_2_rounded,
                        size: 32,
                        color: colorScheme.primary.withValues(alpha: 0.8),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Click to upload QR code image',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Supported formats: PNG, JPG',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }

  // ── Signature ─────────────────────────────────────────────────────

  Widget _buildSignatureSettings(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildToggleRow(
          theme: theme,
          colorScheme: colorScheme,
          title: 'Enable Signature Area',
          subtitle: 'Show an authorized signature block at bottom right',
          value: enableSignature,
          onChanged: onEnableSignatureChanged,
        ),
        if (enableSignature) ...[
          const SizedBox(height: 12),
          CustomTextField(
            controller: signatoryTitleCtrl,
            hintText: 'e.g. Managing Partner',
            title: 'Signatory Title',
          ),
          const SizedBox(height: 16),
          const Divider(height: 1),
          const SizedBox(height: 12),
          _buildToggleRow(
            theme: theme,
            colorScheme: colorScheme,
            title: 'Show Image Signature',
            subtitle:
                'Render a signature image instead of a generic script font',
            value: showImageSignature,
            onChanged: onShowImageSignatureChanged,
          ),
          if (showImageSignature) ...[
            const SizedBox(height: 12),
            if (signatureBytes != null ||
                (loadedSignatureUrl != null &&
                    loadedSignatureUrl!.isNotEmpty)) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.outline.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: colorScheme.outline.withValues(alpha: 0.3),
                  ),
                ),
                child: Column(
                  children: [
                    Container(
                      height: 100,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.05),
                            blurRadius: 4,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(8.0),
                        child: signatureBytes != null
                            ? Image.memory(signatureBytes!, fit: BoxFit.contain)
                            : Image(
                                image: storageImageProvider(
                                  loadedSignatureUrl!,
                                ),
                                fit: BoxFit.contain,
                                errorBuilder: (context, error, stackTrace) =>
                                    const Icon(
                                      Icons.broken_image_outlined,
                                      size: 28,
                                    ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildSizeControl(
                      theme: theme,
                      colorScheme: colorScheme,
                      label: 'Signature Size',
                      percent: signatureSizePercent,
                      onChanged: onSignatureSizeChanged,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton.icon(
                          onPressed: onRemoveSignature,
                          icon: Icon(
                            Icons.delete_outline,
                            color: colorScheme.error,
                            size: 18,
                          ),
                          label: Text(
                            'Remove',
                            style: TextStyle(color: colorScheme.error),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          onPressed: onPickSignature,
                          icon: const Icon(
                            Icons.change_circle_outlined,
                            size: 18,
                          ),
                          label: const Text('Change'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: colorScheme.primaryContainer,
                            foregroundColor: colorScheme.onPrimaryContainer,
                            elevation: 0,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ] else ...[
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: onPickSignature,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      vertical: 24,
                      horizontal: 16,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.outline.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: colorScheme.outline.withValues(alpha: 0.6),
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.upload_file_rounded,
                          size: 32,
                          color: colorScheme.primary.withValues(alpha: 0.8),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Click to upload signature image',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Supported formats: PNG, JPG',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      ],
    );
  }

  Widget _buildReferenceDetailsSettings(
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildToggleRow(
          theme: theme,
          colorScheme: colorScheme,
          title: 'Show Reference Details',
          subtitle:
              'Print the file number, loan account and sourcing person details '
              'entered on the bill in a card above the items table. Empty '
              'fields are skipped.',
          value: showReferenceDetails,
          onChanged: onShowReferenceDetailsChanged,
        ),
        if (showReferenceDetails) ...[
          const SizedBox(height: 8),
          Text(
            'Fields to print',
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: InvoiceReferenceField.values.map((field) {
              final selected = referenceFields.contains(field);
              return FilterChip(
                label: Text(field.label),
                selected: selected,
                selectedColor: colorScheme.primary,
                checkmarkColor: colorScheme.onPrimary,
                mouseCursor: SystemMouseCursors.click,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(100),
                ),
                labelStyle: TextStyle(
                  color: selected
                      ? colorScheme.onPrimary
                      : colorScheme.onSurface,
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                ),
                onSelected: (v) {
                  final next = {...referenceFields};
                  if (v) {
                    next.add(field);
                  } else {
                    if (next.length <= 1) {
                      ToastService.show(
                        'Keep at least one field, or turn off Show Reference Details.',
                        type: ToastType.error,
                      );
                      return;
                    }
                    next.remove(field);
                  }
                  onReferenceFieldsChanged(next);
                },
              );
            }).toList(),
          ),
        ],
      ],
    );
  }

  Widget _buildTableColumnSettings(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildToggleRow(
          theme: theme,
          colorScheme: colorScheme,
          title: 'Show Quantity Column',
          subtitle: 'Display the Qty column in the line-item table',
          value: showQtyColumn,
          onChanged: onShowQtyColumnChanged,
        ),
        const SizedBox(height: 12),
        _buildToggleRow(
          theme: theme,
          colorScheme: colorScheme,
          title: 'Show Discount Column',
          subtitle:
              'Display the Discount % column (hidden automatically when no item has a discount)',
          value: showDiscountColumn,
          onChanged: onShowDiscountColumnChanged,
        ),
      ],
    );
  }

  Widget _buildAdvertisementSettings(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildToggleRow(
          theme: theme,
          colorScheme: colorScheme,
          title: 'Show Avdok Advertisement',
          subtitle:
              'Display Avdok branding footer at the bottom of the invoice',
          value: showAdvokAdd,
          onChanged: onShowAdvokAddChanged,
        ),
      ],
    );
  }
}
