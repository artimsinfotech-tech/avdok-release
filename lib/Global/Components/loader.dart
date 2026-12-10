import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../../services/globals.dart';
import '../../services/internet_checker_service.dart';
import '../toast/toast_service.dart';

class Loader extends StatefulWidget {
  const Loader({super.key, required this.onRetry});

  final Future<void> Function() onRetry;

  @override
  State<Loader> createState() => _LoaderState();
}

class _LoaderState extends State<Loader> {
  late Timer _timer;
  int _lastBytes = 0;
  DateTime _lastSampleTime = DateTime.now();
  double _smoothedSpeed = 0; // bytes per second, EMA-smoothed
  double _lastRenderedFraction = 0;
  DateTime? _activeAttempt;
  bool _checkingConnection = false;

  Future<void> _retry() async {
    if (_checkingConnection) return;
    setState(() => _checkingConnection = true);
    final online = await InternetCheckerService.hasInternetAccess();
    if (!mounted) return;
    setState(() => _checkingConnection = false);
    if (!online) {
      ToastService.show(
        'No internet connection. Please reconnect and try again.',
        type: ToastType.error,
      );
      return;
    }
    await widget.onRetry();
  }

  @override
  void initState() {
    super.initState();
    _lastSampleTime = DateTime.now();
    // Tick 10×/sec so elapsed time, speed, and ETA update smoothly.
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  String _formatEta(Duration d) {
    if (d.isNegative || d.inSeconds < 1) return 'Almost done';
    if (d.inMinutes < 1) return '${d.inSeconds}s left';
    if (d.inHours < 1) return '${d.inMinutes} min left';
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    return '${h}h ${m}m left';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return ValueListenableBuilder<String?>(
      valueListenable: syncDownloadError,
      builder: (context, error, _) => ValueListenableBuilder<SyncProgress>(
        valueListenable: syncProgress,
        builder: (context, progress, _) {
          final now = DateTime.now();
          if (_activeAttempt != progress.startedAt) {
            _activeAttempt = progress.startedAt;
            _lastBytes = 0;
            _lastSampleTime = now;
            _smoothedSpeed = 0;
            _lastRenderedFraction = 0;
          }
          final percent = progress.percent;
          final fraction = progress.fraction;
          final bytes = progress.bytes;

          // Compute smoothed download speed (EMA, sampled roughly every 150ms)
          final dt = now.difference(_lastSampleTime).inMilliseconds / 1000.0;
          if (dt >= 0.15) {
            final deltaBytes = bytes - _lastBytes;
            final instantSpeed = deltaBytes / dt;
            // Exponential moving average — smooth out bursts
            const alpha = 0.35;
            _smoothedSpeed = _smoothedSpeed == 0 && instantSpeed > 0
                ? instantSpeed
                : _smoothedSpeed * (1 - alpha) + instantSpeed * alpha;
            _lastBytes = bytes;
            _lastSampleTime = now;
          }
          final speedBps = _smoothedSpeed; // bytes per second

          // ETA — computed two ways; we keep the larger (more conservative).
          // 1) Speed-based:   remaining_bytes ÷ speed
          // 2) Elapsed-based: elapsed × (1 - fraction) ÷ fraction
          final elapsed = progress.startedAt.millisecondsSinceEpoch > 0
              ? now.difference(progress.startedAt)
              : Duration.zero;
          Duration eta = Duration.zero;
          if (fraction > 0.01 && fraction < 1) {
            int etaSecs = 0;
            if (speedBps > 10) {
              final remainingBytes = bytes * (1 - fraction) / fraction;
              etaSecs = (remainingBytes / speedBps).round();
            }
            final elapsedBased = (elapsed.inSeconds * (1 - fraction) / fraction)
                .round();
            if (elapsedBased > etaSecs) etaSecs = elapsedBased;
            if (etaSecs > 0) eta = Duration(seconds: etaSecs);
          }

          final muted = colorScheme.onSurface.withValues(alpha: 0.5);

          Widget statChip({
            required IconData icon,
            required String label,
            Color? color,
          }) {
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: color ?? muted),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: color ?? muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            );
          }

          return Material(
            type: MaterialType.transparency,
            child: Container(
              width: double.infinity,
              height: double.infinity,
              color: theme.scaffoldBackgroundColor,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Animated download icon
                        Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: colorScheme.tertiary.withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.cloud_download_rounded,
                            size: 36,
                            color: colorScheme.tertiary,
                          ),
                        ),
                        const SizedBox(height: 24),

                        // Title
                        Text(
                          error == null
                              ? 'Preparing your files...'
                              : 'Download interrupted',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 4),

                        // Subtitle
                        Text(
                          error ??
                              'Please wait, this depends on your internet speed',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                          textAlign: TextAlign.center,
                        ),
                        if (error != null) ...[
                          const SizedBox(height: 20),
                          ElevatedButton.icon(
                            onPressed: _checkingConnection ? null : _retry,
                            icon: _checkingConnection
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.refresh_rounded),
                            label: Text(
                              _checkingConnection
                                  ? 'Checking connection...'
                                  : 'Redownload',
                            ),
                          ),
                        ],
                        const SizedBox(height: 28),

                        // Progress bar (fills left-to-right, smoothly animated)
                        TweenAnimationBuilder<double>(
                          tween: Tween<double>(
                            begin: _lastRenderedFraction,
                            end: fraction.clamp(0.0, 1.0),
                          ),
                          duration: const Duration(milliseconds: 400),
                          curve: Curves.easeOut,
                          builder: (context, v, _) {
                            _lastRenderedFraction = v;
                            return ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: Container(
                                height: 8,
                                width: double.infinity,
                                color: colorScheme.outline.withValues(
                                  alpha: 0.5,
                                ),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: FractionallySizedBox(
                                    widthFactor: v.clamp(0.0, 1.0),
                                    child: Container(
                                      color: colorScheme.tertiary,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 14),

                        // Stats row 1: percentage + downloaded size + speed + ETA
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            statChip(
                              icon: Icons.pie_chart_rounded,
                              label: '$percent%',
                              color: colorScheme.tertiary,
                            ),
                            // Only render "X / Y" once a real byte target exists
                            // (measured on a previous sync). On the first-ever
                            // sync there is no Y, so show just what's come down
                            // instead of comparing against a made-up total.
                            statChip(
                              icon: Icons.download_done_rounded,
                              label: progress.hasTotal
                                  ? '${SyncProgress.formatBytes(bytes)} / ${SyncProgress.formatBytes(progress.total)}'
                                  : SyncProgress.formatBytes(bytes),
                            ),
                            if (speedBps > 0)
                              statChip(
                                icon: Icons.speed_rounded,
                                label:
                                    '${SyncProgress.formatBytes(speedBps.round())}/s',
                              ),
                            if (eta.inSeconds > 0)
                              statChip(
                                icon: Icons.schedule_rounded,
                                label: _formatEta(eta),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
