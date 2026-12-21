#!/usr/bin/env bash
# Local gate (there is no hosted CI): run before every push.
# Needs: bash, and docker (or native shellcheck and pwsh) for shellcheck, bash 3.2 and PowerShell.
set -euo pipefail
cd "$(dirname "$0")/.."
step(){ printf '\n== %s\n' "$1"; }

step "internal identifiers"
bash scripts/check-no-internal.sh

step "installer regression (bash $BASH_VERSION)"
bash tests/test-install.sh | tail -1

step "installer regression (bash 3.2, the macOS default)"
if command -v docker >/dev/null 2>&1; then
  docker run --rm -v "$PWD":/mnt:ro -w /mnt bash:3.2 bash tests/test-install.sh | tail -1
else
  echo "NOT VERIFIED: docker unavailable"
fi

step "installer regression (PowerShell, pwsh)"
if command -v pwsh >/dev/null 2>&1; then
  pwsh -NoProfile -File tests/test-install.ps1 | tail -1
elif command -v docker >/dev/null 2>&1; then
  docker run --rm -v "$PWD":/mnt:ro -w /mnt mcr.microsoft.com/powershell:lts-alpine-3.20 pwsh -NoProfile -File tests/test-install.ps1 | tail -1
else
  echo "FAIL: need pwsh or docker" >&2; exit 1
fi

step "installer regression (Windows PowerShell 5.1 via WSL interop)"
if command -v powershell.exe >/dev/null 2>&1 && command -v wslpath >/dev/null 2>&1; then
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(wslpath -w "$PWD/tests/test-install.ps1")" | tr -d '\r' | tail -1
else
  echo "NOT VERIFIED: no Windows host reachable (run this gate from WSL to cover Windows PowerShell 5.1)"
fi

step "shellcheck"
SH_FILES="install.sh tests/test-install.sh scripts/ci-local.sh scripts/check-no-internal.sh"
if command -v shellcheck >/dev/null 2>&1; then
  # shellcheck disable=SC2086
  shellcheck $SH_FILES
elif command -v docker >/dev/null 2>&1; then
  # shellcheck disable=SC2086
  docker run --rm -v "$PWD":/mnt:ro -w /mnt koalaman/shellcheck:v0.10.0 $SH_FILES
else
  echo "FAIL: need shellcheck or docker" >&2; exit 1
fi
echo "shellcheck: clean"

printf '\nci-local: all checks passed\n'
