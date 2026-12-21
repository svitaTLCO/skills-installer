#!/usr/bin/env bash
# Gate: tracked text must not carry machine-local or internal identifiers.
# Generic shapes only (never list the real terms here): absolute home paths,
# Azure resource hostnames, non-placeholder email addresses.
set -eu
cd "$(dirname "$0")/.."
pat='/home/[a-z_][a-z0-9_-]*/|/Users/[A-Za-z0-9._-]+/|[a-z0-9-]+\.(openai|cognitiveservices|services\.ai)\.azure\.com|[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[a-z]{2,}'
allow='/home/(user|you|me|runner)/|/Users/(you|me|user|\*)/|@users\.noreply\.github\.com|@(example|anthropic)\.(com|org|net)|noreply@|git@github\.com'
hits=$(git grep -nIE "$pat" -- . ':!scripts/check-no-internal.sh' | grep -vE "$allow" || true)
if [ -n "$hits" ]; then
  echo "FAIL: internal-looking identifiers found:" >&2
  echo "$hits" | cut -c1-200 >&2
  exit 1
fi
echo "check-no-internal: clean"
