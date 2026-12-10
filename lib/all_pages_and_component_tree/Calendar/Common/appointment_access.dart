import 'dart:async';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:drift/drift.dart' hide Column;

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';

import '../../../../services/globals.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../database/database.dart';
import '../../../../Global/Components/confirmation_dialog.dart';

class AppointmentAccess extends StatefulWidget {
  final VoidCallback? onSave;
  final String? appointmentId;

  const AppointmentAccess({super.key, this.onSave, this.appointmentId});

  @override
  State<AppointmentAccess> createState() => AppointmentAccessState();
}

/// Public state class to expose canPop() method
class AppointmentAccessState extends State<AppointmentAccess> {
  final _formKey = GlobalKey<FormState>();

  // Users
  List<AppUser> _availableUsers = [];
  bool _loadingUsers = false;

  // Access entries
  final List<Map<String, dynamic>> _accessEntries = [];

  // Track expanded state for each card
  final Map<String, bool> _expandedCards = {};

  // Permission toggles per entry
  final Map<String, bool> _createPermissions = {};
  final Map<String, bool> _updatePermissions = {};
  final Map<String, bool> _deletePermissions = {};

  // Track existing database IDs for updates
  final Map<String, String> _databaseIds = {};

  // Track original state for change detection
  final List<Map<String, dynamic>> _originalEntries = [];
  final Map<String, bool> _originalCreatePermissions = {};
  final Map<String, bool> _originalUpdatePermissions = {};
  final Map<String, bool> _originalDeletePermissions = {};
  final Map<String, String> _originalDatabaseIds = {};

  bool _isSaving = false;

  /// Public method to check if the form can be popped
  Future<bool> canPop() async {
    if (!_checkHasChanges()) {
      return true;
    }

    if (!mounted) return true;

    // Show discard confirmation using the static show method
    final shouldDiscard = await ConfirmationDialog.show(
      context: context,
      title: 'Discard Changes?',
      message:
          'Are you sure you want to discard this appointment access form? All entered data will be lost.',
      confirmText: 'Discard',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {}, // Required but dialog pops itself
    );

    return shouldDiscard == true;
  }

  @override
  void initState() {
    super.initState();
    _loadExistingAccess();
    _loadUsers();
  }

  Future<void> _loadExistingAccess() async {
    if (widget.appointmentId == null) return;

    try {
      final db = AppDatabase.instance;
      final ownerId = Globals.userDetails?.id;

      if (ownerId != null && widget.appointmentId != null) {
        final existingAccess =
            await (db.select(db.appointmentAccess)..where(
                  (t) => t.ownerId.equals(ownerId) & t.rowDeleted.equals(false),
                ))
                .get();

        if (mounted && existingAccess.isNotEmpty) {
          setState(() {
            for (final access in existingAccess) {
              final entryId =
                  '${DateTime.now().millisecondsSinceEpoch}_${access.id}';

              _accessEntries.add({
                'id': entryId,
                'userId': access.accessGivenTo,
              });

              _createPermissions[entryId] = access.create;
              _updatePermissions[entryId] = access.update;
              _deletePermissions[entryId] = access.delete;
              _expandedCards[entryId] = false;
              _databaseIds[entryId] = access.id;

              // Store original state
              _originalEntries.add({
                'id': entryId,
                'userId': access.accessGivenTo,
              });
              _originalCreatePermissions[entryId] = access.create;
              _originalUpdatePermissions[entryId] = access.update;
              _originalDeletePermissions[entryId] = access.delete;
              _originalDatabaseIds[entryId] = access.id;
            }
          });
        }
      }
    } catch (e) {
      debugPrint('Error loading existing access: $e');
    }
  }

  Future<void> _loadUsers() async {
    setState(() => _loadingUsers = true);
    try {
      final db = AppDatabase.instance;
      final firmId = Globals.firmDetails?.id;
      final currentUserId = Globals.userDetails?.id;
      if (firmId != null) {
        final users =
            await (db.select(db.appUsers)
                  ..where(
                    (t) =>
                        t.firmId.equals(firmId) &
                        t.terminated.equals(false) &
                        t.rowDeleted.equals(false) &
                        t.isUser.equals(true),
                  )
                  ..orderBy([(t) => OrderingTerm(expression: t.name)]))
                .get();
        if (mounted) {
          // Filter out the logged-in user
          setState(
            () => _availableUsers = users
                .where((u) => u.id != currentUserId)
                .toList(),
          );
        }
      }
    } catch (e) {
      debugPrint('Error loading users: $e');
    } finally {
      if (mounted) {
        setState(() => _loadingUsers = false);
      }
    }
  }

  @override
  void dispose() {
    // Dispose any controllers if added later
    super.dispose();
  }

  bool _checkHasChanges() {
    // Check if number of entries changed
    if (_accessEntries.length != _originalEntries.length) {
      return true;
    }

    // Check if any entry was added or removed
    final originalIds = _originalEntries
        .map((e) => e['userId'] as String?)
        .toSet();
    final currentIds = _accessEntries
        .map((e) => e['userId'] as String?)
        .toSet();
    if (originalIds.difference(currentIds).isNotEmpty ||
        currentIds.difference(originalIds).isNotEmpty) {
      return true;
    }

    // Check if any permissions changed
    for (final entry in _accessEntries) {
      final entryId = entry['id'] as String;
      if (_createPermissions[entryId] != _originalCreatePermissions[entryId]) {
        return true;
      }
      if (_updatePermissions[entryId] != _originalUpdatePermissions[entryId]) {
        return true;
      }
      if (_deletePermissions[entryId] != _originalDeletePermissions[entryId]) {
        return true;
      }
    }

    return false;
  }

  void _addAccessEntry() {
    setState(() {
      final entryId = DateTime.now().millisecondsSinceEpoch.toString();
      _accessEntries.add({'id': entryId, 'userId': null});
      _createPermissions[entryId] = true;
      _updatePermissions[entryId] = true;
      _deletePermissions[entryId] = true;
      _expandedCards[entryId] = true; // Auto-expand new cards
    });
  }

  void _updateAccessEntry(String id, String userId) {
    setState(() {
      final index = _accessEntries.indexWhere((entry) => entry['id'] == id);
      if (index != -1) {
        _accessEntries[index]['userId'] = userId;
      }
    });
  }

  void _removeAccessEntry(String id) {
    setState(() {
      _accessEntries.removeWhere((entry) => entry['id'] == id);
      _createPermissions.remove(id);
      _updatePermissions.remove(id);
      _deletePermissions.remove(id);
      _expandedCards.remove(id);
      _databaseIds.remove(id);
    });
  }

  Future<void> _confirmRemoveEntry(
    BuildContext context,
    String entryId,
    String? userId,
  ) async {
    // Only show confirmation if user is selected
    if (userId != null) {
      final confirmed = await ConfirmationDialog.show(
        context: context,
        title: 'Remove User Access?',
        message:
            'Are you sure you want to remove this user\'s access? This action cannot be undone.',
        confirmText: 'Remove',
        isDestructive: true,
        icon: Icons.delete_outline_rounded,
        onConfirm: () {},
      );

      if (confirmed == true && mounted) {
        _removeAccessEntry(entryId);
      }
    } else {
      // If no user selected, just remove without confirmation
      _removeAccessEntry(entryId);
    }
  }

  bool _canAddEntry() {
    // Always allow adding new entries
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isCompact = AppBreakpoints.isCompact(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;

        if (!_checkHasChanges()) {
          Navigator.pop(context);
          return;
        }

        ConfirmationDialog.show(
          context: context,
          title: 'Discard Changes?',
          message:
              'Are you sure you want to discard this appointment access form? All entered data will be lost.',
          confirmText: 'Discard',
          isDestructive: true,
          icon: Icons.delete_outline_rounded,
          onConfirm: () => Navigator.pop(context),
        );
      },
      child: SafeArea(
        bottom: true,
        child: Container(
          width: isCompact ? double.infinity : 500,
          constraints: BoxConstraints(
            maxWidth: isCompact ? double.infinity : 500,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: isCompact
                ? const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    topRight: Radius.circular(12),
                  )
                : const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    bottomLeft: Radius.circular(12),
                  ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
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
                            Icons.security_rounded,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Manage Appointment Access',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    IconButton(
                      onPressed: () {
                        if (!_checkHasChanges()) {
                          Navigator.pop(context);
                          return;
                        }

                        ConfirmationDialog.show(
                          context: context,
                          title: 'Discard Changes?',
                          message:
                              'Are you sure you want to discard this appointment access form? All entered data will be lost.',
                          confirmText: 'Discard',
                          isDestructive: true,
                          icon: Icons.delete_outline_rounded,
                          onConfirm: () => Navigator.pop(context),
                        );
                      },
                      icon: const Icon(Icons.close_rounded),
                      style: IconButton.styleFrom(
                        hoverColor: colorScheme.error.withValues(alpha: 0.1),
                      ),
                    ),
                  ],
                ),
              ),

              // Scrollable body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Dynamic Access Entry Cards
                        ..._accessEntries.asMap().entries.map((entry) {
                          return _buildAccessEntryCard(
                            context: context,
                            accessEntry: entry.value,
                            index: entry.key,
                          );
                        }),

                        // Add New Button
                        if (_canAddEntry())
                          Container(
                            margin: const EdgeInsets.only(top: 16),
                            child: ElevatedButton.icon(
                              onPressed: _addAccessEntry,
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('Add New User Access'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: colorScheme.primary,
                                foregroundColor: colorScheme.onPrimary,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 24,
                                  vertical: 16,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          ),

                        const SizedBox(height: 24),

                        // Empty State
                        if (_accessEntries.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(32),
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerHighest
                                  .withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: colorScheme.outline.withValues(
                                  alpha: 0.3,
                                ),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.person_off_rounded,
                                  size: 48,
                                  color: colorScheme.outline.withValues(
                                    alpha: 0.5,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'No users added yet',
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.6,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Click "Add New User Access" to grant access',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.4,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),

              // Footer
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: (_isSaving || !_checkHasChanges())
                        ? null
                        : _handleSave,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colorScheme.primary,
                      foregroundColor: colorScheme.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: 0,
                    ),
                    child: _isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : const Text(
                            'Save Access Permissions',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAccessEntryCard({
    required BuildContext context,
    required Map<String, dynamic> accessEntry,
    required int index,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final entryId = accessEntry['id'] as String;

    // Find the user details
    final userId = accessEntry['userId'] as String?;
    final user = userId != null
        ? _availableUsers.firstWhere(
            (u) => u.id == userId,
            orElse: () => AppUser(
              id: '',
              createdAt: DateTime.now(),
              name: 'Unknown User',
              email: '',
              hasEnrolementNo: false,
              firmId: '',
              terminated: false,
              adminAdvocate: false,
              firmCreated: false,
              userDetailsCreated: false,
              employeeFirstLogin: false,
              emailVerifiedForEmp: false,
              rowDeleted: false,
            ),
          )
        : null;

    final isTerminated = user?.terminated == true;

    Widget cardBody = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Card Header
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.person_rounded,
                  color: colorScheme.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'User Access #${index + 1}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    if (user != null)
                      Row(
                        children: [
                          Text(
                            user.name ?? 'Unknown User',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                          if (isTerminated) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.error.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: colorScheme.error.withValues(
                                    alpha: 0.3,
                                  ),
                                ),
                              ),
                              child: Text(
                                'TERMINATED',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colorScheme.error,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                  ],
                ),
              ),
              // Placeholder for delete button alignment
              const SizedBox(width: 40),
            ],
          ),
        ),

        Divider(color: colorScheme.outline.withValues(alpha: 0.8), height: 1),

        // Card Body
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // User Dropdown
              if (_loadingUsers)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(),
                  ),
                )
              else
                CustomDropdown<String>(
                  title: 'Select User',
                  value: userId,
                  hintText: 'Select a user',
                  isRequired: false,
                  showSearch: true,
                  searchHintText: 'Search users...',
                  fillColor: colorScheme.outline.withValues(alpha: 0.5),
                  menuMaxHeight: 400,
                  readOnly: isTerminated,
                  items: _availableUsers
                      .map((u) {
                        // Filter out users already added (except current entry)
                        if (_accessEntries.any(
                          (entry) =>
                              entry['id'] != entryId && entry['userId'] == u.id,
                        )) {
                          return null;
                        }
                        return DropdownMenuItem<String>(
                          value: u.id,
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 14,
                                backgroundColor: colorScheme.primaryContainer,
                                child: Text(
                                  _getInitials(u.name ?? 'User'),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colorScheme.onPrimaryContainer,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  u.name ?? 'Unknown',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w500,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        );
                      })
                      .whereType<DropdownMenuItem<String>>()
                      .toList(),
                  onChanged: isTerminated
                      ? null
                      : (val) {
                          if (val != null) {
                            _updateAccessEntry(entryId, val);
                          }
                        },
                ),

              const SizedBox(height: 20),

              // Permission Toggles
              Text(
                'Permissions',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 12),
              _buildPermissionToggle(
                context: context,
                label: 'Create',
                icon: Icons.add_circle_outline_rounded,
                value: _createPermissions[entryId] ?? true,
                onChanged: isTerminated
                    ? null
                    : (val) {
                        setState(() {
                          _createPermissions[entryId] = val;
                        });
                      },
              ),
              const SizedBox(height: 12),
              _buildPermissionToggle(
                context: context,
                label: 'Update',
                icon: Icons.edit_note_rounded,
                value: _updatePermissions[entryId] ?? true,
                onChanged: isTerminated
                    ? null
                    : (val) {
                        setState(() {
                          _updatePermissions[entryId] = val;
                        });
                      },
              ),
              const SizedBox(height: 12),
              _buildPermissionToggle(
                context: context,
                label: 'Delete',
                icon: Icons.delete_outline_rounded,
                value: _deletePermissions[entryId] ?? true,
                onChanged: isTerminated
                    ? null
                    : (val) {
                        setState(() {
                          _deletePermissions[entryId] = val;
                        });
                      },
              ),

              // Add New Button (below permissions)
              const SizedBox(height: 20),
            ],
          ),
        ),
      ],
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Stack(
        children: [
          if (isTerminated)
            Opacity(opacity: 0.5, child: cardBody)
          else
            cardBody,
          // Remove button – always enabled and at full opacity
          Positioned(
            top: 12,
            right: 12,
            child: IconButton(
              onPressed: () => _confirmRemoveEntry(context, entryId, userId),
              icon: Icon(
                Icons.delete_outline_rounded,
                color: colorScheme.error,
                size: 20,
              ),
              tooltip: 'Remove access',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionToggle({
    required BuildContext context,
    required String label,
    required IconData icon,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            Icon(
              icon,
              size: 20,
              color: value ? colorScheme.primary : colorScheme.outline,
            ),
            const SizedBox(width: 12),
            Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
                color: colorScheme.onSurface,
              ),
            ),
          ],
        ),
        Switch(
          value: value,
          onChanged: onChanged,
          activeThumbColor: colorScheme.primary,
        ),
      ],
    );
  }

  String _getInitials(String name) {
    final parts = name.trim().split(' ');
    if (parts.isEmpty) return 'U';
    if (parts.length == 1) return parts[0][0].toUpperCase();
    return '${parts[0][0]}${parts[parts.length - 1][0]}'.toUpperCase();
  }

  Future<void> _handleSave() async {
    // Check internet connectivity
    if (!Globals.checkInternetWithToast()) return;

    // Validate that all entries have a user selected (if any entries exist)
    for (final entry in _accessEntries) {
      if (entry['userId'] == null || entry['userId'].toString().isEmpty) {
        ToastService.show(
          'Please select a user for all access entries',
          type: ToastType.error,
        );
        return;
      }
    }

    setState(() => _isSaving = true);

    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) {
        throw Exception('Firm ID not found');
      }

      final ownerId = Globals.userDetails?.id;
      if (ownerId == null) {
        throw Exception('User ID not found');
      }

      // Prepare sync operations for batch upsert
      final List<SyncOp> ops = [];

      // First, mark existing records as deleted if they're not in the current list
      final originalDbIds = _originalDatabaseIds.values.toSet();
      final currentDbIds = _databaseIds.values.toSet();
      final removedDbIds = originalDbIds.difference(currentDbIds);

      // Add delete operations for removed entries
      for (final removedId in removedDbIds) {
        ops.add(
          SyncOp(
            tableName: 'appointment_access',
            type: SyncType.update,
            description: 'Removed appointment access',
            data: {'id': removedId, 'row_deleted': true},
          ),
        );
      }

      // Delete removed entries from local Drift database
      if (removedDbIds.isNotEmpty) {
        final db = AppDatabase.instance;
        await db.transaction(() async {
          for (final removedId in removedDbIds) {
            await (db.delete(
              db.appointmentAccess,
            )..where((t) => t.id.equals(removedId))).go();
          }
        });
      }

      for (final entry in _accessEntries) {
        final dbId = _databaseIds[entry['id']];
        final entryId = dbId ?? const Uuid().v4();
        final accessGivenTo = entry['userId'] as String;

        ops.add(
          SyncOp(
            tableName: 'appointment_access',
            type: dbId != null ? SyncType.update : SyncType.insert,
            description: dbId != null
                ? 'Updated appointment access'
                : 'Created appointment access',
            data: {
              'id': entryId,
              'owner_id': ownerId,
              'access_given_to': accessGivenTo,
              'create': _createPermissions[entry['id']] ?? false,
              'update': _updatePermissions[entry['id']] ?? false,
              'delete': _deletePermissions[entry['id']] ?? false,
              'row_deleted': false,
            },
          ),
        );
      }

      if (!mounted) return;

      // Sync to both local Drift and Supabase
      await LocalToCloud.syncData(
        context: context,
        ops: ops,
        onPop: () {
          ToastService.show(
            'Access permissions saved successfully',
            type: ToastType.success,
          );

          widget.onSave?.call();

          // Close the drawer/dialog if still open
          if (mounted && Navigator.canPop(context)) {
            Navigator.pop(context);
          }
        },
      );
    } catch (e) {
      if (!mounted) return;
      debugPrint('Error saving appointment access: $e');
      ToastService.show(
        'Failed to save access permissions: $e',
        type: ToastType.error,
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }
}
