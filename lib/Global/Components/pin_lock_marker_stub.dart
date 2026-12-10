// Non-web builds: there is no second browser storage to mirror the PIN lock
// flag into. SharedPreferences (see unlock_by_pin.dart) is the only record,
// exactly as before. See pin_lock_marker_web.dart.

bool readLockMarker(String userId) => false;

void writeLockMarker(String userId, bool locked) {}
