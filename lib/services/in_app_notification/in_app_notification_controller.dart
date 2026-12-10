import 'dart:developer';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../notification_settings_service.dart';
import '../notification_sound_service.dart';

/// One live notification card shown by the in-app notification host.
@immutable
class InAppNotificationItem {
  final String id;
  final String title;
  final String body;
  final Map<String, dynamic> raw;

  const InAppNotificationItem({
    required this.id,
    required this.title,
    required this.body,
    required this.raw,
  });

  factory InAppNotificationItem.fromRow(Map<String, dynamic> row) {
    final body = row['body'] as String? ?? row['text'] as String? ?? '';
    return InAppNotificationItem(
      id: row['id'].toString(),
      title: (row['title'] as String?)?.trim().isNotEmpty == true
          ? row['title'] as String
          : 'Notification',
      body: body,
      raw: row,
    );
  }
}

/// Drives the live in-app notification cards on web, macOS and Windows.
///
/// [NotificationService] hands it notifications that have just arrived through
/// the realtime stream; the controller checks the user's settings and the
/// window state, then publishes them on [items] for `InAppNotificationHost`
/// to animate out of the header bell (registered through [attachBell]).
///
/// Android and iOS never use this — [isSupported] is false there, so every
/// entry point returns immediately.
class InAppNotificationController with WidgetsBindingObserver {
  InAppNotificationController._();

  static final InAppNotificationController instance =
      InAppNotificationController._();

  /// Most cards on screen at once; older ones make room for newer ones.
  static const int maxVisible = 4;

  /// Cards currently on screen, newest first.
  final ValueNotifier<List<InAppNotificationItem>> items =
      ValueNotifier<List<InAppNotificationItem>>(const []);

  /// Bumped on every arrival so the header bell can ring.
  final ValueNotifier<int> arrivals = ValueNotifier<int>(0);

  /// Bumped to ask every visible card to animate away (e.g. panel opened).
  final ValueNotifier<int> dismissAllSignal = ValueNotifier<int>(0);

  /// How long each card stays before leaving on its own.
  final ValueNotifier<Duration> displayDuration = ValueNotifier<Duration>(
    const Duration(
      seconds: NotificationSettingsService.defaultInAppDurationSeconds,
    ),
  );

  /// The header bell that cards grow out of. When no bell is mounted (compact
  /// layout) the host falls back to the top-right corner.
  BuildContext? _bellContext;

  void attachBell(BuildContext context) => _bellContext = context;

  void detachBell(BuildContext context) {
    if (identical(_bellContext, context)) _bellContext = null;
  }

  /// The bell's bounds in [host]'s coordinate space, or null when no bell is
  /// laid out.
  Rect? bellRectIn(RenderBox host) {
    final bellContext = _bellContext;
    if (bellContext == null || !bellContext.mounted) return null;
    final bell = bellContext.findRenderObject();
    if (bell is! RenderBox || !bell.attached || !bell.hasSize) return null;
    if (!host.attached) return null;
    final topLeft = host.globalToLocal(bell.localToGlobal(Offset.zero));
    return topLeft & bell.size;
  }

  /// Opens the notification list from the header bell, if one is mounted.
  VoidCallback? openPanel;

  /// True while the notification list popup is open — the list already shows
  /// arrivals live, so no cards are dropped over it.
  bool _panelOpen = false;

  /// Arrivals held back on Windows while the window is in the background.
  final List<InAppNotificationItem> _pending = [];

  bool _observing = false;

  bool get isSupported => NotificationSettingsService.usesInAppNotificationUi;

  /// Whether the app window can currently be seen by the user.
  ///
  /// On desktop and web, clicking another window leaves this one fully visible
  /// but reports it as `inactive` — that still counts, otherwise nothing would
  /// show whenever the user is working in another window next to Avdok. Only
  /// a minimised / hidden / closed window (`hidden`, `paused`, `detached`) is
  /// treated as not visible.
  bool get isAppVisible {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
  }

  /// Windows has no FCM, so the in-app card is the only alert it gets; there
  /// we queue arrivals while the window is hidden instead of dropping them.
  bool get _queuesWhileHidden =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  void _ensureObserving() {
    if (_observing) return;
    WidgetsBinding.instance.addObserver(this);
    _observing = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (visible && _pending.isNotEmpty) {
      final queued = List<InAppNotificationItem>.of(_pending);
      _pending.clear();
      _show(queued);
    }
  }

  /// Whether a foreground push should be shown as an in-app card instead of a
  /// system / browser notification. Callers have already checked that app and
  /// in-app notifications are enabled.
  bool replacesSystemNotification() => isSupported && isAppVisible;

  /// Presents notification rows that have just arrived from the realtime
  /// stream (newest first).
  Future<void> present(List<Map<String, dynamic>> rows) async {
    if (!isSupported || rows.isEmpty) return;
    _ensureObserving();

    if (!await _settingsAllowCards()) return;

    final fresh = rows
        .where((row) => row['id'] != null)
        .map(InAppNotificationItem.fromRow)
        // A push message for the same notification may already have shown it.
        .where((item) => !_consumeMatch(_unmatchedPush, item))
        .toList();
    for (final item in fresh) {
      _unmatchedStream[_keyOf(item)] = DateTime.now();
    }
    if (fresh.isEmpty) return;

    await _showOrQueue(fresh);
  }

  /// Presents a notification that arrived as a foreground push message (FCM).
  ///
  /// The realtime stream normally delivers the same notification; whichever
  /// of the two arrives first shows the card and the other is dropped.
  Future<void> presentFromPush({
    required String title,
    required String body,
    String? routePage,
  }) async {
    if (!isSupported) return;
    _ensureObserving();
    if (!await _settingsAllowCards()) return;

    final item = InAppNotificationItem(
      id: 'push-${DateTime.now().microsecondsSinceEpoch}',
      title: title.trim().isEmpty ? 'Notification' : title,
      body: body,
      raw: {'title': title, 'body': body, 'route_page': ?routePage},
    );
    if (_consumeMatch(_unmatchedStream, item)) return;
    _unmatchedPush[_keyOf(item)] = DateTime.now();
    await _showOrQueue([item]);
  }

  // ── Duplicate suppression between the push and stream channels ───────────

  static const Duration _matchWindow = Duration(seconds: 20);

  /// Cards shown from one channel that the other channel has not repeated yet.
  final Map<String, DateTime> _unmatchedPush = {};
  final Map<String, DateTime> _unmatchedStream = {};

  String _keyOf(InAppNotificationItem item) =>
      '${item.title.trim()}\u0000${item.body.trim()}';

  /// True (and consumed) when the other channel already showed [item].
  bool _consumeMatch(Map<String, DateTime> other, InAppNotificationItem item) {
    final cutoff = DateTime.now().subtract(_matchWindow);
    other.removeWhere((_, shownAt) => shownAt.isBefore(cutoff));
    final matched = other.remove(_keyOf(item)) != null;
    if (matched) {
      debugPrint('InAppNotification: "${item.title}" already shown, skipping');
    }
    return matched;
  }

  Future<bool> _settingsAllowCards() async {
    final appEnabled =
        await NotificationSettingsService.getAppNotificationsEnabled();
    final inAppEnabled =
        await NotificationSettingsService.getInAppNotificationsEnabled();
    if (!appEnabled || !inAppEnabled) {
      debugPrint(
        'InAppNotification: not shown — Settings → Notifications has '
        '${appEnabled ? '"Show while app is open"' : '"App notifications"'} '
        'turned off',
      );
      return false;
    }
    return true;
  }

  Future<void> _showOrQueue(List<InAppNotificationItem> fresh) async {
    if (!isAppVisible) {
      debugPrint(
        'InAppNotification: window is hidden '
        '(${WidgetsBinding.instance.lifecycleState}), '
        '${_queuesWhileHidden ? 'queued until it is visible' : 'leaving it to the system notification'}',
      );
      // Web / macOS: the system notification from the FCM handler covers this.
      if (_queuesWhileHidden) {
        _pending.insertAll(0, fresh);
        if (_pending.length > maxVisible) {
          _pending.removeRange(maxVisible, _pending.length);
        }
      }
      return;
    }
    await _show(fresh);
  }

  Future<void> _show(List<InAppNotificationItem> fresh) async {
    if (_panelOpen) {
      // The open list shows the arrival itself; still ring and play the tone.
      arrivals.value++;
      await _playSound();
      return;
    }

    final seconds = await NotificationSettingsService.getInAppDurationSeconds();
    displayDuration.value = Duration(seconds: seconds);

    final existingIds = items.value.map((item) => item.id).toSet();
    final additions = fresh.where((item) => !existingIds.contains(item.id));
    final next = [...additions, ...items.value];
    items.value = next.length > maxVisible ? next.sublist(0, maxVisible) : next;
    arrivals.value++;

    debugPrint(
      'InAppNotification: showing ${fresh.length} card(s), '
      'for ${seconds}s',
    );
    await _playSound();
  }

  /// Plays the tone chosen under Settings → Notifications → Notification
  /// sound. The in-app card replaces the OS alert on these platforms, so the
  /// app plays the sound itself (`default` uses the built-in default tone).
  Future<void> _playSound() async {
    final sound = await NotificationSettingsService.getSound();
    if (sound == 'none') return;
    try {
      await NotificationSoundService.play(sound);
    } catch (error) {
      log('InAppNotificationController: sound failed: $error');
    }
  }

  /// Removes a card once its exit animation has finished.
  void remove(String id) {
    final next = items.value.where((item) => item.id != id).toList();
    if (next.length != items.value.length) items.value = next;
  }

  /// Asks every visible card to leave.
  void dismissAll() {
    if (items.value.isEmpty) return;
    dismissAllSignal.value++;
  }

  /// Called by the notification list popup when it opens / closes.
  void setPanelOpen(bool open) {
    _panelOpen = open;
    if (open) dismissAll();
  }

  /// Clears everything, e.g. when the user signs out.
  void reset() {
    _pending.clear();
    items.value = const [];
  }
}
