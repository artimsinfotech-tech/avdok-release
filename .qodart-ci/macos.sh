#!/usr/bin/env bash
# Written by Qodart for a cloud build.
set -euo pipefail
has() { [[ " ${QODART_FORMATS} " == *" $1 "* ]]; }
upload() { bash .qodart-ci/upload.sh "$@"; }
BASE="${QODART_ARTIFACT_BASE}"
# Keys written in the project's source were kept out of the upload (GitHub
# refuses a push with secrets in it); they are put back here, from the
# repository secret, so the app is built from the project's own source.
if [ -n "${QODART_SOURCE_SECRETS:-}" ]; then
  perl -MJSON::PP -e '
    my $all = JSON::PP->new->decode($ENV{QODART_SOURCE_SECRETS});
    for my $f (sort keys %$all) {
      next unless -f $f;
      open(my $in, "<:raw", $f) or die "$f: $!";
      my $t = do { local $/; <$in> };
      close $in;
      my $n = 0;
      for my $p (keys %{$all->{$f}}) {
        my $v = $all->{$f}{$p};
        $n += ($t =~ s/\Q$p\E/$v/g);
      }
      next unless $n;
      open(my $out, ">:raw", $f) or die "$f: $!";
      print $out $t;
      close $out;
      print "Put back the keys in $f\n";
    }'
fi
flutter pub get
make_dmg() {
  local app="$1" out="$2" stage="${RUNNER_TEMP}/dmg-$(basename "$2" .dmg)"
  rm -rf "$stage"; mkdir -p "$stage"
  cp -R "$app" "$stage/"
  ln -s /Applications "$stage/Applications"
  for attempt in 1 2 3; do
    if hdiutil create -volname "$(basename "$app" .app)" -srcfolder "$stage" -ov -format UDZO "$out"; then return 0; fi
    [ "$attempt" = 3 ] && return 1
    sleep 5
  done
}
if has macos-app-unsigned || has macos-dmg; then
  flutter build macos --release --no-tree-shake-icons
  UNSIGNED_APP="$(find build/macos/Build/Products/Release -maxdepth 1 -name '*.app' | head -1)"
  if has macos-app-unsigned; then
    ditto -c -k --keepParent "$UNSIGNED_APP" "${RUNNER_TEMP}/${BASE}-macos-unsigned.zip"
    upload "${RUNNER_TEMP}/${BASE}-macos-unsigned.zip"
  fi
  if has macos-dmg; then
    make_dmg "$UNSIGNED_APP" "${RUNNER_TEMP}/${BASE}-unsigned.dmg"
    upload "${RUNNER_TEMP}/${BASE}-unsigned.dmg"
  fi
fi
if has macos-dmg-signed; then
KEYCHAIN="${RUNNER_TEMP}/qodart-signing.keychain-db"
KEYCHAIN_PASSWORD="$(uuidgen)"
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 21600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
printf '%s' "${QODART_MACOS_P12}" | base64 --decode > "${RUNNER_TEMP}/developer-id.p12"
security import "${RUNNER_TEMP}/developer-id.p12" -P "${QODART_MACOS_P12_PASSWORD}" \
  -A -t cert -f pkcs12 -k "$KEYCHAIN"
security set-key-partition-list -S apple-tool:,apple: -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" > /dev/null
security list-keychains -d user -s "$KEYCHAIN" $(security list-keychains -d user | tr -d '"')
IDENTITY="$(security find-identity -v -p codesigning "$KEYCHAIN" | grep 'Developer ID Application' | head -1 | awk '{print $2}')"
if [ -z "$IDENTITY" ]; then
  echo "::error::The certificate in QODART_MACOS_P12 is not a Developer ID Application certificate with its private key."
  exit 1
fi
KEYFILE="${RUNNER_TEMP}/AuthKey_${QODART_ASC_KEY_ID}.p8"
printf '%s' "${QODART_ASC_KEY_P8}" > "$KEYFILE"
notarize() {
  local out="${RUNNER_TEMP}/notary.json"
  xcrun notarytool submit "$1" --key "$KEYFILE" --key-id "${QODART_ASC_KEY_ID}" \
    --issuer "${QODART_ASC_ISSUER_ID}" --wait --output-format json > "$out" || true
  cat "$out"; echo
  local status id
  status="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' "$out" 2>/dev/null || true)"
  if [ "$status" != "Accepted" ]; then
    id="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("id",""))' "$out" 2>/dev/null || true)"
    if [ -n "$id" ]; then
      xcrun notarytool log "$id" --key "$KEYFILE" --key-id "${QODART_ASC_KEY_ID}" --issuer "${QODART_ASC_ISSUER_ID}" || true
    fi
    echo "::error::Apple did not notarize $(basename "$1") (status: ${status:-unknown})."
    exit 1
  fi
}
flutter build macos --release --no-tree-shake-icons --config-only
ARCHIVE="${RUNNER_TEMP}/App.xcarchive"
xcodebuild archive -workspace macos/Runner.xcworkspace -scheme Runner \
  -configuration Release -archivePath "$ARCHIVE" \
  DEVELOPMENT_TEAM="${QODART_APPLE_TEAM_ID}" CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="$IDENTITY" CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES \
  ENABLE_HARDENED_RUNTIME=YES OTHER_CODE_SIGN_FLAGS="--timestamp --keychain $KEYCHAIN" \
  FLUTTER_BUILD_MODE=release TREE_SHAKE_ICONS=NO
cat > "${RUNNER_TEMP}/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>developer-id</string>
<key>signingStyle</key><string>manual</string>
<key>teamID</key><string>${QODART_APPLE_TEAM_ID}</string>
<key>signingCertificate</key><string>Developer ID Application</string>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "${RUNNER_TEMP}/export" \
  -exportOptionsPlist "${RUNNER_TEMP}/ExportOptions.plist"
APP="$(find "${RUNNER_TEMP}/export" -maxdepth 1 -name '*.app' | head -1)"
codesign --verify --deep --strict "$APP"
ditto -c -k --keepParent "$APP" "${RUNNER_TEMP}/app.zip"
notarize "${RUNNER_TEMP}/app.zip"
xcrun stapler staple "$APP"
STAGE="${RUNNER_TEMP}/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
DMG="${RUNNER_TEMP}/${BASE}.dmg"
VOLUME="$(basename "$APP" .app)"
for attempt in 1 2 3; do
  if hdiutil create -volname "$VOLUME" -srcfolder "$STAGE" -ov -format UDZO "$DMG"; then break; fi
  [ "$attempt" = 3 ] && exit 1
  sleep 5
done
codesign --sign "$IDENTITY" --timestamp --keychain "$KEYCHAIN" "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"
upload "$DMG"
fi
