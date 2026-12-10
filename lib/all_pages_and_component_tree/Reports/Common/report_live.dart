import 'package:flutter/widgets.dart';

import '../../../../services/globals.dart';

/// Keeps a report live with the firm record.
///
/// Every report already watches its tables through drift streams, so a new or
/// edited invoice, expense, payslip, leave ... reaches the screen the moment
/// the sync layer writes it. What a stream cannot know is that the *firm*
/// changed underneath it:
///
///  * the firm id was not loaded yet when the report opened (its streams were
///    created for "no firm" and would stay empty forever), or the user
///    switched firm; and
///  * the firm's own details (GST number, state, name) were edited — realtime
///    delivers that through [Globals.firmDetailsListenable].
///
/// Use it on a report's `State`:
///
///  * call [attachLiveFirm] first thing in `initState` (before creating the
///    streams) and [detachLiveFirm] in `dispose`;
///  * implement [restartStreams] to cancel the report's subscriptions and
///    create them again;
///  * override [onFirmDetailsChanged] to drop anything computed from the firm
///    record (a cached GST dataset, for example).
mixin LiveFirmReport<T extends StatefulWidget> on State<T> {
  String? _seenFirmId;
  bool _attached = false;

  void attachLiveFirm() {
    if (_attached) return;
    _attached = true;
    _seenFirmId = Globals.firmDetails?.id;
    Globals.firmDetailsListenable.addListener(_onLiveFirm);
  }

  void detachLiveFirm() {
    if (!_attached) return;
    _attached = false;
    Globals.firmDetailsListenable.removeListener(_onLiveFirm);
  }

  /// The firm id changed (or became available): cancel every subscription and
  /// create them again for the new firm.
  void restartStreams();

  /// The firm record changed (GST number, state, name ...). Called before the
  /// rebuild.
  void onFirmDetailsChanged() {}

  void _onLiveFirm() {
    if (!mounted) return;
    final id = Globals.firmDetails?.id;
    if (id != _seenFirmId) {
      _seenFirmId = id;
      restartStreams();
    }
    onFirmDetailsChanged();
    setState(() {});
  }
}
