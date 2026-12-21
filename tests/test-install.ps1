#Requires -Version 5.1
# Regression gate for install.ps1: same contract as tests/test-install.sh, in throwaway project dirs.
$ErrorActionPreference = 'Stop'
$script:installer = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
$cand = Get-Command powershell.exe -ErrorAction SilentlyContinue
if (-not $cand) { $cand = Get-Command pwsh }
$script:exe = $cand.Source
$script:tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('skills-installer-ps1-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $script:tempRoot | Out-Null
function Fail([string]$m) { Write-Host "FAIL: $m"; exit 1 }
function New-Scratch([string]$name) {
  $d = Join-Path $script:tempRoot $name
  New-Item -ItemType Directory -Path $d | Out-Null
  return $d
}
function Invoke-Installer([string[]]$arglist, [string]$cwd) {
  $run = Start-Process -FilePath $script:exe -WorkingDirectory $cwd -Wait -PassThru -NoNewWindow `
    -RedirectStandardOutput (Join-Path $script:tempRoot 'stdout.log') `
    -RedirectStandardError (Join-Path $script:tempRoot 'stderr.log') `
    -ArgumentList (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script:installer) + $arglist)
  return $run.ExitCode
}
function Out-Text { Get-Content -LiteralPath (Join-Path $script:tempRoot 'stdout.log') -Raw }
function New-Skill([string]$root, [string]$name) {
  New-Item -ItemType Directory -Force -Path (Join-Path $root "$name/scripts") | Out-Null
  Set-Content -LiteralPath (Join-Path $root "$name/SKILL.md") -Value "---`nname: $name`ndescription: fixture`n---`nbody"
  Set-Content -LiteralPath (Join-Path $root "$name/scripts/run.txt") -Value 'hi'
}
function Get-Installed([string]$base) {
  (Get-ChildItem -LiteralPath $base -Directory | Select-Object -ExpandProperty Name | Sort-Object) -join ' '
}
try {
  # Fixture A: skills/ layout with a profile table. Fixture B: skills at the repository root.
  $A = New-Scratch 'repoA'
  foreach ($s in 'alpha', 'beta', 'gamma', 'delta', 'env-one') { New-Skill (Join-Path $A 'skills') $s }
  New-Item -ItemType Directory -Path (Join-Path $A 'skills/not-a-skill') | Out-Null
  New-Item -ItemType Directory -Path (Join-Path $A 'data') | Out-Null
  Set-Content -LiteralPath (Join-Path $A 'installer.conf') -Value "id=fixture-a`nskills_root=skills`nprofiles=data/profiles.tsv"
  Set-Content -LiteralPath (Join-Path $A 'data/profiles.tsv') -Value "level`tsmall`talpha`nlevel`tbig`talpha beta gamma`nplatform`tone`tenv-one`nmodifier`toffline`t-gamma +delta@platform"
  $B = New-Scratch 'repoB'
  foreach ($s in 'rule-one', 'rule-two') { New-Skill $B $s }
  Set-Content -LiteralPath (Join-Path $B 'installer.conf') -Value "id=fixture-b`nskills_root=."
  $ra = @('-Repo', $A); $rb = @('-Repo', $B)

  $p = New-Scratch 'c1'
  $rc = Invoke-Installer ($ra + @('-Agents', 'opencode,codex', '-Skills', 'alpha,beta', '-Project')) $p
  if ($rc -ne 0) { Fail "c1: comma-separated lists rejected (exit $rc)" }
  foreach ($d in '.opencode/skills/alpha', '.opencode/skills/beta', '.agents/skills/alpha', '.agents/skills/beta') {
    if (-not (Test-Path -LiteralPath (Join-Path $p "$d/scripts/run.txt"))) { Fail "c1: $d not installed" }
  }
  if (Test-Path -LiteralPath (Join-Path $p '.opencode/skills/alpha/.fixture-a-installed')) { Fail 'c1: marker file written into a copy' }
  if (-not (Test-Path -LiteralPath (Join-Path $p '.opencode/skills/.fixture-a-manifest.tsv'))) { Fail 'c1: manifest missing' }
  $rc = Invoke-Installer ($ra + @('-Agents', 'opencode,codex', '-Skills', 'alpha,beta', '-Project')) $p
  if ($rc -ne 0) { Fail "c1: second run exit $rc" }
  $rc = Invoke-Installer (@('doctor') + $ra + @('-Agents', 'opencode,codex', '-Skills', 'alpha,beta', '-Project')) $p
  if ($rc -ne 0) { Fail "c1: doctor unhealthy after install (exit $rc)" }
  Write-Output 'ok: lists through -File, clean copies, manifest, idempotent, doctor healthy'

  $p = New-Scratch 'c2'
  $t = Join-Path $p '.opencode/skills/beta'
  New-Item -ItemType Directory -Path $t | Out-Null
  Set-Content -LiteralPath (Join-Path $t 'user.txt') -Value 'keep'
  $rc = Invoke-Installer ($ra + @('-Agents', 'opencode', '-Skills', 'alpha,beta', '-Project')) $p
  if ($rc -ne 2) { Fail "c2: expected refusal exit 2, got $rc" }
  if (-not (Test-Path -LiteralPath (Join-Path $t 'user.txt'))) { Fail 'c2: unmanaged content deleted' }
  if (Test-Path -LiteralPath (Join-Path $p '.opencode/skills/alpha')) { Fail 'c2: refusal left a partial install behind' }
  Write-Output 'ok: unmanaged directories are refused before anything changes (exit 2)'

  $p = New-Scratch 'c3'
  foreach ($bad in @(@('-Agents', 'bogus'), @('-Agents', 'opencode', '-Skills', 'nosuch'), @('-Agents', 'opencode', '-Skills', 'not-a-skill'))) {
    if ((Invoke-Installer ($ra + $bad + @('-Project')) $p) -eq 0) { Fail "c3: invalid input accepted: $($bad -join ' ')" }
  }
  if (@(Get-ChildItem -LiteralPath $p -Force).Count -ne 0) { Fail 'c3: rejected input wrote to disk' }
  Write-Output 'ok: invalid agent or skill rejected, nothing written'

  $p = New-Scratch 'c4'
  $base = Join-Path $p '.opencode/skills'
  $null = Invoke-Installer ($ra + @('-Agents', 'opencode', '-Skills', 'alpha,beta', '-Project')) $p
  Add-Content -LiteralPath (Join-Path $base 'alpha/SKILL.md') -Value 'local edit'
  Set-Content -LiteralPath (Join-Path $base 'beta/added-by-user.txt') -Value 'x'
  $rc = Invoke-Installer ($ra + @('-Agents', 'opencode', '-Skills', 'alpha,beta', '-Project')) $p
  if ($rc -ne 2) { Fail "c4: drifted copies: exit $rc, want 2" }
  if ((Out-Text) -notmatch 'DRIFTED') { Fail 'c4: drift not reported' }
  if ((Get-Content -LiteralPath (Join-Path $base 'alpha/SKILL.md') -Raw) -notmatch 'local edit') { Fail 'c4: local edit overwritten without -Force' }
  $rc = Invoke-Installer (@('doctor') + $ra + @('-Agents', 'opencode', '-Skills', 'alpha', '-Project')) $p
  if ($rc -ne 1) { Fail "c4: doctor did not flag drift (exit $rc)" }
  $rc = Invoke-Installer (@('uninstall') + $ra + @('-Agents', 'opencode', '-Project')) $p
  if (-not (Test-Path -LiteralPath (Join-Path $base 'alpha/SKILL.md'))) { Fail 'c4: uninstall removed a drifted copy' }
  $rc = Invoke-Installer ($ra + @('-Agents', 'opencode', '-Skills', 'alpha,beta', '-Project', '-Force')) $p
  if ($rc -ne 0) { Fail "c4: -Force exit $rc" }
  if ((Get-Content -LiteralPath (Join-Path $base 'alpha/SKILL.md') -Raw) -match 'local edit') { Fail 'c4: -Force did not restore the copy' }
  if (Test-Path -LiteralPath (Join-Path $base 'beta/added-by-user.txt')) { Fail 'c4: -Force left a user-added file' }
  $rc = Invoke-Installer ($ra + @('-Agents', 'opencode', '-Project', '-Uninstall')) $p
  if (@(Get-ChildItem -LiteralPath $base -Force).Count -ne 0) { Fail 'c4: clean uninstall left files or its manifest behind' }
  Write-Output 'ok: drift is reported and kept (exit 2), -Force overwrites, uninstall is clean'

  $p = New-Scratch 'c5'
  $base = Join-Path $p '.claude/skills'
  foreach ($case in @(@('small', 'alpha'), @('big+one', 'alpha beta env-one gamma'), @('offline+big', 'alpha beta'), @('offline+big+one', 'alpha beta delta env-one'))) {
    if (Test-Path -LiteralPath $base) { Remove-Item -LiteralPath $base -Recurse -Force }
    $rc = Invoke-Installer ($ra + @('-Agents', 'claude', '-Profile', $case[0], '-Project')) $p
    if ($rc -ne 0) { Fail "c5: -Profile $($case[0]) exit $rc" }
    $got = Get-Installed $base
    if ($got -ne $case[1]) { Fail "c5: -Profile $($case[0]) installed '$got', want '$($case[1])'" }
  }
  foreach ($bad in 'bogus', 'one', 'small+big') {
    if ((Invoke-Installer ($ra + @('-Agents', 'claude', '-Profile', $bad, '-Project')) $p) -eq 0) { Fail "c5: invalid profile accepted: $bad" }
  }
  if ((Invoke-Installer ($rb + @('-Agents', 'claude', '-Profile', 'small', '-Project')) $p) -eq 0) { Fail 'c5: profile accepted without a profile table' }
  Write-Output 'ok: -Profile installs exactly the listed set; modifiers drop and add as declared'

  $p = New-Scratch 'c6'
  $rc = Invoke-Installer ($rb + @('-Agents', 'claude', '-Project')) $p
  if ($rc -ne 0) { Fail "c6: root layout exit $rc" }
  if ((Get-Installed (Join-Path $p '.claude/skills')) -ne 'rule-one rule-two') { Fail 'c6: root layout installed the wrong set' }
  $rc = Invoke-Installer ($rb + @('-Agents', 'claude', '-Project', '-DryRun', '-Uninstall')) $p
  if (-not (Test-Path -LiteralPath (Join-Path $p '.claude/skills/rule-one'))) { Fail 'c6: -DryRun removed files' }
  Write-Output 'ok: root-level skills layout; -DryRun writes nothing'

  $p = New-Scratch 'c7'
  $base = Join-Path $p '.claude/skills'
  New-Item -ItemType Directory -Force -Path $base | Out-Null
  Copy-Item -LiteralPath (Join-Path $A 'skills/alpha') -Destination (Join-Path $base 'alpha') -Recurse
  Copy-Item -LiteralPath (Join-Path $A 'skills/beta') -Destination (Join-Path $base 'beta') -Recurse
  foreach ($s in 'alpha', 'beta') { Set-Content -LiteralPath (Join-Path $base "$s/.fixture-a-installed") -Value '' }
  Add-Content -LiteralPath (Join-Path $base 'beta/SKILL.md') -Value 'local edit'
  $rc = Invoke-Installer ($ra + @('-Agents', 'claude', '-Skills', 'alpha,beta', '-Project')) $p
  if ($rc -ne 2) { Fail "c7: legacy marker copies: exit $rc, want 2" }
  if (Test-Path -LiteralPath (Join-Path $base 'alpha/.fixture-a-installed')) { Fail 'c7: identical legacy copy not adopted' }
  if ((Get-Content -LiteralPath (Join-Path $base 'beta/SKILL.md') -Raw) -notmatch 'local edit') { Fail 'c7: edited legacy copy overwritten' }
  Write-Output 'ok: legacy marker copies: adopted when identical, drifted when edited'

  # A repository reached through a provider-qualified path, which is how PowerShell reports UNC locations.
  $p = New-Scratch 'c8'
  $base = Join-Path $p '.claude/skills'
  New-Item -ItemType Directory -Force -Path $base | Out-Null
  Copy-Item -LiteralPath (Join-Path $A 'skills/alpha') -Destination (Join-Path $base 'alpha') -Recurse
  Set-Content -LiteralPath (Join-Path $base 'alpha/.fixture-a-installed') -Value ''
  $rc = Invoke-Installer @('-Repo', "Microsoft.PowerShell.Core\FileSystem::$A", '-Agents', 'claude', '-Skills', 'alpha', '-Project') $p
  if ($rc -ne 0) { Fail "c8: provider-qualified repository path: exit $rc" }
  if (Test-Path -LiteralPath (Join-Path $base 'alpha/.fixture-a-installed')) { Fail 'c8: legacy copy not adopted' }
  Write-Output 'ok: a provider-qualified (UNC-style) repository path is handled'

  $p = New-Scratch 'c9'
  $base = Join-Path $p '.claude/skills'
  $null = Invoke-Installer ($rb + @('-Agents', 'claude', '-Project')) $p
  Remove-Item -LiteralPath (Join-Path $base 'rule-one') -Recurse -Force
  New-Item -ItemType Directory -Path (Join-Path $base 'rule-one') | Out-Null
  $rc = Invoke-Installer (@('doctor') + $rb + @('-Agents', 'claude', '-Project')) $p
  if ($rc -ne 1 -or (Out-Text) -notmatch 'MISSING') { Fail "c9: emptied copy not reported as MISSING (exit $rc)" }
  $rc = Invoke-Installer ($rb + @('-Agents', 'claude', '-Project')) $p
  if ($rc -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $base 'rule-one/SKILL.md'))) { Fail "c9: emptied copy not restored (exit $rc)" }
  Write-Output 'ok: a tracked copy with no files left is restored by install'

  $p = New-Scratch 'c10'
  $base = Join-Path $p '.claude/skills'
  New-Item -ItemType Directory -Force -Path $base | Out-Null
  $linked = $true
  try { New-Item -ItemType SymbolicLink -Path (Join-Path $base 'alpha') -Target (Join-Path $A 'skills/alpha') -ErrorAction Stop | Out-Null } catch { $linked = $false }
  if ($linked) {
    $rc = Invoke-Installer ($ra + @('-Agents', 'claude', '-Skills', 'alpha', '-Project', '-Force')) $p
    if ($rc -ne 2) { Fail "c10: a symlink target must be refused (exit $rc, want 2)" }
    if (-not (Test-Path -LiteralPath (Join-Path $A 'skills/alpha/SKILL.md'))) { Fail 'c10: the link target was deleted' }
    Write-Output 'ok: a symlinked target is refused and what it points to is untouched'
  } else {
    Write-Output 'NOT VERIFIED: cannot create symlinks here (needs developer mode or admin rights)'
  }

  Write-Output 'test-install-ps1: all checks passed'
} finally {
  Remove-Item -LiteralPath $script:tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
