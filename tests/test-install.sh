#!/usr/bin/env bash
# Regression gate for install.sh. Builds two throwaway consumer repositories and asserts exact effects:
#   A: skills under skills/, symlink by default, with a profile table
#   B: skills at the repository root, copy by default (single-file skills)
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"
I="$HERE/install.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
ok(){ echo "ok: $1"; }; fail(){ echo "FAIL: $1" >&2; exit 1; }
mkskill(){ mkdir -p "$1/$2/scripts"; printf -- '---\nname: %s\ndescription: fixture\n---\nbody\n' "$2" > "$1/$2/SKILL.md"; echo 'echo hi' > "$1/$2/scripts/run.sh"; }
A="$T/repoA"; mkdir -p "$A/skills" "$A/data"
for s in alpha beta gamma delta env-one env-two; do mkskill "$A/skills" "$s"; done
mkdir -p "$A/skills/not-a-skill"
printf 'id=fixture-a\nskills_root=skills\nprofiles=data/profiles.tsv\ndefault_mode=symlink\n' > "$A/installer.conf"
printf 'level\tsmall\talpha\nlevel\tbig\talpha beta gamma\nplatform\tone\tenv-one\nplatform\tboth\tenv-one env-two\nmodifier\toffline\t-gamma +delta@platform\n' > "$A/data/profiles.tsv"
B="$T/repoB"; mkdir -p "$B/docs"
for s in rule-one rule-two; do mkdir -p "$B/$s"; printf -- '---\nname: %s\ndescription: fixture\n---\nbody\n' "$s" > "$B/$s/SKILL.md"; done
printf 'id=fixture-b\nskills_root=.\ndefault_mode=copy\n' > "$B/installer.conf"
MA=.fixture-a-installed
ia(){ HOME="$H" bash "$I" --repo "$A" "$@"; }
ib(){ HOME="$H" bash "$I" --repo "$B" "$@"; }
listed(){ find "$1" -mindepth 1 -maxdepth 1 -exec basename {} \; | sort | tr '\n' ' '; }

H="$T/h1"; mkdir -p "$H"
ia --agents opencode --skills alpha --global --copy >/dev/null
[ -d "$H/.config/opencode/skills/alpha" ] || fail "narrow agent+skill copy target missing"
if [ -e "$H/.claude" ] || [ -e "$H/.agents" ]; then fail "untouched agents were modified"; fi
ok "selection honored (agent x skill x scope, other targets untouched)"

H="$T/h2"; mkdir -p "$H"
ia --agents codex,pi,cursor --skills beta --global >/dev/null
[ -L "$H/.agents/skills/beta" ] || fail "shared .agents dedupe failed"
if [ -e "$H/.claude" ] || [ -e "$H/.config/opencode" ]; then fail "dedupe leaked other paths"; fi
ok "shared .agents path deduped across codex/pi/cursor"

H="$T/h3"; mkdir -p "$H"
if ia --agents bogus --global >/dev/null 2>"$T/e3"; then fail "unknown agent accepted"; fi
grep -q "valid:" "$T/e3" || fail "unknown-agent error lacks valid list"
for bad in nosuch ../data "a/b" "" not-a-skill; do
  if ia --agents claude --skills "$bad" --global >/dev/null 2>&1; then fail "invalid --skills value accepted: '$bad'"; fi
done
if [ -e "$H/.claude/data" ]; then fail "path traversal escaped the skills dir"; fi
rc=0; ia --agents >/dev/null 2>"$T/e3b" || rc=$?
if [ "$rc" = 0 ] || ! grep -q "needs a value" "$T/e3b"; then fail "--agents without value lacks a clear error"; fi
ok "invalid or missing option values are rejected with a clear error"

H="$T/h4"; mkdir -p "$H"
ia --agents claude --global >/dev/null; s1=$(listed "$H/.claude/skills")
ia --agents claude-code --global >/dev/null
[ "$s1" = "$(listed "$H/.claude/skills")" ] || fail "second run drifted"
[ "$s1" = "alpha beta delta env-one env-two gamma " ] || fail "default selection is not every skill: $s1"
ok "idempotent double-run; alias claude -> claude-code; directories without SKILL.md ignored"

H="$T/h5"; mkdir -p "$H" "$T/proj"
(cd "$T/proj" && ia --agents opencode,claude --skills alpha --project >/dev/null)
if [ ! -L "$T/proj/.opencode/skills/alpha" ] || [ ! -L "$T/proj/.claude/skills/alpha" ]; then fail "--project did not write next to cwd"; fi
[ -z "$(ls -A "$H")" ] || fail "--project touched HOME"
ok "--project scope writes cwd, HOME untouched"

H="$T/h6"; mkdir -p "$H/.claude/skills/beta"; echo kept > "$H/.claude/skills/beta/user.txt"
for mode in --symlink --copy; do
  rc=0; ia --agents claude --skills alpha,beta --global $mode >/dev/null 2>&1 || rc=$?
  [ "$rc" = 2 ] || fail "$mode accepted an unmanaged dir (exit $rc, want 2)"
  [ -f "$H/.claude/skills/beta/user.txt" ] || fail "$mode deleted unmanaged content"
  if [ -e "$H/.claude/skills/beta/beta" ]; then fail "$mode nested inside an unmanaged dir"; fi
  if [ -e "$H/.claude/skills/alpha" ]; then fail "$mode refusal left a partial install behind"; fi
done
ok "unmanaged dirs are refused before anything changes, in both modes (exit 2)"

H="$T/h7"; mkdir -p "$H"
ia --agents claude --skills alpha --global --copy >/dev/null
[ -f "$H/.claude/skills/alpha/$MA" ] || fail "copy mode did not stamp its marker"
ia --agents claude --skills alpha --global >/dev/null
[ -L "$H/.claude/skills/alpha" ] || fail "copy -> symlink did not replace the managed copy"
ia --agents claude --skills alpha --global --copy >/dev/null || fail "symlink -> copy refused its own link"
if [ -L "$H/.claude/skills/alpha" ] || [ ! -f "$H/.claude/skills/alpha/scripts/run.sh" ]; then fail "symlink -> copy did not produce a full copy"; fi
ok "mode switches replace our own link or copy, both directions"

H="$T/h8"; mkdir -p "$H/.claude/skills" "$T/foreign/alpha" "$T/other/skills/beta"
ln -s "$T/foreign/alpha" "$H/.claude/skills/alpha"; ln -s "$T/other/skills/beta" "$H/.claude/skills/beta"
for s in alpha beta; do
  rc=0; ia --agents claude --skills "$s" --global >/dev/null 2>&1 || rc=$?
  [ "$rc" = 2 ] || fail "foreign symlink for $s replaced (exit $rc, want 2)"
done
[ "$(readlink "$H/.claude/skills/alpha")" = "$T/foreign/alpha" ] || fail "foreign symlink was modified"
ln -s "$T/gone/skills/gamma" "$H/.claude/skills/gamma"
ia --agents claude --skills gamma --global >/dev/null 2>&1 || fail "dangling link from a moved clone not repaired"
[ "$(readlink "$H/.claude/skills/gamma")" = "$A/skills/gamma" ] || fail "dangling link not repointed"
ok "foreign symlinks are refused; a dangling link from a moved clone is repaired"

H="$T/h9"; mkdir -p "$H/.claude/skills/mine"; echo kept > "$H/.claude/skills/mine/SKILL.md"
ia --agents claude --skills alpha --global >/dev/null
ia --agents claude --skills beta --global --copy >/dev/null
mkdir -p "$H/.claude/skills/gamma"; echo kept > "$H/.claude/skills/gamma/SKILL.md"
ia --agents claude --global --uninstall >/dev/null 2>&1 || fail "uninstall exited non-zero"
if [ -e "$H/.claude/skills/alpha" ] || [ -e "$H/.claude/skills/beta" ]; then fail "uninstall left managed skills behind"; fi
if [ ! -f "$H/.claude/skills/mine/SKILL.md" ] || [ ! -f "$H/.claude/skills/gamma/SKILL.md" ]; then fail "uninstall removed unmanaged content"; fi
ok "uninstall removes only our links and copies"

H="$T/h10"; mkdir -p "$H"
expect_profile(){ rm -rf "$H/.claude"; ia --agents claude --global --profile "$1" >/dev/null || fail "--profile $1 exited non-zero"
  [ "$(listed "$H/.claude/skills")" = "$2" ] || fail "--profile $1 installed '$(listed "$H/.claude/skills")', want '$2'"; }
expect_profile small "alpha "
expect_profile big+one "alpha beta env-one gamma "
expect_profile big+both "alpha beta env-one env-two gamma "
expect_profile offline+big "alpha beta "
expect_profile offline+big+one "alpha beta delta env-one "
for bad in bogus one small+bogus small+big ""; do
  if ia --agents claude --global --profile "$bad" >/dev/null 2>&1; then fail "invalid --profile accepted: '$bad'"; fi
done
if ia --agents claude --global --profile small --skills alpha >/dev/null 2>&1; then fail "--profile together with --skills accepted"; fi
if ib --agents claude --global --profile small >/dev/null 2>&1; then fail "--profile accepted in a repository without profiles"; fi
ok "--profile installs exactly the listed set; modifiers drop and add as declared"

H="$T/h11"; mkdir -p "$H"
ib --agents claude --global >/dev/null
[ "$(listed "$H/.claude/skills")" = "rule-one rule-two " ] || fail "root layout: wrong set '$(listed "$H/.claude/skills")'"
if [ -L "$H/.claude/skills/rule-one" ] || [ ! -f "$H/.claude/skills/rule-one/SKILL.md" ]; then fail "default_mode=copy not honored"; fi
ib --agents claude --global --symlink >/dev/null
[ "$(readlink "$H/.claude/skills/rule-one")" = "$B/rule-one" ] || fail "root layout: symlink target wrong"
ib --agents claude --global --uninstall >/dev/null
[ -z "$(ls -A "$H/.claude/skills")" ] || fail "root layout: uninstall left content"
ok "root-level skills layout with default_mode=copy (docs/ and dot-dirs ignored)"

rc=0; HOME="$T/h12" bash "$I" --repo "$T" >/dev/null 2>"$T/e12" || rc=$?
if [ "$rc" = 0 ] || ! grep -q "installer.conf" "$T/e12"; then fail "missing installer.conf lacks a clear error"; fi
ok "missing installer.conf is reported"
echo "test-install: all checks passed"
