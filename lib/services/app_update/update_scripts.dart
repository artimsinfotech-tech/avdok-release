// ─────────────────────────────────────────────────────────────────────────────
// The helper scripts that finish an update once the app has quit.
//
// An app cannot replace the files it is running from: macOS keeps lazily
// loaded resources and helper processes tied to the bundle's path. So the new version is
// prepared while the app runs and swapped in by a small script that outlives
// it — the same shape VS Code and Sparkle use. These functions only *generate*
// the scripts; they are plain text so their output can be tested without
// running anything, and the caller decides how to start them.
//
// Values reach a script as quoted assignments at the top, never spliced into
// its logic, so a path with a space, quote or `$` in it cannot change what the
// script does.
// ─────────────────────────────────────────────────────────────────────────────

/// [value] as one POSIX shell word: inert whatever it contains.
String shellQuote(String value) => "'${value.replaceAll("'", r"'\''")}'";

/// The macOS swap: waits for [appPid] to exit, moves [staged] over [target]
/// (with a rollback), and reopens the app when [relaunchFlag] exists.
///
/// Both the swap and the relaunch are decided at the moment the app has quit,
/// not when the helper started, so one helper serves a normal quit (no flag:
/// swap only) and the Restart button (flag: swap, then reopen) alike.
String buildMacosApplyScript({
  required int appPid,
  required String target,
  required String staged,
  required String relaunchFlag,
  required String tokenFile,
  required String token,
  required String resultFile,
  required String logFile,
  required String lockDir,
}) =>
    '''
#!/bin/sh
# Avdok update helper (generated). Waits for Avdok to quit, swaps the staged
# update in, and reopens it when asked.
APP_PID=$appPid
TARGET=${shellQuote(target)}
STAGED=${shellQuote(staged)}
RELAUNCH_FLAG=${shellQuote(relaunchFlag)}
TOKEN_FILE=${shellQuote(tokenFile)}
TOKEN=${shellQuote(token)}
RESULT_FILE=${shellQuote(resultFile)}
LOG_FILE=${shellQuote(logFile)}
LOCK_DIR=${shellQuote(lockDir)}
$_macosApplyBody''';

const String _macosApplyBody = r'''
trap '' HUP

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG_FILE" 2>/dev/null; }
finish() { printf '%s\n' "$1" > "$RESULT_FILE" 2>/dev/null; log "$1"; }
# A helper that stands down says so in the log, and in the result file only if
# no helper has left a real verdict there: the one that did the work wins.
skip() { [ -e "$RESULT_FILE" ] || printf '%s\n' "$1" > "$RESULT_FILE" 2>/dev/null; log "$1"; }

# Reopen the app once, for the helper that gets to remove the flag first.
relaunch() {
  if rm "$RELAUNCH_FLAG" 2>/dev/null; then
    log "reopening $TARGET"
    /usr/bin/open -n "$TARGET" >/dev/null 2>&1
  fi
}

release_lock() { rmdir "$LOCK_DIR" 2>/dev/null; }

# Only one helper swaps at a time. A lock older than ten minutes is left over
# from a helper that died.
acquire_lock() {
  n=0
  while ! mkdir "$LOCK_DIR" 2>/dev/null; do
    n=$((n + 1))
    if [ "$n" -gt 200 ]; then return 1; fi
    if [ -n "$(find "$LOCK_DIR" -maxdepth 0 -mmin +10 2>/dev/null)" ]; then
      rmdir "$LOCK_DIR" 2>/dev/null
    fi
    sleep 0.3
  done
  return 0
}

# 1. Wait for the app to quit.
log "waiting for process $APP_PID"
while kill -0 "$APP_PID" 2>/dev/null; do sleep 0.3; done

# 2. Only act on the staging this helper was started for.
if ! acquire_lock; then
  finish "failed|$TOKEN|another update helper did not finish"
  relaunch
  exit 0
fi
CURRENT_TOKEN=$(cat "$TOKEN_FILE" 2>/dev/null)
if [ "$CURRENT_TOKEN" != "$TOKEN" ] || [ ! -d "$STAGED" ]; then
  skip "skipped|$TOKEN"
  release_lock
  relaunch
  exit 0
fi

# 3. Put the new bundle beside the old one, then swap with two renames. On the
#    same volume the move is a rename: instant, so no launch ever sees half an
#    app.
TARGET_DIR=$(dirname "$TARGET")
NAME=$(basename "$TARGET")
INCOMING="$TARGET_DIR/.$NAME.incoming"
PREVIOUS="$TARGET_DIR/.$NAME.previous"
rm -rf "$INCOMING" "$PREVIOUS"

if [ "$(stat -f %d "$STAGED")" = "$(stat -f %d "$TARGET_DIR")" ]; then
  mv "$STAGED" "$INCOMING"
else
  /usr/bin/ditto "$STAGED" "$INCOMING" && rm -rf "$STAGED"
fi
if [ ! -d "$INCOMING" ]; then
  rm -rf "$INCOMING"
  finish "failed|$TOKEN|could not copy the new version next to the old one"
  release_lock
  relaunch
  exit 0
fi

if ! mv "$TARGET" "$PREVIOUS"; then
  rm -rf "$INCOMING"
  finish "failed|$TOKEN|could not move the current version aside"
  release_lock
  relaunch
  exit 0
fi

if mv "$INCOMING" "$TARGET"; then
  rm -rf "$PREVIOUS"
  finish "ok|$TOKEN"
else
  # Put the old version back so the user is never left without an app.
  mv "$PREVIOUS" "$TARGET"
  rm -rf "$INCOMING"
  finish "failed|$TOKEN|could not move the new version into place"
fi

release_lock
relaunch
exit 0
''';
