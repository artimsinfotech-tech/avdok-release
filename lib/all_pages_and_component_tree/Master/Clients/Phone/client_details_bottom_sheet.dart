import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../database/database.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/Components/section_card.dart';

class ClientDetailsBottomSheet extends StatefulWidget {
  final Client client;
  final VoidCallback? onEdit;

  const ClientDetailsBottomSheet({
    super.key,
    required this.client,
    this.onEdit,
  });

  @override
  State<ClientDetailsBottomSheet> createState() =>
      _ClientDetailsBottomSheetState();
}

class _ClientDetailsBottomSheetState extends State<ClientDetailsBottomSheet> {
  bool _isValid(String? value) {
    if (value == null) return false;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.toUpperCase() == 'N/A') return false;
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.9,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, scrollController) => Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            // Drag handle
            Container(
              margin: const EdgeInsets.symmetric(vertical: 12),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Theme.of(
                  context,
                ).colorScheme.outline.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Expanded(
              child: GestureDetector(
                onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                behavior: HitTestBehavior.opaque,
                child: SingleChildScrollView(
                  controller: scrollController,
                  padding: const EdgeInsets.all(20),
                  child: _buildContent(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final client = widget.client;
    final isOrganization = client.org;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── Client Header Card ────────────────────────────────────────
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: colorScheme.outline.withValues(alpha: 0.8),
            ),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 36,
                backgroundColor: colorScheme.primary.withValues(alpha: 0.1),
                child: Icon(
                  isOrganization
                      ? Icons.business_rounded
                      : Icons.person_rounded,
                  color: colorScheme.primary,
                  size: 36,
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      client.name ?? 'Unknown',
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (_isValid(client.email))
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              client.email!,
                              style: textTheme.titleSmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            onTap: () async {
                              await Clipboard.setData(
                                ClipboardData(text: client.email!),
                              );
                              if (!mounted) return;
                              ToastService.show('Email copied to clipboard');
                            },
                            child: Icon(
                              Icons.copy_outlined,
                              size: 16,
                              color: colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    if (!isOrganization && _isValid(client.contactNumber1)) ...[
                      const SizedBox(height: 2),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              client.contactNumber1!,
                              style: textTheme.titleSmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            onTap: () async {
                              final Uri launchUri = Uri(
                                scheme: 'tel',
                                path: client.contactNumber1,
                              );
                              if (await canLaunchUrl(launchUri)) {
                                await launchUrl(launchUri);
                              } else {
                                if (!mounted) return;
                                ToastService.show(
                                  'Could not open dialer',
                                  type: ToastType.error,
                                );
                              }
                            },
                            child: Icon(
                              Icons.phone_outlined,
                              size: 16,
                              color: colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: isOrganization
                                ? Colors.blue.withValues(alpha: 0.1)
                                : Colors.green.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isOrganization
                                  ? Colors.blue.withValues(alpha: 0.3)
                                  : Colors.green.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Text(
                            isOrganization ? 'ORGANIZATION' : 'INDIVIDUAL',
                            style: textTheme.labelMedium?.copyWith(
                              color: isOrganization
                                  ? Colors.blue
                                  : Colors.green,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        if (_isValid(client.clientSource) &&
                            client.clientSource == 'Referred') ...[
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.orange.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: Colors.orange.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.handshake_outlined,
                                  size: 14,
                                  color: Colors.orange.shade700,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'REFERRED',
                                  style: textTheme.labelMedium?.copyWith(
                                    color: Colors.orange.shade700,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),

        // ── Referral Details Card ─────────────────────────────────────
        if (client.clientSource == 'Referred' &&
            (_isValid(client.refFirmName) ||
                _isValid(client.refFirmAddress) ||
                _isValid(client.refFirmEmail))) ...[
          SectionCard(
            title: 'Referral Details',
            icon: Icons.handshake_rounded,
            children: [
              _buildDetailRow(
                context,
                Icons.business_center_outlined,
                'Firm Name',
                client.refFirmName,
              ),
              _buildDetailRow(
                context,
                Icons.location_on_outlined,
                'Firm Address',
                client.refFirmAddress,
              ),
              _buildDetailRow(
                context,
                Icons.email_outlined,
                'Firm Email',
                client.refFirmEmail,
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],

        // ── Financial Details Card ─────────────────────────────────────
        if (_isValid(client.balance) &&
            (double.tryParse(client.balance!) ?? 0) != 0) ...[
          SectionCard(
            title: 'Financial Details',
            icon: Icons.account_balance_wallet_rounded,
            children: [
              _buildDetailRow(
                context,
                Icons.payments_outlined,
                'Balance',
                client.balance,
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],

        // ── Basic Details Card (Organization only) ────────────────────
        if (isOrganization &&
            (_isValid(client.contactNumber1) ||
                _isValid(client.contactNumber2) ||
                _isValid(client.contactPersonNameForOrg) ||
                _isValid(client.contactPersonDesignationForOrg))) ...[
          SectionCard(
            title: 'Basic Details',
            icon: CupertinoIcons.person_crop_circle_fill,
            children: [
              _buildDetailRow(
                context,
                Icons.phone_outlined,
                'Phone',
                client.contactNumber1,
              ),
              _buildDetailRow(
                context,
                Icons.phone_android_outlined,
                'Optional Phone',
                client.contactNumber2,
              ),
              _buildDetailRow(
                context,
                Icons.person_outline,
                'Contact Person',
                client.contactPersonNameForOrg,
              ),
              _buildDetailRow(
                context,
                Icons.badge_outlined,
                'Contact Person Designation',
                client.contactPersonDesignationForOrg,
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],

        // ── Address Card ─────────────────────────────────────────────
        if (_isValid(client.address) ||
            _isValid(client.state) ||
            _isValid(client.pincode)) ...[
          SectionCard(
            title: 'Address',
            icon: CupertinoIcons.location_solid,
            children: [
              _buildDetailRow(
                context,
                Icons.location_on_outlined,
                'Full Address',
                client.address,
              ),
              _buildDetailRow(
                context,
                Icons.location_city_outlined,
                'State',
                client.state,
              ),
              _buildDetailRow(
                context,
                Icons.pin_outlined,
                'Pincode',
                client.pincode,
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],

        // ── GST Card ─────────────────────────────────────────────────
        if (_isValid(client.gstNumber)) ...[
          SectionCard(
            title: 'GST Details',
            icon: CupertinoIcons.doc_text_fill,
            children: [
              _buildDetailRow(
                context,
                Icons.receipt_long_outlined,
                'GSTIN',
                client.gstNumber,
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],

        // ── Extra Contacts Card (Individual only) ────────────────────
        if (!isOrganization &&
            (_isValid(client.fathersName) ||
                _isValid(client.contactNumber2) ||
                _isValid(client.spouseName))) ...[
          SectionCard(
            title: 'Extra Contacts',
            icon: CupertinoIcons.person_2,
            children: [
              _buildDetailRow(
                context,
                Icons.person_outline,
                "Father's Name",
                client.fathersName,
              ),
              _buildDetailRow(
                context,
                Icons.phone_outlined,
                "Father's Phone",
                client.contactNumber2,
              ),
              _buildDetailRow(
                context,
                Icons.favorite_outline,
                "Spouse's Name",
                client.spouseName,
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],

        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildDetailRow(
    BuildContext context,
    IconData icon,
    String label,
    String? value,
  ) {
    if (!_isValid(value)) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
          const SizedBox(width: 12),
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value!,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
