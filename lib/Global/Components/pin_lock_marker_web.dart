import 'package:web/web.dart' as web;

// Web only: a second copy of the "PIN lock is active" flag, kept in the tab's
// sessionStorage. SharedPreferences on web lives in localStorage, where anyone
// could delete the flag in DevTools and reload to get past the lock. The
// lock counts as active while EITHER copy says so, so deleting one is not
// enough. It hardens against casual tampering, not a determined user: the
// lock is a client-side check (see unlock_by_pin.dart).

const _prefix = 'avdok.lk.';

bool readLockMarker(String userId) {
  try {
    return web.window.sessionStorage.getItem('$_prefix$userId') == '1';
  } catch (_) {
    // Storage disabled (privacy mode, sandboxed frame): fall back to
    // SharedPreferences alone, which is how the lock worked before.
    return false;
  }
}

void writeLockMarker(String userId, bool locked) {
  try {
    final storage = web.window.sessionStorage;
    if (locked) {
      storage.setItem('$_prefix$userId', '1');
    } else {
      storage.removeItem('$_prefix$userId');
    }
  } catch (_) {
    // Best effort; see readLockMarker.
  }
}
