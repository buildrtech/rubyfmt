#!/usr/bin/env bash
set -euo pipefail

# Regenerate all _expected.rb fixture files by running rubyfmt on _actual.rb files.
# Use this after pulling upstream changes or after modifying formatting behavior.

cd "$(git rev-parse --show-toplevel)"

cargo build

binary="./target/debug/rubyfmt-main"
updated=0
failed=0

for actual in fixtures/small/*_actual.rb fixtures/large/*_actual.rb; do
  expected="${actual/_actual.rb/_expected.rb}"
  if [ ! -f "$expected" ]; then
    continue
  fi

  if output=$("$binary" "$actual" 2>/dev/null); then
    echo "$output" > "$expected"
    ((updated++))
  else
    echo "FAILED: $actual"
    ((failed++))
  fi
done

echo ""
echo "Updated $updated fixture(s)."
if [ "$failed" -gt 0 ]; then
  echo "Failed to process $failed fixture(s)."
  exit 1
fi

# Verify idempotency
echo ""
echo "Verifying idempotency..."
not_idempotent=0
for expected in fixtures/small/*_expected.rb fixtures/large/*_expected.rb; do
  if idempotent_output=$("$binary" "$expected" 2>/dev/null); then
    if ! diff -q <(echo "$idempotent_output") "$expected" > /dev/null 2>&1; then
      echo "NOT IDEMPOTENT: $expected"
      diff <(echo "$idempotent_output") "$expected" || true
      ((not_idempotent++))
    fi
  fi
done

if [ "$not_idempotent" -gt 0 ]; then
  echo "$not_idempotent fixture(s) are not idempotent!"
  exit 1
else
  echo "All fixtures are idempotent."
fi
