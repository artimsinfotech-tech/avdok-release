import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../database/sync_to_drift_and_subscribe.dart';

/// Keeps a "Select case" picker complete under partial sync, where only the
/// open and recent cases come with the first download.
///
///  * A firm with up to [SyncOnDemand.smallTableLimit] cases: every case is
///    fetched once (in the background) and the picker lists them all.
///  * A larger firm: what the user types is also searched on the server
///    (case number, CNR, parties, client names) and the matching cases are
///    brought onto the device, so any case can be picked.
///
/// [onCasesAdded] is called when new cases are on the device; the form then
/// reloads its case list from the local database (check `mounted` there).
class CasePickerSync {
  CasePickerSync(this.onCasesAdded);

  final VoidCallback onCasesAdded;
  bool _complete = false;
  bool _started = false;
  bool _disposed = false;
  Timer? _debounce;

  /// Call once the local cases are shown.
  void start() {
    if (_started) return;
    _started = true;
    unawaited(
      SyncOnDemand.ensureAllIfSmall('cases').then((complete) {
        _complete = complete;
        if (complete && !_disposed) onCasesAdded();
      }),
    );
  }

  /// For the picker's `onSearchChanged`: null once every case is local.
  ValueChanged<String>? get onSearch => _complete ? null : _search;

  void _search(String query) {
    _debounce?.cancel();
    final q = query.trim();
    if (q.length < 2) return;
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      final ids = await SyncOnDemand.searchCases(q);
      if (!_disposed && ids != null && ids.isNotEmpty) onCasesAdded();
    });
  }

  void dispose() {
    _disposed = true;
    _debounce?.cancel();
  }
}
