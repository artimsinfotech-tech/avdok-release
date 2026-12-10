class PermissionKeys {
  static const String managesApproval = 'manages_approval';
  static const String canView = 'can_view';
  static const String canViewAll = 'can_view_all';
  static const String canCreate = 'can_create';
  static const String createNeedsApproval = 'create_needs_approval';
  static const String canUpdate = 'can_update';
  static const String updateNeedsApproval = 'update_needs_approval';
  static const String canDelete = 'can_delete';
  static const String deleteNeedsApproval = 'delete_needs_approval';

  /// All keys for iteration or bulk handling.
  static const List<String> all = [
    managesApproval,
    canView,
    canViewAll,
    canCreate,
    createNeedsApproval,
    canUpdate,
    updateNeedsApproval,
    canDelete,
    deleteNeedsApproval,
  ];
}
