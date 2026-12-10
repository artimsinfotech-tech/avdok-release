import 'package:material_ui/material_ui.dart';
import 'package:avdok/Global/Constants/permission_keys.dart';
import '../../../services/globals.dart';

class PermissionDetailBlock extends StatelessWidget {
  final String id;
  final String tabName;
  final bool showView;
  final bool showExtraPermission;
  final bool Function(String id, String key) getPermission;
  final void Function(String id, String key, bool value) onPermissionChanged;
  final Future<void> Function(String id) onCommitChanges;

  const PermissionDetailBlock({
    super.key,
    required this.id,
    this.tabName = '',
    this.showView = true,
    this.showExtraPermission = false,
    required this.getPermission,
    required this.onPermissionChanged,
    required this.onCommitChanges,
  });

  @override
  Widget build(BuildContext context) {
    final bool viewValue = showView
        ? getPermission(id, PermissionKeys.canView)
        : true;

    final List<Widget> children = [];

    // Login Approval: one switch (stored in manages_approval).
    if (id == 'login_approval') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildPermissionSwitch(
            context: context,
            id: id,
            key: PermissionKeys.managesApproval,
            title: 'Approve Logins',
            subtitle:
                'Enable this if this user can approve the sign-in of members '
                'below them (their juniors) to the firm\'s encrypted data',
          ),
        ],
      );
    }

    // For my_hr_attendance, my_hr_payslip, and my_hr_holiday_list, only show View
    if (id == 'my_hr_attendance' ||
        id == 'my_hr_payslip' ||
        id == 'my_hr_holiday_list') {
      if (showView) {
        String viewSubtitle =
            'Enable this if this user should be able to view their attendance';
        if (id == 'my_hr_payslip') {
          viewSubtitle =
              'Enable this if this user should be able to view their payslip';
        } else if (id == 'my_hr_holiday_list') {
          viewSubtitle =
              'Enable this if this user should be able to view the holiday list';
        }

        children.add(
          _buildPermissionSwitch(
            context: context,
            id: id,
            key: PermissionKeys.canView,
            title: 'View',
            subtitle: viewSubtitle,
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    }

    // My HR leave and loan expose the same View / Create / Delete controls.
    if (id == 'my_hr_leave' || id == 'my_hr_loan') {
      final recordName = id == 'my_hr_loan' ? 'loan' : 'leave';
      final createAction = id == 'my_hr_loan'
          ? 'apply for a loan'
          : 'apply for leave';

      if (showView) {
        children.addAll([
          _buildPermissionSwitch(
            context: context,
            id: id,
            key: PermissionKeys.canView,
            title: 'View',
            subtitle:
                'Enable this if this user should be able to view their $recordName records',
            onChangedOverride: (val) {
              onPermissionChanged(id, PermissionKeys.canView, val);
              if (!val) {
                onPermissionChanged(id, PermissionKeys.canCreate, false);
                onPermissionChanged(id, PermissionKeys.canDelete, false);
              }
            },
          ),
          const SizedBox(height: 12),
        ]);
      }

      if (viewValue) {
        children.addAll([
          _buildPermissionSwitch(
            context: context,
            id: id,
            key: PermissionKeys.canCreate,
            title: 'Create',
            subtitle: 'Turn on if this user should be able to $createAction',
          ),
          const SizedBox(height: 12),
          _buildPermissionSwitch(
            context: context,
            id: id,
            key: PermissionKeys.canDelete,
            title: 'Delete',
            subtitle:
                'Turn on if this user should be able to delete their $recordName applications',
          ),
        ]);
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    }

    // People leave and loan expose the same View / Manages Approval controls.
    if (id == 'leave' || id == 'loan') {
      final recordName = id == 'loan' ? 'loan' : 'leave';

      if (showView) {
        children.addAll([
          _buildPermissionSwitch(
            context: context,
            id: id,
            key: PermissionKeys.canView,
            title: 'View',
            subtitle:
                'Enable this if this user should be able to view $recordName records',
            onChangedOverride: (val) {
              onPermissionChanged(id, PermissionKeys.canView, val);
              if (!val) {
                onPermissionChanged(id, PermissionKeys.managesApproval, false);
              }
            },
          ),
          const SizedBox(height: 12),
        ]);
      }

      if (viewValue) {
        children.add(
          _buildPermissionSwitch(
            context: context,
            id: id,
            key: PermissionKeys.managesApproval,
            title: 'Manages Approval',
            subtitle:
                'Enable this if this user can approve or deny $recordName requests from juniors',
          ),
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    }

    // For accounts_invoice_layout, attendance, and payroll, only show View and
    // Update permissions.
    if (id == 'accounts_invoice_layout' ||
        id == 'attendance' ||
        id == 'payroll') {
      final String viewSubtitle;
      final String updateSubtitle;
      if (id == 'attendance') {
        viewSubtitle =
            'Enable this if this user should be able to view their attendance records';
        updateSubtitle =
            'Turn on if users should be able to edit attendance records';
      } else if (id == 'payroll') {
        viewSubtitle =
            'Enable this if this user should be able to view payroll records';
        updateSubtitle =
            'Turn on if users should be able to edit payroll records';
      } else {
        viewSubtitle =
            'Enable this if this user should be able to view invoice layout settings';
        updateSubtitle =
            'Turn on if users should be able to edit invoice layout settings';
      }

      if (showView) {
        children.addAll([
          _buildPermissionSwitch(
            context: context,
            id: id,
            key: PermissionKeys.canView,
            title: 'View',
            subtitle: viewSubtitle,
            onChangedOverride: (val) {
              onPermissionChanged(id, PermissionKeys.canView, val);
              if (!val) {
                onPermissionChanged(id, PermissionKeys.canUpdate, false);
              }
            },
          ),
          const SizedBox(height: 12),
        ]);
      }

      if (viewValue) {
        children.add(
          _buildPermissionSwitch(
            context: context,
            id: id,
            key: PermissionKeys.canUpdate,
            title: 'Update',
            subtitle: updateSubtitle,
          ),
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    }

    // For accounts_reports, only show View permission
    if (id == 'accounts_reports') {
      if (showView) {
        children.addAll([
          _buildPermissionSwitch(
            context: context,
            id: id,
            key: PermissionKeys.canView,
            title: 'View',
            subtitle: 'Enable this if this user should be able to view reports',
          ),
          const SizedBox(height: 12),
        ]);
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    }

    // For calender_appointments, only show View permission
    if (id == 'calender_appointments') {
      if (showView) {
        children.addAll([
          _buildPermissionSwitch(
            context: context,
            id: id,
            key: PermissionKeys.canView,
            title: 'View',
            subtitle: 'Enable this if this user should be able to view entries',
            onChangedOverride: (val) {
              if (!val) {
                onPermissionChanged(id, PermissionKeys.canView, false);
                onPermissionChanged(id, PermissionKeys.managesApproval, false);
                onPermissionChanged(id, PermissionKeys.canViewAll, false);
                onPermissionChanged(id, PermissionKeys.canCreate, false);
                onPermissionChanged(
                  id,
                  PermissionKeys.createNeedsApproval,
                  false,
                );
                onPermissionChanged(id, PermissionKeys.canUpdate, false);
                onPermissionChanged(
                  id,
                  PermissionKeys.updateNeedsApproval,
                  false,
                );
                onPermissionChanged(id, PermissionKeys.canDelete, false);
                onPermissionChanged(
                  id,
                  PermissionKeys.deleteNeedsApproval,
                  false,
                );
              } else {
                onPermissionChanged(id, PermissionKeys.canView, true);
              }
            },
          ),
          const SizedBox(height: 12),
        ]);
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    }

    if (showView) {
      children.addAll([
        _buildPermissionSwitch(
          context: context,
          id: id,
          key: PermissionKeys.canView,
          title: 'View',
          subtitle: 'Enable this if this user should be able to view entries',
          onChangedOverride: (val) {
            if (!val) {
              onPermissionChanged(id, PermissionKeys.canView, false);
              onPermissionChanged(id, PermissionKeys.managesApproval, false);
              onPermissionChanged(id, PermissionKeys.canViewAll, false);
              onPermissionChanged(id, PermissionKeys.canCreate, false);
              onPermissionChanged(
                id,
                PermissionKeys.createNeedsApproval,
                false,
              );
              onPermissionChanged(id, PermissionKeys.canUpdate, false);
              onPermissionChanged(
                id,
                PermissionKeys.updateNeedsApproval,
                false,
              );
              onPermissionChanged(id, PermissionKeys.canDelete, false);
              onPermissionChanged(
                id,
                PermissionKeys.deleteNeedsApproval,
                false,
              );
            } else {
              onPermissionChanged(id, PermissionKeys.canView, true);
              onPermissionChanged(id, PermissionKeys.canCreate, true);
              onPermissionChanged(id, PermissionKeys.canUpdate, true);
              if (id != 'tasks') {
                onPermissionChanged(
                  id,
                  PermissionKeys.createNeedsApproval,
                  true,
                );
                onPermissionChanged(
                  id,
                  PermissionKeys.updateNeedsApproval,
                  true,
                );
              }
            }
          },
        ),
        if (showExtraPermission && viewValue && id != 'tasks')
          _buildPermissionSwitch(
            context: context,
            id: id,
            key: PermissionKeys.canViewAll,
            title: 'View All $tabName',
            subtitle:
                'When enabled, the user can view all $tabName records. When disabled, access is restricted to assigned $tabName only.',
            isNested: true,
          ),
        const SizedBox(height: 12),
      ]);
    }

    if (!viewValue) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    }

    final bool createValue = getPermission(id, PermissionKeys.canCreate);
    final bool updateValue = getPermission(id, PermissionKeys.canUpdate);
    final bool deleteValue = getPermission(id, PermissionKeys.canDelete);

    children.addAll([
      if (id != 'tasks') ...[
        _buildPermissionSwitch(
          context: context,
          id: id,
          key: PermissionKeys.managesApproval,
          title: 'Manages Approval',
          subtitle: 'Enable this if this controls approvals for juniors',
        ),
        const SizedBox(height: 12),
      ],
      _buildPermissionSwitch(
        context: context,
        id: id,
        key: PermissionKeys.canCreate,
        title: 'Create',
        subtitle: 'Turn on if users should be able to create entries',
        onChangedOverride: (val) {
          onPermissionChanged(id, PermissionKeys.canCreate, val);
          if (id != 'tasks') {
            onPermissionChanged(id, PermissionKeys.createNeedsApproval, val);
          }
        },
      ),
      if (createValue && id != 'tasks')
        _buildPermissionSwitch(
          context: context,
          id: id,
          key: PermissionKeys.createNeedsApproval,
          title: 'Create Requires Approval',
          subtitle: 'Turn on if new entries should require admin approval',
          isNested: true,
        ),
      const SizedBox(height: 12),
      _buildPermissionSwitch(
        context: context,
        id: id,
        key: PermissionKeys.canUpdate,
        title: 'Update',
        subtitle: 'Turn on if users should be able to update entries',
        onChangedOverride: (val) {
          onPermissionChanged(id, PermissionKeys.canUpdate, val);
          if (id != 'tasks') {
            onPermissionChanged(id, PermissionKeys.updateNeedsApproval, val);
          }
        },
      ),
      if (updateValue && id != 'tasks')
        _buildPermissionSwitch(
          context: context,
          id: id,
          key: PermissionKeys.updateNeedsApproval,
          title: 'Update Requires Approval',
          subtitle: 'Turn on if entry updates should require admin approval',
          isNested: true,
        ),
      const SizedBox(height: 12),
      _buildPermissionSwitch(
        context: context,
        id: id,
        key: PermissionKeys.canDelete,
        title: 'Delete',
        subtitle: 'Turn on if users should be able to delete entries',
        onChangedOverride: (val) {
          onPermissionChanged(id, PermissionKeys.canDelete, val);
          if (id != 'tasks') {
            onPermissionChanged(id, PermissionKeys.deleteNeedsApproval, val);
          }
        },
      ),
      if (deleteValue && id != 'tasks')
        _buildPermissionSwitch(
          context: context,
          id: id,
          key: PermissionKeys.deleteNeedsApproval,
          title: 'Delete Requires Approval',
          subtitle: 'Turn on if entry deletes should require admin approval',
          isNested: true,
        ),
    ]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  Widget _buildPermissionSwitch({
    required BuildContext context,
    required String id,
    required String key,
    required String title,
    required String subtitle,
    bool isNested = false,
    void Function(bool value)? onChangedOverride,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    Widget content = ValueListenableBuilder<bool>(
      valueListenable: Globals.internet,
      builder: (context, isOnline, _) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8.0),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: isNested
                            ? FontWeight.w600
                            : FontWeight.bold,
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
              GestureDetector(
                onTap: () {
                  if (!isOnline) {
                    Globals.checkInternetWithToast();
                  }
                },
                child: Switch.adaptive(
                  value: getPermission(id, key),
                  // Same toggle color as the rest of the app's switches
                  // (settings, invoices, leave config). While offline the
                  // switch is disabled and Material mutes it automatically.
                  activeTrackColor: colorScheme.tertiary,
                  onChanged: isOnline
                      ? (val) async {
                          if (onChangedOverride != null) {
                            onChangedOverride(val);
                          } else {
                            onPermissionChanged(id, key, val);
                          }
                          await onCommitChanges(id);
                        }
                      : null,
                ),
              ),
            ],
          ),
        );
      },
    );

    if (isNested) {
      return Container(
        margin: const EdgeInsets.only(left: 12),
        padding: const EdgeInsets.only(left: 20),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: colorScheme.outline.withValues(alpha: 0.8),
              width: 1.5,
            ),
          ),
        ),
        child: content,
      );
    }

    return content;
  }
}
