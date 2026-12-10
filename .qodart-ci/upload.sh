#!/usr/bin/env bash
# Uploads a file to the release Qodart prepared for this build, replacing a
# file of the same name that is already on it.
set -euo pipefail
# windows.sh turns path conversion off for its own arguments. Left off here,
# the native curl of Git for Windows is handed the literal "/dev/null", cannot
# write the reply to D:\dev\null and fails with exit code 23 *after* the
# upload.
unset MSYS_NO_PATHCONV
file="$1"
name="${2:-$(basename "$file")}"
api="repos/${GITHUB_REPOSITORY}/releases/${QODART_RELEASE_ID}"
existing="$(gh api "${api}/assets?per_page=100" --jq ".[] | select(.name == \"${name}\") | .id" || true)"
if [ -n "${existing}" ]; then
  gh api -X DELETE "repos/${GITHUB_REPOSITORY}/releases/assets/${existing}" > /dev/null
fi
echo "Uploading ${name} ($(du -h "$file" | cut -f1))"
curl --fail-with-body -sS -o /dev/null -X POST \
  -H "Authorization: Bearer ${GH_TOKEN}" \
  -H "Content-Type: application/octet-stream" \
  --data-binary @"${file}" \
  "https://uploads.github.com/${api}/assets?name=${name}"
