import 'package:material_ui/material_ui.dart';

import '../../../../Global/Components/permissions/permissions_list.dart';

class DsgPermissionsPhone extends StatelessWidget {
  final String? designationId;
  final String? designationName; // NEW: For human-readable logging
  final PermissionRowsFetcher fetchPermissions;
  final PermissionSyncTrigger triggerSync;
  final FirmIdResolver resolveFirmId;

  const DsgPermissionsPhone({
    super.key,
    required this.designationId,
    this.designationName,
    required this.fetchPermissions,
    required this.triggerSync,
    required this.resolveFirmId,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return SafeArea(
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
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
                          Icons.admin_panel_settings_outlined,
                          color: colorScheme.primary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        'Permissions',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                    style: IconButton.styleFrom(
                      hoverColor: colorScheme.error.withValues(alpha: 0.1),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: PermissionsList(
                  designationId: designationId,
                  entityName: designationName,
                  fetchPermissions: fetchPermissions,
                  triggerSync: triggerSync,
                  resolveFirmId: resolveFirmId,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
