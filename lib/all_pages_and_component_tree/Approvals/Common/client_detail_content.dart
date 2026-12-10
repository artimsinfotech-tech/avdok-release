import 'package:material_ui/material_ui.dart';

/// Builds a rich, card-based client detail UI for approvals.
/// Used in both web and phone views for consistent client display.
class ClientDetailContent extends StatelessWidget {
  final Map<String, dynamic> data;
  final Map<String, dynamic>? oldData;

  const ClientDetailContent({super.key, required this.data, this.oldData});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final name = data['name']?.toString() ?? 'N/A';
    final isOrg = data['org'] == true;
    final clientType = isOrg ? 'Organization' : 'Individual';

    // Helper to check if a field has changed
    bool isFieldChanged(String key) {
      if (oldData == null) return false;
      final newValue = data[key]?.toString();
      final oldValue = oldData![key]?.toString();
      return newValue != oldValue;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Header Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: colorScheme.outline.withValues(alpha: 0.8),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.blue.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Colors.blue.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      clientType,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: Colors.blue.shade700,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                name,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurface,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Basic Details
        _buildClientFormCard(
          context,
          theme,
          colorScheme,
          title: 'Basic Details',
          icon: Icons.person_outline,
          children: [
            _buildClientDetailRow(
              context,
              theme,
              colorScheme,
              Icons.email_outlined,
              'Email',
              data['email']?.toString(),
              isChanged: isFieldChanged('email'),
            ),
            _buildClientDetailRow(
              context,
              theme,
              colorScheme,
              Icons.phone_outlined,
              'Phone Number 1',
              data['contact_number_1']?.toString(),
              isChanged: isFieldChanged('contact_number_1'),
            ),
            if (data['contact_number_2'] != null &&
                data['contact_number_2'].toString().isNotEmpty)
              _buildClientDetailRow(
                context,
                theme,
                colorScheme,
                Icons.phone_outlined,
                'Phone Number 2',
                data['contact_number_2']?.toString(),
                isChanged: isFieldChanged('contact_number_2'),
              ),
            if (isOrg)
              _buildClientDetailRow(
                context,
                theme,
                colorScheme,
                Icons.person_pin_outlined,
                'Contact Person',
                data['contact_person_name_for_org']?.toString(),
                isChanged: isFieldChanged('contact_person_name_for_org'),
              ),
          ],
        ),
        const SizedBox(height: 16),

        // Address Details
        _buildClientFormCard(
          context,
          theme,
          colorScheme,
          title: 'Address Details',
          icon: Icons.location_on_outlined,
          children: [
            _buildClientDetailRow(
              context,
              theme,
              colorScheme,
              Icons.home_outlined,
              'Address',
              data['address']?.toString(),
              isChanged: isFieldChanged('address'),
            ),
            _buildClientDetailRow(
              context,
              theme,
              colorScheme,
              Icons.map_outlined,
              'State',
              data['state']?.toString(),
              isChanged: isFieldChanged('state'),
            ),
            _buildClientDetailRow(
              context,
              theme,
              colorScheme,
              Icons.pin_drop_outlined,
              'Pincode',
              data['pincode']?.toString(),
              isChanged: isFieldChanged('pincode'),
            ),
          ],
        ),

        // Reference Details
        if (data['client_source'] != null ||
            data['ref_firm_name'] != null ||
            data['firm_contact_number'] != null ||
            data['ref_firm_contact_person_name'] != null ||
            data['ref_firm_address'] != null) ...[
          const SizedBox(height: 16),
          _buildClientFormCard(
            context,
            theme,
            colorScheme,
            title: 'Reference Details',
            icon: Icons.business_outlined,
            children: [
              if (data['client_source'] != null)
                _buildClientDetailRow(
                  context,
                  theme,
                  colorScheme,
                  Icons.source_outlined,
                  'Client Source',
                  data['client_source']?.toString(),
                  isChanged: isFieldChanged('client_source'),
                ),
              if (data['ref_firm_name'] != null)
                _buildClientDetailRow(
                  context,
                  theme,
                  colorScheme,
                  Icons.apartment_outlined,
                  'Ref Firm Name',
                  data['ref_firm_name']?.toString(),
                  isChanged: isFieldChanged('ref_firm_name'),
                ),
              if (data['firm_contact_number'] != null)
                _buildClientDetailRow(
                  context,
                  theme,
                  colorScheme,
                  Icons.phone_outlined,
                  'Firm Contact',
                  data['firm_contact_number']?.toString(),
                  isChanged: isFieldChanged('firm_contact_number'),
                ),
              if (data['ref_firm_contact_person_name'] != null)
                _buildClientDetailRow(
                  context,
                  theme,
                  colorScheme,
                  Icons.person_outline,
                  'Ref Contact Person',
                  data['ref_firm_contact_person_name']?.toString(),
                  isChanged: isFieldChanged('ref_firm_contact_person_name'),
                ),
              if (data['ref_firm_address'] != null)
                _buildClientDetailRow(
                  context,
                  theme,
                  colorScheme,
                  Icons.location_city_outlined,
                  'Ref Firm Address',
                  data['ref_firm_address']?.toString(),
                  isChanged: isFieldChanged('ref_firm_address'),
                ),
            ],
          ),
        ],

        // Extra Contacts
        if (!isOrg &&
            (data['fathers_name'] != null || data['spouse_name'] != null)) ...[
          const SizedBox(height: 16),
          _buildClientFormCard(
            context,
            theme,
            colorScheme,
            title: 'Extra Contacts',
            icon: Icons.family_restroom_outlined,
            children: [
              if (data['fathers_name'] != null &&
                  data['fathers_name'].toString().isNotEmpty)
                _buildClientDetailRow(
                  context,
                  theme,
                  colorScheme,
                  Icons.person_outline,
                  'Father\'s Name',
                  data['fathers_name']?.toString(),
                  isChanged: isFieldChanged('fathers_name'),
                ),
              if (data['spouse_name'] != null &&
                  data['spouse_name'].toString().isNotEmpty)
                _buildClientDetailRow(
                  context,
                  theme,
                  colorScheme,
                  Icons.person_outline,
                  'Spouse\'s Name',
                  data['spouse_name']?.toString(),
                  isChanged: isFieldChanged('spouse_name'),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildClientFormCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme, {
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.4)),
        boxShadow: [
          BoxShadow(
            color: colorScheme.shadow.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(12),
                topRight: Radius.circular(12),
              ),
              border: Border(
                bottom: BorderSide(
                  color: colorScheme.outline.withValues(alpha: 0.2),
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(icon, size: 20, color: colorScheme.primary),
                const SizedBox(width: 12),
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildClientDetailRow(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    IconData icon,
    String label,
    String? value, {
    bool isChanged = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: isChanged ? const EdgeInsets.all(8) : null,
        decoration: isChanged
            ? BoxDecoration(
                color: colorScheme.primaryContainer.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: colorScheme.primary.withValues(alpha: 0.3),
                ),
              )
            : null,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
            const SizedBox(width: 12),
            SizedBox(
              width: 140,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      '$label:',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (isChanged) ...[
                    const SizedBox(width: 4),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Icon(
                        Icons.circle,
                        size: 6,
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                value?.isNotEmpty == true ? value! : 'N/A',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.7),
                  fontWeight: isChanged ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
