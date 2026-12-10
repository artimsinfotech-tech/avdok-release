import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import '../../database/sync_to_drift_and_subscribe.dart';
import '../../services/internet_checker_service.dart';
import '../toast/toast_service.dart';
import '../../services/globals.dart';

class PermissionRevokedDialog extends StatelessWidget {
  final VoidCallback onReload;

  const PermissionRevokedDialog({super.key, required this.onReload});

  /// Debounce guard: blocks re-shows for a short window after the dialog is
  /// dismissed. Stream-driven listeners (file manager, sidebar, sync) often
  /// re-emit shortly after a reload and would otherwise re-open the dialog.
  static DateTime? _lastClosedAt;
  static const Duration _debounce = Duration(milliseconds: 500);

  /// Active overlay entry — prevents stacking multiple dialogs on top of each
  /// other when multiple stream emissions arrive while the dialog is visible.
  static OverlayEntry? _activeEntry;
  static bool _refreshingPermissions = false;

  /// Shows the non-dismissible revocation dialog as an [OverlayEntry].
  ///
  /// Using an overlay (instead of `showDialog`) lets us remove the dialog
  /// directly — without walking the [Navigator] route stack — so other
  /// listeners that react to route changes (e.g. `app_sidebar.dart` which
  /// re-shows this dialog when the selected tab is revoked) can't sneak a
  /// second instance in between our pops.
  static void show(BuildContext context, {required VoidCallback onReload}) {
    // Block re-shows that arrive within the debounce window after a close.
    final closedAt = _lastClosedAt;
    if (closedAt != null && DateTime.now().difference(closedAt) < _debounce) {
      return;
    }

    // Admins change permissions — they should not see this dialog.
    final user = Globals.userDetails;
    if (user != null &&
        (user.admin == true ||
            user.adminAdvocate == true ||
            user.designationId == null)) {
      return;
    }

    // Do not stack another dialog while the full refresh is in progress.
    if (_activeEntry != null || _refreshingPermissions) return;

    final overlayState = Overlay.of(context, rootOverlay: true);
    OverlayEntry? entry;
    entry = OverlayEntry(
      builder: (ctx) => PermissionRevokedDialog(
        onReload: () {
          // Remove the overlay first — no route-stack side-effects.
          if (entry != null && entry!.mounted) {
            entry!.remove();
            entry = null;
          }
          // Arm the debounce guard BEFORE clearing the active-entry ref and
          // before the user callback, so any synchronous re-emission from
          // onReload() is blocked by the timestamp check.
          _lastClosedAt = DateTime.now();
          _activeEntry = null;
          onReload();
        },
      ),
    );
    _activeEntry = entry;
    overlayState.insert(entry!);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // Dim barrier (non-interactive — dialog is non-dismissible)
          Positioned.fill(
            child: Container(color: Colors.black.withValues(alpha: 0.5)),
          ),
          // Dialog centered on screen
          Center(
            child: Dialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              backgroundColor: colorScheme.surface,
              elevation: 0,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 400),
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: colorScheme.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: colorScheme.outline.withValues(alpha: 0.2),
                    width: 1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.1),
                      blurRadius: 20,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colorScheme.error.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.security_rounded,
                        color: colorScheme.error,
                        size: 32,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Permission Changed',
                      textAlign: TextAlign.center,
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Admin has changed your permission. Please reload the app to continue.',
                      textAlign: TextAlign.center,
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.7),
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () async {
                          // Initial sync clears the local cache. Never start it
                          // offline or while another sync is still writing.
                          if (_refreshingPermissions ||
                              SyncToDriftAndSubscribe.isSyncing) {
                            return;
                          }
                          _refreshingPermissions = true;
                          if (!await InternetCheckerService.hasInternetAccess()) {
                            _refreshingPermissions = false;
                            ToastService.show(
                              'Connect to the internet to reload permissions.',
                              type: ToastType.error,
                            );
                            return;
                          }
                          if (!context.mounted) {
                            _refreshingPermissions = false;
                            return;
                          }
                          // Close the file manager dialog (and any other
                          // Navigator-pushed dialogs) first.
                          final navigator = Navigator.of(
                            context,
                            rootNavigator: true,
                          );
                          while (navigator.canPop()) {
                            navigator.pop();
                          }
                          // For web/mac/windows, navigate to Dashboard
                          if (kIsWeb ||
                              defaultTargetPlatform == TargetPlatform.macOS ||
                              defaultTargetPlatform == TargetPlatform.windows) {
                            selectedTabId.value = 'dashboard';
                          }
                          try {
                            // Reset the current page and remove this overlay,
                            // then reuse the first-login full download + loader.
                            onReload();
                            // What this user may see changed, so the local
                            // copy must be rebuilt, never just kept.
                            await SyncToDriftAndSubscribe.syncAll(
                              initialSync: true,
                              forceFullDownload: true,
                            );
                          } finally {
                            _refreshingPermissions = false;
                          }
                        },
                        style:
                            ElevatedButton.styleFrom(
                              backgroundColor: colorScheme.primary,
                              foregroundColor: colorScheme.onPrimary,
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ).copyWith(
                              mouseCursor: WidgetStateProperty.all(
                                SystemMouseCursors.click,
                              ),
                            ),
                        child: Text(
                          'Reload App',
                          style: textTheme.titleMedium?.copyWith(
                            color: colorScheme.onPrimary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
