import 'dart:async';

import '../../database/database.dart';
import '../../database/sync_to_drift_and_subscribe.dart';

/// Keeps the File Manager's case folders whole under partial sync, where only
/// the cases with recent activity come with the first download.
///
///  * A firm with up to [SyncOnDemand.smallTableLimit] cases gets every case
///    on the device once, so every case folder shows, as before.
///  * In any firm, a case that has files filed under it is brought onto the
///    device, so those files never sit in a folder that does not show.
class CaseFolderSync {
  final Set<String> _asked = {};
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    unawaited(SyncOnDemand.ensureAllIfSmall('cases'));
  }

  /// [rows]: the firm's files and folders. Their parents that are none of
  /// [knownIds] (local folders, clients, employees, cases) may be cases that
  /// are not on the device yet.
  void ensureCasesOf(
    Iterable<FileManagerData> rows,
    Iterable<Iterable<String>> knownIds,
  ) {
    start();
    final known = {for (final ids in knownIds) ...ids};
    final ids = <String>{
      for (final r in rows)
        if (r.folderId != null &&
            r.folderId!.isNotEmpty &&
            !known.contains(r.folderId) &&
            _asked.add(r.folderId!))
          r.folderId!,
    };
    if (ids.isEmpty) return;
    unawaited(
      SyncOnDemand.ensureRows('cases', ids).then((ok) {
        // Offline: ask again on the next change.
        if (!ok) _asked.removeAll(ids);
      }),
    );
  }
}
