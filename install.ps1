#Requires -Version 5.1
# skills-installer for Windows PowerShell 5.1 and pwsh. Same contract as install.sh, copy mode only
# (symlinks need developer mode or admin rights on Windows).
# Usage: powershell -ExecutionPolicy Bypass -File install.ps1 [install|uninstall|doctor] [-Repo DIR]
#          [-Agents a[,b]] [-Skills s[,t] | -Profile P] [-Project] [-Force] [-DryRun] [-Uninstall]
# The consumer repository is the nearest parent holding installer.conf (or -Repo DIR); its keys are
# documented in install.sh. Exit codes: 0 ok; 1 usage error or doctor found problems; 2 an unmanaged
# target was refused (nothing changed) or a locally modified copy was skipped (rerun with -Force).
param(
  [Parameter(Position = 0)][ValidateSet('install', 'uninstall', 'doctor')][string]$Action = 'install',
  [string]$Repo = '', [string[]]$Agents = @(), [string[]]$Skills = @(), [string]$Profile = '',
  [switch]$Project, [switch]$Force, [switch]$DryRun, [switch]$Uninstall)
$ErrorActionPreference = 'Stop'
if ($Uninstall) { $Action = 'uninstall' }
# With -File a list like a,b arrives as one string: split it here.
$Agents = @($Agents | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
$Skills = @($Skills | ForEach-Object { $_ -split ',' } | Where-Object { $_ })

if (-not $Repo) {
  $d = $PSScriptRoot
  while ($d -and -not (Test-Path -LiteralPath (Join-Path $d 'installer.conf'))) { $d = Split-Path $d -Parent }
  $Repo = $d
}
# ProviderPath, not Path: on a UNC location (a WSL share, a network drive) Path carries a provider prefix.
if ($Repo -and (Test-Path -LiteralPath $Repo)) { $Repo = (Resolve-Path -LiteralPath $Repo).ProviderPath }
if (-not $Repo -or -not (Test-Path -LiteralPath (Join-Path $Repo 'installer.conf'))) {
  throw "installer.conf not found above $PSScriptRoot; pass -Repo DIR"
}
$conf = @{}
foreach ($line in Get-Content -LiteralPath (Join-Path $Repo 'installer.conf')) {
  $i = $line.IndexOf('=')
  if ($i -gt 0 -and -not $line.StartsWith('#')) { $conf[$line.Substring(0, $i)] = $line.Substring($i + 1) }
}
$id = $conf['id']
if (-not $id) { throw 'installer.conf: id is required' }
$skillsRoot = if ($conf['skills_root']) { $conf['skills_root'] } else { 'skills' }
$src = Join-Path $Repo $skillsRoot
if (-not (Test-Path -LiteralPath $src -PathType Container)) { throw "installer.conf: skills_root not found: $skillsRoot" }
$src = (Resolve-Path -LiteralPath $src).ProviderPath
$legacyMarker = ".$id-installed"

$all = @('opencode', 'claude-code', 'codex', 'pi', 'cursor', 'aider')
function Test-AgentPresent($bin, $dir) {
  [bool](Get-Command $bin -ErrorAction SilentlyContinue) -or ($dir -ne '' -and (Test-Path (Join-Path $HOME $dir)))
}
$agentList = @(foreach ($a in $Agents) {
  if ($a -eq 'claude') { $a = 'claude-code' }
  if ($all -notcontains $a) { throw "unknown agent: $a (valid: $($all -join ', '))" }
  $a
})
if (-not $agentList) {
  $pairs = @(
    @('opencode', '.config/opencode'), @('claude-code', '.claude'), @('codex', '.codex'),
    @('pi', '.pi'), @('cursor', '.cursor'), @('aider', '.aider.conf.yml'))
  $agentList = @(foreach ($p in $pairs) { if (Test-AgentPresent $p[0] $p[1]) { $p[0] } })
}
if (-not $agentList) { $agentList = $all }

$known = @(Get-ChildItem -LiteralPath $src -Directory |
  Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') -PathType Leaf } |
  Select-Object -ExpandProperty Name)
if ($Profile) {
  if ($Skills) { throw '-Profile and -Skills are mutually exclusive' }
  if (-not $conf['profiles'] -or -not (Test-Path -LiteralPath (Join-Path $Repo $conf['profiles']))) { throw 'this repository defines no profiles' }
  $rows = @(Get-Content -LiteralPath (Join-Path $Repo $conf['profiles']) |
    Where-Object { $_ -and -not $_.StartsWith('#') } | ForEach-Object { , ($_ -split "`t") })
  $levelSet = @(); $platformSet = @(); $mods = @(); $nLevel = 0; $nPlatform = 0
  foreach ($tok in ($Profile -split '\+')) {
    $row = $rows | Where-Object { $_[1] -ceq $tok } | Select-Object -First 1
    if (-not $row) { throw "unknown profile part: $tok (use [<modifier>+]<level>[+<platform>])" }
    $names = @($row[2] -split ' ' | Where-Object { $_ })
    switch ($row[0]) {
      'level' { $levelSet = $names; $nLevel++ }
      'platform' { $platformSet = $names; $nPlatform++ }
      'modifier' { $mods += $names }
      default { throw "unknown profile part: $tok" }
    }
  }
  if ($nLevel -ne 1 -or $nPlatform -gt 1) { throw 'profile needs exactly one level and at most one platform: [<modifier>+]<level>[+<platform>]' }
  $skillList = @($levelSet) + @($platformSet)
  # A modifier lists edits: -name drops a skill, +name adds it, +name@platform adds it only with a platform.
  foreach ($m in $mods) {
    if ($m.StartsWith('-')) { $skillList = @($skillList | Where-Object { $_ -ne $m.Substring(1) }) }
    elseif ($m.EndsWith('@platform')) {
      $name = $m.Substring(1, $m.Length - 10)
      if ($nPlatform -eq 1 -and $skillList -notcontains $name) { $skillList += $name }
    }
    elseif ($m.StartsWith('+')) { if ($skillList -notcontains $m.Substring(1)) { $skillList += $m.Substring(1) } }
  }
} elseif (-not $Skills) {
  $skillList = $known
} else {
  $skillList = $Skills
}
foreach ($s in $skillList) {
  if ($known -notcontains $s) { throw "unknown skill: $s (valid: $($known -join ', '))" }
}

$scope = if ($Project) { 'project' } else { 'global' }
$root = if ($Project) { (Get-Location).ProviderPath } else { $HOME }
$opencodeGlobal = if ($conf['opencode_global_dir']) { $conf['opencode_global_dir'] } else { '.config/opencode/skills' }
function Get-SkillBase($agent) {
  switch ($agent) {
    'opencode' { if ($Project) { Join-Path $root '.opencode/skills' } else { Join-Path $HOME $opencodeGlobal } }
    'claude-code' { Join-Path $root '.claude/skills' }
    default { Join-Path $root '.agents/skills' }
  }
}
$bases = @($agentList | ForEach-Object { Get-SkillBase $_ } | Sort-Object -Unique)

# Digest of a directory tree: relative file names and contents, the legacy marker excluded.
function Get-TreeHash($dir) {
  $full = (Resolve-Path -LiteralPath $dir).ProviderPath
  $parts = foreach ($f in (Get-ChildItem -LiteralPath $full -Recurse -File -Force | Where-Object { $_.Name -ne $legacyMarker })) {
    $rel = $f.FullName.Substring($full.Length).TrimStart('\', '/').Replace('\', '/')
    "$rel`n$((Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash)"
  }
  $text = (@($parts) | Sort-Object) -join "`n"
  $sha = [System.Security.Cryptography.SHA256]::Create()
  ([System.BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($text)))).Replace('-', '').ToLower()
}
# Manifest: one "<skill> TAB copy TAB <tree hash>" line per installed skill, next to the skills.
function Get-ManifestPath($base) { Join-Path $base ".$id-manifest.tsv" }
function Read-Manifest($base) {
  $m = @{}
  $path = Get-ManifestPath $base
  if (Test-Path -LiteralPath $path) {
    foreach ($line in Get-Content -LiteralPath $path) { $c = $line -split "`t"; if ($c.Count -ge 3) { $m[$c[0]] = $c[2] } }
  }
  $m
}
function Write-Manifest($base, $m) {
  $path = Get-ManifestPath $base
  if ($m.Count -eq 0) { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }; return }
  $lines = foreach ($k in ($m.Keys | Sort-Object)) { "$k`tcopy`t$($m[$k])" }
  [System.IO.File]::WriteAllText($path, (($lines -join "`n") + "`n"))
}
# absent | ours | gone | drifted | foreign. gone: a tracked copy with no files left, so install restores it.
function Get-State($base, $skill, $m) {
  $t = Join-Path $base $skill
  if (-not (Test-Path -LiteralPath $t)) { return 'absent' }
  if (-not (Test-Path -LiteralPath $t -PathType Container)) { return 'foreign' }
  # Links are install.sh's business: this script only makes copies, and removing a link recursively
  # could delete what it points to.
  if ((Get-Item -LiteralPath $t -Force).Attributes -band [System.IO.FileAttributes]::ReparsePoint) { return 'foreign' }
  if ($m.ContainsKey($skill)) {
    if (-not (Get-ChildItem -LiteralPath $t -Recurse -File -Force | Select-Object -First 1)) { return 'gone' }
    if ($m[$skill] -eq (Get-TreeHash $t)) { return 'ours' } else { return 'drifted' }
  }
  if (Test-Path -LiteralPath (Join-Path $t $legacyMarker) -PathType Leaf) {
    # Copy made by an older installer: no recorded hash, so it is ours only if untouched.
    if ((Get-TreeHash $t) -eq (Get-TreeHash (Join-Path $src $skill))) { return 'ours' } else { return 'drifted' }
  }
  'foreign'
}

$n = 0; $skipped = 0; $bad = 0
if ($Action -eq 'doctor') {
  foreach ($base in $bases) {
    $m = Read-Manifest $base
    foreach ($s in $skillList) {
      $st = Get-State $base $s $m
      $label = @{ ours = 'OK      '; absent = 'MISSING '; gone = 'MISSING '; drifted = 'DRIFTED '; foreign = 'FOREIGN ' }[$st]
      Write-Output "$label $(Join-Path $base $s)"
      if ($st -ne 'ours') { $bad++ }
    }
  }
  if ($bad -gt 0) { Write-Output "doctor: $bad problem(s)"; exit 1 }
  Write-Output 'doctor: healthy'; exit 0
}
if ($Action -eq 'uninstall') {
  foreach ($base in $bases) {
    $m = Read-Manifest $base
    foreach ($s in $skillList) {
      $dst = Join-Path $base $s
      switch (Get-State $base $s $m) {
        { $_ -in 'ours', 'gone' } {
          if ($DryRun) { Write-Output "would remove $dst" }
          else { Remove-Item -LiteralPath $dst -Recurse -Force; $m.Remove($s); Write-Output "removed $dst" }
          $n++
        }
        'drifted' {
          Write-Output "kept $dst (modified since install; still tracked: install -Force overwrites it)"
          if (-not $DryRun -and -not $m.ContainsKey($s)) { $m[$s] = 'legacy' }
        }
        'foreign' { Write-Output "kept unmanaged $dst" }
      }
    }
    if (-not $DryRun -and (Test-Path -LiteralPath $base)) { Write-Manifest $base $m }
  }
  Write-Output "uninstalled $n skill(s) from $($bases.Count) path(s) for agents: $($agentList -join ', ')"
  exit 0
}
foreach ($base in $bases) {
  $m = Read-Manifest $base
  foreach ($s in $skillList) {
    if ((Get-State $base $s $m) -eq 'foreign') {
      & { $ErrorActionPreference = 'Continue'; Write-Error "refusing to replace unmanaged $(Join-Path $base $s); move it aside or remove it explicitly first" }
      exit 2
    }
  }
}
foreach ($base in $bases) {
  if (-not $DryRun) { New-Item -ItemType Directory -Force -Path $base | Out-Null }
  $m = Read-Manifest $base
  foreach ($s in $skillList) {
    $dst = Join-Path $base $s
    $st = Get-State $base $s $m
    if ($st -eq 'drifted' -and -not $Force) {
      if (-not $m.ContainsKey($s) -or $m[$s] -eq 'legacy') {
        # No hash was recorded at install time, so an edit and an outdated copy look the same.
        Write-Output "DRIFTED  $dst differs from the current skill (edited, or installed from an older version); rerun with -Force to replace it"
      } else {
        Write-Output "DRIFTED  $dst was modified locally; rerun with -Force to overwrite"
      }
      if (-not $DryRun -and -not $m.ContainsKey($s)) { $m[$s] = 'legacy' }
      $skipped++; continue
    }
    if ($DryRun) { Write-Output "would install [$scope/copy] $dst"; $n++; continue }
    if ($st -ne 'absent') { Remove-Item -LiteralPath $dst -Recurse -Force }
    Copy-Item -LiteralPath (Join-Path $src $s) -Destination $dst -Recurse
    $m[$s] = Get-TreeHash $dst
    $n++
    Write-Output "-> [$scope/copy] $dst"
  }
  if (-not $DryRun) { Write-Manifest $base $m }
}
Write-Output "installed $n skill(s) into $($bases.Count) path(s) for agents: $($agentList -join ', ')"
if ($skipped -gt 0) { Write-Output "$skipped skill(s) skipped because of local modifications"; exit 2 }
