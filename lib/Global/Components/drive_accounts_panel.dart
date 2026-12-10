import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:avdok/services/globals.dart';
import 'package:avdok/Global/widgets/file_viewer.dart'
    show storageImageProvider;
import 'package:avdok/services/google_drive_service.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/Global/Components/confirmation_dialog.dart';
import 'package:avdok/Global/Components/google_drive_waiting_dialog.dart';
import 'package:avdok/all_pages_and_component_tree/File_Manager/Common/drive_permission.dart';
import 'package:avdok/all_pages_and_component_tree/File_Manager/Phone/drive_file_manager_phone.dart';

/// Lists the firm's connected Google Drive accounts.
/// Tapping an account opens [DriveFileManagerPhone]; admins can connect a
/// new account or disconnect existing ones. Mirrors the `drive_connections`
/// RLS policies: only firm admins manage connections.
class DriveAccountsPanel extends StatefulWidget {
  const DriveAccountsPanel({
    super.key,
    this.padding = const EdgeInsets.fromLTRB(20, 10, 20, 12),
  });

  /// Padding around the panel content, so it can adapt to its host
  /// (bottom bar vs. a settings card).
  final EdgeInsetsGeometry padding;

  @override
  State<DriveAccountsPanel> createState() => _DriveAccountsPanelState();
}

class _DriveAccountsPanelState extends State<DriveAccountsPanel>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  late List<DriveAccount> _accounts;
  bool _loading = false;
  bool _connecting = false;

  /// Refetches the firm's rows when the app returns to the foreground: the
  /// realtime socket is frequently dead after backgrounding, and Supabase
  /// never replays events missed while it was down (e.g. a permission
  /// granted on another device would never arrive on its own).
  AppLifecycleListener? _lifecycleListener;

  bool get _isAdmin =>
      Globals.userDetails?.admin == true ||
      Globals.userDetails?.adminAdvocate == true;

  @override
  void initState() {
    super.initState();
    // Feature switched off this release: render nothing and skip every
    // side-effect (fetch, listeners, fast quota cadence).
    if (!GoogleDriveService.featureEnabled) {
      _accounts = const <DriveAccount>[];
      return;
    }
    _accounts = List.of(GoogleDriveService.instance.accounts);
    // Spinner only while there is nothing to render; an already-loaded list
    // draws immediately and the fresh fetch lands underneath it.
    _loading = GoogleDriveService.instance.accounts.isEmpty;
    GoogleDriveService.instance.accountsRevision.addListener(_syncFromService);
    GoogleDriveService.instance.setDriveUiActive(true);
    // Every mount re-reads the firm's rows from Supabase — there is no
    // "loaded once" memo. Realtime normally carries permission and
    // connection changes live, but events missed while offline are never
    // replayed, so a fresh fetch on entry is what keeps the permission
    // gate honest.
    unawaited(_load());
    _lifecycleListener = AppLifecycleListener(onResume: _load);
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    GoogleDriveService.instance.accountsRevision.removeListener(
      _syncFromService,
    );
    GoogleDriveService.instance.setDriveUiActive(false);
    super.dispose();
  }

  /// Live updates when any firm member connects/disconnects an account or
  /// a quota snapshot refreshes (Supabase realtime).
  void _syncFromService() {
    if (!mounted) return;
    setState(() => _accounts = List.of(GoogleDriveService.instance.accounts));
  }

  Future<void> _load() async {
    await GoogleDriveService.instance.loadSavedAccounts();
    if (!mounted) return;
    setState(() {
      _accounts = List.of(GoogleDriveService.instance.accounts);
      _loading = false;
    });
    // Pull fresh storage numbers silently; failures keep the last snapshot.
    for (final acc in List.of(_accounts)) {
      unawaited(_refreshQuota(acc));
    }
  }

  Future<void> _refreshQuota(DriveAccount acc) async {
    try {
      await GoogleDriveService.instance.refreshQuota(acc);
      if (!mounted) return;
      setState(() => _accounts = List.of(GoogleDriveService.instance.accounts));
    } catch (_) {
      // Needs interactive re-auth — keep the persisted snapshot.
    }
  }

  Future<void> _connect() async {
    if (!_isAdmin) {
      ToastService.show(
        'Only firm admins can connect Google Drive accounts',
        type: ToastType.error,
      );
      return;
    }
    if (_connecting) return;
    setState(() => _connecting = true);

    // Blocking "waiting for Google" dialog; popped once the flow settles.
    var dialogOpen = true;
    unawaited(
      GoogleDriveWaitingDialog.show(context).then((_) => dialogOpen = false),
    );

    try {
      final acc = await GoogleDriveService.instance.connectAccount();
      if (!mounted) return;
      if (dialogOpen) Navigator.of(context, rootNavigator: true).pop();
      setState(() {
        _accounts = List.of(GoogleDriveService.instance.accounts);
        _connecting = false;
      });
      ToastService.show('Google Drive connected');

      if (_isAdmin) {
        final result = await showDrivePermissionsDialog(
          context,
          initialPermissions: acc.permissions,
          accountEmail: acc.email,
          isDismissible: false,
        );
        if (result != null && mounted) {
          try {
            await GoogleDriveService.instance.updateAccountPermissions(
              acc.email,
              result.permissions,
            );
            if (mounted) {
              setState(
                () => _accounts = List.of(GoogleDriveService.instance.accounts),
              );
              ToastService.show('Drive permissions updated');
            }
          } on DriveException catch (e) {
            if (mounted) ToastService.show(e.message, type: ToastType.error);
          }
        }
      }
    } on DriveException catch (e) {
      if (!mounted) return;
      if (dialogOpen) Navigator.of(context, rootNavigator: true).pop();
      setState(() => _connecting = false);
      if (!e.cancelled) ToastService.show(e.message, type: ToastType.error);
    } catch (_) {
      if (!mounted) return;
      if (dialogOpen) Navigator.of(context, rootNavigator: true).pop();
      setState(() => _connecting = false);
      ToastService.show(
        'Could not connect Google Drive',
        type: ToastType.error,
      );
    }
  }

  Future<void> _disconnect(DriveAccount acc) async {
    if (!_isAdmin) {
      ToastService.show(
        'Only firm admins can disconnect Google Drive accounts',
        type: ToastType.error,
      );
      return;
    }
    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Disconnect Google Drive',
      message: '${acc.email} will be disconnected from Avdok.',
      confirmText: 'Disconnect',
      isDestructive: true,
      icon: Icons.link_off_rounded,
      onConfirm: () {},
    );
    if (confirmed != true || !mounted) return;
    await GoogleDriveService.instance.removeAccount(acc.email);
    if (!mounted) return;
    setState(() => _accounts = List.of(GoogleDriveService.instance.accounts));
    ToastService.show('${acc.email} disconnected');
  }

  Future<void> _showPermissions(DriveAccount acc) async {
    if (!_isAdmin) return;
    final result = await showDrivePermissionsDialog(
      context,
      initialPermissions: acc.permissions,
      accountEmail: acc.email,
    );
    if (result == null || !mounted) return;
    try {
      await GoogleDriveService.instance.updateAccountPermissions(
        acc.email,
        result.permissions,
      );
      if (!mounted) return;
      setState(() => _accounts = List.of(GoogleDriveService.instance.accounts));
      ToastService.show('Drive permissions updated');
    } on DriveException catch (e) {
      if (!mounted) return;
      ToastService.show(e.message, type: ToastType.error);
    }
  }

  void _openAccount(DriveAccount acc) {
    // Non-admins can only open accounts they hold a permission entry on —
    // a blank permission list grants no access to that account.
    if (!_isAdmin &&
        acc.permissionForAny(GoogleDriveService.currentUserIdentities) ==
            null) {
      ToastService.show(
        "You don't have access to this Drive",
        type: ToastType.error,
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            DriveFileManagerPhone(email: acc.email, displayName: acc.name),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    // Users without any Drive permission (blank permission lists included)
    // never see the Drive section at all. The feature is additionally
    // switched off this release (see [GoogleDriveService.featureEnabled]).
    if (!GoogleDriveService.featureEnabled ||
        !GoogleDriveService.instance.hasDriveAccess) {
      return const SizedBox.shrink();
    }

    // Non-admins only see the accounts they were explicitly granted access
    // to; admins manage every connection.
    final accounts = _isAdmin
        ? _accounts
        : _accounts
              .where(
                (a) =>
                    a.permissionForAny(
                      GoogleDriveService.currentUserIdentities,
                    ) !=
                    null,
              )
              .toList();

    if (_loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Center(
          child: SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary),
          ),
        ),
      );
    }

    return Padding(
      padding: widget.padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Image.asset(
                'assets/google_drive_logo.png',
                width: 16,
                height: 16,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'GOOGLE DRIVE',
                  style: textTheme.labelMedium?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.45),
                    fontWeight: FontWeight.w600,
                    fontSize: 11,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (accounts.isEmpty)
            _isAdmin
                ? ElevatedButton.icon(
                    onPressed: _connecting ? null : _connect,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: _connecting
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.add_to_drive, size: 16),
                    label: Text(
                      _connecting ? 'Connecting...' : 'Connect Google Drive',
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.onPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                : Text(
                    'No Drive connected yet. Ask a firm admin to connect '
                    'Google Drive.',
                    style: textTheme.bodySmall?.copyWith(
                      fontSize: 10.5,
                      color: cs.onSurface.withValues(alpha: 0.4),
                    ),
                  )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView.separated(
                shrinkWrap: true,
                physics: const ClampingScrollPhysics(),
                itemCount: accounts.length + (_isAdmin ? 1 : 0),
                separatorBuilder: (_, _) => const SizedBox(height: 6),
                itemBuilder: (context, index) {
                  if (index == accounts.length) {
                    return OutlinedButton.icon(
                      onPressed: _connecting ? null : _connect,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: cs.primary,
                        side: BorderSide(color: cs.primary),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      icon: const Icon(Icons.add_to_drive, size: 16),
                      label: Text(
                        _connecting ? 'Connecting...' : 'Add another account',
                        style: textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    );
                  }
                  return _accountTile(cs, textTheme, accounts[index]);
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _accountTile(ColorScheme cs, TextTheme textTheme, DriveAccount acc) {
    return Container(
      decoration: BoxDecoration(
        color: cs.tertiary.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.25)),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _openAccount(acc),
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: cs.primary.withValues(alpha: 0.15),
                  backgroundImage:
                      acc.photoUrl != null && acc.photoUrl!.isNotEmpty
                      ? storageImageProvider(acc.photoUrl!)
                      : null,
                  child: acc.photoUrl == null || acc.photoUrl!.isEmpty
                      ? Text(
                          acc.name.isNotEmpty
                              ? acc.name[0].toUpperCase()
                              : (acc.email.isNotEmpty
                                    ? acc.email[0].toUpperCase()
                                    : '?'),
                          style: textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: cs.primary,
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        acc.name.isNotEmpty ? acc.name : acc.email,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        acc.email,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.45),
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_isAdmin) ...[
                  IconButton(
                    onPressed: () => unawaited(_showPermissions(acc)),
                    icon: Icon(
                      Icons.admin_panel_settings_outlined,
                      size: 16,
                      color: cs.primary.withValues(alpha: 0.8),
                    ),
                    tooltip: 'Permissions',
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    padding: EdgeInsets.zero,
                  ),
                  IconButton(
                    onPressed: () => unawaited(_disconnect(acc)),
                    icon: Icon(
                      Icons.link_off_rounded,
                      size: 16,
                      color: Colors.red.withValues(alpha: 0.7),
                    ),
                    tooltip: 'Disconnect',
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    padding: EdgeInsets.zero,
                  ),
                ],
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: cs.onSurface.withValues(alpha: 0.4),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
