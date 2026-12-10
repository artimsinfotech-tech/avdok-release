#!/usr/bin/env bash
# Runs the e2ee migrations and SQL tests against the connected Supabase
# project inside ONE transaction that is always aborted: nothing is kept.
# Usage: tools/e2ee_sql_test.sh <migration.sql>... -- <test.sql>...
set -euo pipefail
cd "$(dirname "$0")/.."
migrations=(); tests=(); target=migrations
for a in "$@"; do
  if [[ "$a" == "--" ]]; then target=tests; continue; fi
  if [[ $target == migrations ]]; then migrations+=("$a"); else tests+=("$a"); fi
done
script=$(mktemp)
{
  echo "begin;"
  echo "set local lock_timeout = '2s';"
  echo "set local statement_timeout = '60s';"
  for f in ${migrations[@]+"${migrations[@]}"}; do echo "-- >>> $f"; cat "$f"; echo; done
  cat supabase/tests/e2ee/00_helpers.sql; echo
  for f in "${tests[@]}"; do echo "-- >>> $f"; cat "$f"; echo; done
  echo "do \$\$ begin raise exception 'E2EE_TESTS_PASSED'; end \$\$;"
} > "$script"
out=$(qodart-supabase sql - < "$script" 2>&1 || true)
rm -f "$script"
if grep -q "E2EE_TESTS_PASSED" <<<"$out"; then
  echo "PASS (transaction aborted, nothing kept)"
else
  echo "FAIL"; echo "$out" | head -40; exit 1
fi
