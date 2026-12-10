import 'package:material_ui/material_ui.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/file_viewer.dart';

class UserDetailsDocumentRow extends StatelessWidget {
  final String label;
  final String? value;
  final String? filePath;
  final ColorScheme colorScheme;
  final TextTheme textTheme;
  final String? employeeName;
  final VoidCallback? onEdit;
  final bool terminated;

  const UserDetailsDocumentRow({
    super.key,
    required this.label,
    required this.value,
    required this.filePath,
    required this.colorScheme,
    required this.textTheme,
    required this.employeeName,
    this.onEdit,
    this.terminated = false,
  });

  @override
  Widget build(BuildContext context) {
    final hasFile = filePath != null && filePath!.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (value == null || value!.isEmpty)
            TextButton.icon(
              onPressed: terminated
                  ? () {
                      ToastService.show(
                        'This user is terminated. Cannot add documents.',
                        type: ToastType.error,
                      );
                    }
                  : (onEdit ?? () {}),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: Text(
                'Add ${label.replaceAll(' No.', '')}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                backgroundColor: colorScheme.primary.withValues(alpha: 0.1),
                foregroundColor: colorScheme.primary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            )
          else
            Text(
              value ?? '\u2014',
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface,
              ),
            ),
          if (hasFile) ...[
            TextButton.icon(
              onPressed: () {
                openFileViewer(context, filePath!, title: label);
              },
              icon: const Icon(Icons.visibility_outlined, size: 16),
              label: const Text(
                'View',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                backgroundColor: colorScheme.primary.withValues(alpha: 0.1),
                foregroundColor: colorScheme.primary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ],
          if (value != null && value!.isNotEmpty && terminated == false) ...[
            IconButton(
              onPressed: onEdit ?? () {},
              icon: Icon(
                Icons.edit_outlined,
                size: 18,
                color: colorScheme.primary,
              ),
              tooltip: 'Edit',
              visualDensity: VisualDensity.compact,
            ),
          ],
        ],
      ),
    );
  }
}
