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
MSIX_VERSION=3.18.0
export MSYS_NO_PATHCONV=1
# MSVC 14.52+ (the VS 2026 runner image) fails any plugin still built with
# /await, as <experimental/coroutine> is now a hard error. cl.exe adds the
# CL variable to every compile; the -D form keeps Git Bash from turning it
# into a path.
export CL="-D_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS ${CL:-}"
flutter pub get
flutter build windows --release --no-tree-shake-icons
REL="build/windows/x64/runner/Release"
mkdir -p build/qodart-ci
if has windows-msix; then
  dart pub global activate msix ${MSIX_VERSION}
  args=(--store --build-windows false --install-certificate false
        --architecture x64
        --output-path build/qodart-ci --output-name "${BASE}")
  [ -n "${QODART_MSIX_DISPLAY_NAME:-}" ] && args+=(--display-name "${QODART_MSIX_DISPLAY_NAME}")
  [ -n "${QODART_MSIX_LOGO:-}" ] && args+=(--logo-path "${QODART_MSIX_LOGO}")
  [ -n "${QODART_MSIX_IDENTITY_NAME:-}" ] && args+=(--identity-name "${QODART_MSIX_IDENTITY_NAME}")
  [ -n "${QODART_MSIX_PUBLISHER:-}" ] && args+=(--publisher "${QODART_MSIX_PUBLISHER}")
  [ -n "${QODART_MSIX_PUBLISHER_DISPLAY_NAME:-}" ] && args+=(--publisher-display-name "${QODART_MSIX_PUBLISHER_DISPLAY_NAME}")
  dart pub global run msix:create "${args[@]}"
  upload "build/qodart-ci/${BASE}.msix"
fi
if has windows-exe; then
  OUT="build/qodart-ci/${BASE}-windows-x64.zip"
  powershell -NoProfile -Command "Compress-Archive -Path '$(cygpath -w "$REL")\*' -DestinationPath '$(cygpath -w "$OUT")' -Force"
  upload "$OUT"
fi
build_installer() {
  ISCC="/c/Program Files (x86)/Inno Setup 6/ISCC.exe"
  if [ ! -f "$ISCC" ]; then
    choco install innosetup -y --no-progress
  fi
  "$ISCC" "$(cygpath -w .qodart-ci/setup.iss)"
}
if has windows-setup; then
  build_installer
  mv "build/qodart-ci/${BASE}-setup.exe" "build/qodart-ci/${BASE}-setup-unsigned.exe"
  upload "build/qodart-ci/${BASE}-setup-unsigned.exe"
fi
if has windows-setup-signed; then
  printf '%s' "${QODART_WINDOWS_PFX}" | base64 --decode > "${RUNNER_TEMP}/codesign.pfx"
  PFX="$(cygpath -w "${RUNNER_TEMP}/codesign.pfx")"
  SIGNTOOL="$(ls -d "/c/Program Files (x86)/Windows Kits/10/bin/"*/x64/signtool.exe | sort -V | tail -1)"
  sign() {
    "$SIGNTOOL" sign /f "$PFX" /p "${QODART_WINDOWS_PFX_PASSWORD}" /fd sha256 \
      /tr http://timestamp.digicert.com /td sha256 "$@"
  }
  echo "Signing the app files…"
  while IFS= read -r -d '' f; do
    sign "$(cygpath -w "$f")"
  done < <(find "$REL" -type f \( -name '*.exe' -o -name '*.dll' \) -print0)
  build_installer
  sign "$(cygpath -w "build/qodart-ci/${BASE}-setup.exe")"
  upload "build/qodart-ci/${BASE}-setup.exe"
fi
