import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../database/sync_to_drift_and_subscribe.dart';
import '../../../../services/globals.dart';

/// What the Cases list needs from the server under partial sync, where the
/// first download holds only the cases with recent activity.
///
///  * A firm with up to [SyncOnDemand.smallTableLimit] cases gets every case
///    on the device once ([isComplete]); the page then works exactly as with
///    a full download - local list, local counts, local search.
///  * A larger firm keeps the partial set and the page asks the server for
///    what must be exact: the totals ([serverCounts]), search matches
///    ([search]), the "No next date" cases ([ensureNextDateCases]), and older
///    cases page by page ([loadOlder]). Every case found this way is stored
///    with its whole hearing history, so what the page computes from the
///    local rows of those cases is right.
class CasesListSync extends ChangeNotifier {
  /// [completeIfSmall] false: never fetch the whole table (the dashboard only
  /// needs totals), just use it when it is already complete.
  CasesListSync({this.completeIfSmall = true});

  final bool completeIfSmall;
  bool _complete = false;
  bool _ready = false;
  bool _disposed = false;
  bool _loadingOlder = false;
  bool _searching = false;
  ({int total, int ongoing, int closed})? _serverCounts;
  Timer? _countsDebounce;
  Timer? _searchDebounce;
  final Set<String> _nextDateAsked = {};

  /// Every case of the firm is on the device.
  bool get isComplete => _complete;

  /// [start] has finished deciding between the two modes.
  bool get ready => _ready;

  bool get loadingOlder => _loadingOlder;
  bool get searching => _searching;

  /// The firm's real totals for this user; null while unknown (offline),
  /// and not used once [isComplete].
  ({int total, int ongoing, int closed})? get serverCounts =>
      _complete ? null : _serverCounts;

  Future<void> start() async {
    Globals.internet.addListener(_onInternet);
    await _decide();
  }

  Future<void> _decide() async {
    final complete = completeIfSmall
        ? await SyncOnDemand.ensureAllIfSmall('cases')
        : await SyncOnDemand.isComplete('cases');
    if (_disposed) return;
    _complete = complete;
    _ready = true;
    notifyListeners();
  }

  void _onInternet() {
    if (_disposed || !Globals.internet.value || _complete) return;
    // Back online: what could not be asked offline is asked now.
    unawaited(_decide());
    if (_countsAsked) refreshCounts(_lastCountsIds);
  }

  bool _countsAsked = false;
  Set<String>? _lastCountsIds;

  /// Asks the server for this user's totals ([advocateIds]: the advocates
  /// whose cases the user may see; null for all). Call whenever the local
  /// cases change; calls are coalesced.
  void refreshCounts(Set<String>? advocateIds) {
    if (_complete || _disposed) return;
    _countsAsked = true;
    _lastCountsIds = advocateIds;
    _countsDebounce?.cancel();
    _countsDebounce = Timer(const Duration(milliseconds: 800), () async {
      final counts = await SyncOnDemand.serverCaseCounts(advocateIds);
      if (_disposed || counts == null) return;
      _serverCounts = counts;
      notifyListeners();
    });
  }

  /// Brings the cases needing a next date onto the device once (they are
  /// then kept current by sync, so the page's local rule stays right).
  Future<void> ensureNextDateCases(Set<String>? advocateIds) async {
    if (_complete) return;
    final key = advocateIds == null
        ? 'all'
        : (advocateIds.toList()..sort()).join(',');
    if (!_nextDateAsked.add(key)) return;
    final ids = await SyncOnDemand.casesNeedingNextDate(advocateIds);
    if (ids == null) _nextDateAsked.remove(key); // ask again later
  }

  /// Searches the server as the user types and stores the matches; the
  /// page's local search then finds them.
  void search(String query) {
    _searchDebounce?.cancel();
    final q = query.trim();
    if (_complete || q.length < 2) {
      if (_searching) {
        _searching = false;
        notifyListeners();
      }
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 400), () async {
      _searching = true;
      notifyListeners();
      await SyncOnDemand.searchCases(q);
      if (_disposed) return;
      _searching = false;
      notifyListeners();
    });
  }

  /// Loads the next page of older cases. False when it could not.
  Future<bool> loadOlder() async {
    if (_complete || _loadingOlder) return true;
    _loadingOlder = true;
    notifyListeners();
    final ok = await SyncOnDemand.loadOlderCases();
    final complete = await SyncOnDemand.isComplete('cases');
    if (_disposed) return ok;
    _complete = complete;
    _loadingOlder = false;
    notifyListeners();
    return ok;
  }

  @override
  void dispose() {
    _disposed = true;
    Globals.internet.removeListener(_onInternet);
    _countsDebounce?.cancel();
    _searchDebounce?.cancel();
    super.dispose();
  }
}
