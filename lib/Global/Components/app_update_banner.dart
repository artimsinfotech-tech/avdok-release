import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/app_update/app_update_service.dart';

/// A floating card at the bottom centre of the window, shown when a newer
/// Avdok is available (web: a new deploy; macOS / Windows: a newer published
/// build). Looks like a toast but has no timer: it stays until the user
/// presses **Later** or the update action (**Refresh** on web, **Download**
/// on macOS, **Update** on Windows).
class AppUpdateBanner extends StatelessWidget {
  const AppUpdateBanner({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!AppUpdateService.isSupported) return child;
    final service = AppUpdateService.instance;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        ValueListenableBuilder<bool>(
          valueListenable: service.bannerVisible,
          builder: (context, visible, _) {
            return Positioned(
              left: 16,
              right: 16,
              bottom: 24 + MediaQuery.paddingOf(context).bottom,
              child: IgnorePointer(
                ignoring: !visible,
                child: AnimatedSlide(
                  offset: visible ? Offset.zero : const Offset(0, 1.6),
                  duration: const Duration(milliseconds: 320),
                  curve: visible ? Curves.easeOutBack : Curves.easeIn,
                  child: AnimatedOpacity(
                    opacity: visible ? 1 : 0,
                    duration: const Duration(milliseconds: 220),
                    child: const Center(child: _UpdateCard()),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _UpdateCard extends StatelessWidget {
  const _UpdateCard();

  @override
  Widget build(BuildContext context) {
    final service = AppUpdateService.instance;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return ValueListenableBuilder<AppUpdateStatus>(
      valueListenable: service.status,
      builder: (context, status, _) {
        final version = status.latest?.name ?? '';
        final downloading = status.phase == AppUpdatePhase.downloading;
        final installing = status.phase == AppUpdatePhase.installing;
        final busy = status.busy;
        final (title, subtitle) = _texts(status, version);

        return Material(
          color: Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 420),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: colorScheme.primary.withValues(alpha: 0.45),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      kIsWeb
                          ? Icons.auto_awesome_rounded
                          : Icons.system_update_alt_rounded,
                      color: colorScheme.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: status.phase == AppUpdatePhase.error
                        ? colorScheme.error
                        : colorScheme.onSurface.withValues(alpha: 0.65),
                  ),
                ),
                if (downloading || installing) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      // Indeterminate while the download is opened and checked.
                      value: installing ? null : status.progress,
                      minHeight: 5,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    TextButton(
                      onPressed: service.dismiss,
                      // While work is under way the card can only be hidden;
                      // it comes back when the update is ready.
                      child: Text(downloading || installing ? 'Hide' : 'Later'),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      onPressed: busy ? null : service.applyUpdate,
                      icon: Icon(_actionIcon(status), size: 18),
                      label: Text(
                        status.phase == AppUpdatePhase.error
                            ? 'Try again'
                            : service.actionLabel,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static (String, String) _texts(AppUpdateStatus status, String version) {
    final v = version.isEmpty ? '' : ' v$version';
    if (kIsWeb) {
      return (
        'A new version of Avdok is available',
        'Refresh to load$v. Save any open work first.',
      );
    }
    switch (status.phase) {
      case AppUpdatePhase.downloading:
        final p = status.progress;
        return (
          'Downloading Avdok$v…',
          p == null ? 'Starting download…' : '${(p * 100).round()}% downloaded',
        );
      case AppUpdatePhase.installing:
        return (
          'Installing Avdok$v…',
          'Getting the new version ready. Avdok keeps working meanwhile.',
        );
      case AppUpdatePhase.ready:
        return (
          'Avdok$v is ready',
          'Restart to finish updating, or choose Later: it is installed the '
              'next time you quit and open Avdok.',
        );
      case AppUpdatePhase.restarting:
        return ('Restarting Avdok…', 'Avdok$v opens in a moment.');
      case AppUpdatePhase.downloaded:
        return (
          'Avdok$v is ready to install',
          status.message ??
              'The installer was opened. Quit Avdok, then drag the new '
                  'version into Applications.',
        );
      case AppUpdatePhase.error:
        return ('Update to Avdok$v', status.message ?? 'Something went wrong.');
      default:
        return (
          'Avdok$v is available',
          defaultTargetPlatform == TargetPlatform.windows
              ? 'Update from the Microsoft Store.'
              : 'Download it: Avdok installs the new version in the '
                    'background.',
        );
    }
  }

  static IconData _actionIcon(AppUpdateStatus status) {
    if (kIsWeb) return Icons.refresh_rounded;
    if (defaultTargetPlatform == TargetPlatform.windows) {
      return Icons.storefront_rounded;
    }
    return switch (status.phase) {
      AppUpdatePhase.downloaded => Icons.open_in_new_rounded,
      AppUpdatePhase.ready ||
      AppUpdatePhase.restarting => Icons.restart_alt_rounded,
      _ => Icons.download_rounded,
    };
  }
}
