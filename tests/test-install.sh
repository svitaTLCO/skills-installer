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
printf 'id=fixture-b\nskills_root=.\ndefault_mode=copy\nlegacy_manifest_dir=.config/fixture-b-old\nopencode_global_dir=.agents/skills\n' > "$B/installer.conf"
MA=.fixture-a-installed
ia(){ HOME="$H" bash "$I" --repo "$A" "$@"; }
ib(){ HOME="$H" bash "$I" --repo "$B" "$@"; }
listed(){ find "$1" -mindepth 1 -maxdepth 1 ! -name '.*' -exec basename {} \; | sort | tr '\n' ' '; }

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
grep -q "^alpha	copy	" "$H/.claude/skills/.fixture-a-manifest.tsv" || fail "copy not recorded in the manifest"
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

H="$T/h13"; mkdir -p "$H"; D="$H/.claude/skills"
ia --agents claude --skills alpha,beta --global --copy >/dev/null
if [ -e "$D/alpha/$MA" ]; then fail "copies must be clean: marker file still written"; fi
[ "$(wc -l < "$D/.fixture-a-manifest.tsv")" = 2 ] || fail "manifest does not list the two copies"
ia --agents claude --skills alpha,beta --global doctor >/dev/null || fail "doctor unhealthy after a fresh install"
echo "local edit" >> "$D/alpha/SKILL.md"
rc=0; ia --agents claude --skills alpha,beta --global --copy >"$T/o13" 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "locally modified copy: exit $rc, want 2"
grep -q "DRIFTED.*alpha" "$T/o13" || fail "locally modified copy not reported as DRIFTED"
grep -q "local edit" "$D/alpha/SKILL.md" || fail "local edit overwritten without --force"
rc=0; ia --agents claude --skills alpha --global doctor >/dev/null 2>&1 || rc=$?
[ "$rc" = 1 ] || fail "doctor did not flag the drifted copy (exit $rc, want 1)"
rc=0; ia --agents claude --skills alpha --global >/dev/null 2>&1 || rc=$?
if [ "$rc" != 2 ] || [ -L "$D/alpha" ]; then fail "mode switch replaced a drifted copy without --force"; fi
echo extra > "$D/beta/added-by-user.txt"
rc=0; ia --agents claude --skills beta --global --copy >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "a file added inside a managed copy is not treated as drift"
ia --agents claude --skills alpha,beta --global --copy --force >/dev/null || fail "--force exited non-zero"
if grep -q "local edit" "$D/alpha/SKILL.md" || [ -e "$D/beta/added-by-user.txt" ]; then fail "--force did not restore the copies"; fi
rm "$D/alpha/scripts/run.sh"
ia --agents claude --skills alpha --global --copy >/dev/null 2>&1 || true
ia --agents claude --skills alpha --global --copy --force >/dev/null
[ -f "$D/alpha/scripts/run.sh" ] || fail "missing file not restored"
ok "copies are tracked by hash: drift is reported (exit 2), kept, and overwritten only with --force"

H="$T/h14"; mkdir -p "$H"; D="$H/.claude/skills"
ia --agents claude --skills alpha,beta --global --copy >/dev/null
echo "local edit" >> "$D/alpha/SKILL.md"
ia --agents claude --global --uninstall >"$T/o14" 2>&1 || fail "uninstall exited non-zero"
if [ -e "$D/beta" ] || [ ! -f "$D/alpha/SKILL.md" ]; then fail "uninstall must remove intact copies and keep drifted ones"; fi
[ "$(wc -l < "$D/.fixture-a-manifest.tsv")" = 1 ] || fail "kept copy is no longer tracked"
ia --agents claude --skills alpha --global --copy --force >/dev/null || fail "--force reinstall over a kept copy refused"
ia --agents claude --global --uninstall >/dev/null 2>&1
if [ -e "$D/alpha" ] || [ -e "$D/.fixture-a-manifest.tsv" ]; then fail "clean uninstall left files or its manifest behind"; fi
ok "uninstall keeps drifted copies tracked; a clean uninstall leaves nothing"

H="$T/h15"; mkdir -p "$H"
ia --agents claude --global --dry-run >"$T/o15" 2>&1 || fail "--dry-run exited non-zero"
if [ -e "$H/.claude" ]; then fail "--dry-run wrote to disk"; fi
grep -q "would install" "$T/o15" || fail "--dry-run does not say what it would do"
ok "--dry-run writes nothing"

H="$T/h16"; mkdir -p "$H/.claude/skills"; D="$H/.claude/skills"
cp -r "$A/skills/alpha" "$D/alpha"; touch "$D/alpha/$MA"
cp -r "$A/skills/beta" "$D/beta"; touch "$D/beta/$MA"; echo "local edit" >> "$D/beta/SKILL.md"
rc=0; ia --agents claude --skills alpha,beta --global --copy >"$T/o16" 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "legacy marker copies: exit $rc, want 2 (one drifted)"
if [ -e "$D/alpha/$MA" ] || ! grep -q "^alpha" "$D/.fixture-a-manifest.tsv"; then fail "identical legacy copy not adopted into the manifest"; fi
grep -q "local edit" "$D/beta/SKILL.md" || fail "edited legacy copy overwritten without --force"
grep -q "DRIFTED.*beta differs from the current skill" "$T/o16" || fail "legacy copy that differs is not described as such"
rc=0; ia --agents claude --skills beta --global --copy >"$T/o16" 2>&1 || rc=$?
grep -q "differs from the current skill" "$T/o16" || fail "legacy copy described as locally modified on the second run"
ok "legacy marker copies: adopted when identical, reported as drifted when edited"

H="$T/h 17 space"; mkdir -p "$H"
ia --agents claude,opencode --skills alpha --global --copy >/dev/null || fail "HOME with spaces: install failed"
if [ ! -f "$H/.claude/skills/alpha/SKILL.md" ] || [ ! -f "$H/.config/opencode/skills/alpha/SKILL.md" ]; then fail "HOME with spaces: targets missing"; fi
ia --agents claude,opencode --global doctor --skills alpha >/dev/null || fail "HOME with spaces: doctor unhealthy"
ia --agents claude,opencode --global --uninstall >/dev/null
if [ -e "$H/.claude/skills/alpha" ]; then fail "HOME with spaces: uninstall left content"; fi
ok "paths with spaces are handled"

# Copies made by an older installer that kept "<skill> TAB <path>/SKILL.md TAB <sha256>" lines under HOME.
H="$T/h18"; D="$H/.agents/skills"; L="$H/.config/fixture-b-old"; mkdir -p "$D/rule-one" "$D/rule-two" "$L"
cp "$B/rule-one/SKILL.md" "$D/rule-one/"; cp "$B/rule-two/SKILL.md" "$D/rule-two/"
h1=$(sha256sum "$D/rule-one/SKILL.md" | cut -d' ' -f1); h2=$(sha256sum "$D/rule-two/SKILL.md" | cut -d' ' -f1)
printf '%s\t%s\t%s\n' rule-one "$D/rule-one/SKILL.md" "$h1" rule-two "$D/rule-two/SKILL.md" "$h2" > "$L/opencode.manifest.tsv"
echo "local edit" >> "$D/rule-two/SKILL.md"
rc=0; ib --agents codex --global >"$T/o18" 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "legacy manifest: exit $rc, want 2 (one drifted, none foreign)"
grep -q "^rule-one	copy	" "$D/.fixture-b-manifest.tsv" || fail "legacy manifest: intact copy not adopted"
grep -q "local edit" "$D/rule-two/SKILL.md" || fail "legacy manifest: edited copy overwritten without --force"
ib --agents codex --global --force >/dev/null || fail "legacy manifest: --force refused"
if [ -e "$L" ]; then fail "legacy manifest not retired after migration"; fi
ok "copies recorded by an older hash manifest are migrated: adopted when intact, drifted when edited"

H="$T/h19"; mkdir -p "$H" "$T/proj19"
ib --agents opencode --global >/dev/null
if [ ! -f "$H/.agents/skills/rule-one/SKILL.md" ] || [ -e "$H/.config/opencode" ]; then fail "opencode_global_dir not honored"; fi
(cd "$T/proj19" && ib --agents opencode --project >/dev/null)
[ -f "$T/proj19/.opencode/skills/rule-one/SKILL.md" ] || fail "opencode_global_dir must not change the project path"
ok "opencode_global_dir overrides the global OpenCode destination only"

H="$T/h20"; mkdir -p "$H"; D="$H/.agents/skills"
ib --agents codex --global >/dev/null
rm "$D/rule-one/SKILL.md"
rc=0; ib --agents codex --global doctor >"$T/o20" 2>&1 || rc=$?
if [ "$rc" != 1 ] || ! grep -q "MISSING.*rule-one" "$T/o20"; then fail "emptied copy not reported as MISSING by doctor"; fi
ib --agents codex --global >/dev/null || fail "emptied copy not restored by a plain install"
[ -f "$D/rule-one/SKILL.md" ] || fail "emptied copy still empty after install"
rm "$D/rule-one/SKILL.md"
ib --agents codex --global --uninstall >/dev/null
if [ -e "$D/rule-one" ] || [ -e "$D/.fixture-b-manifest.tsv" ]; then fail "uninstall left an emptied copy or its record behind"; fi
ok "a tracked copy with no files left is restored by install and removed by uninstall"

rc=0; HOME="$T/h12" bash "$I" --repo "$T" >/dev/null 2>"$T/e12" || rc=$?
if [ "$rc" = 0 ] || ! grep -q "installer.conf" "$T/e12"; then fail "missing installer.conf lacks a clear error"; fi
ok "missing installer.conf is reported"
echo "test-install: all checks passed"
