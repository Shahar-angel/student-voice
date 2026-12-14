# Privacy scanner shared by the Stop hook (-Staged), the pre-push gate (-Range) and the test suite (-All).
# Looks for keys/tokens, passwords, e-mail addresses outside config/privacy-allow.txt, Israeli mobile numbers, Google file links, Google deployment ids,
# blocked file names, and the literals listed in the git-ignored config/private-strings.local.txt.
# Prints one Hebrew line per hit: "<rule> : <file>". It NEVER prints the matched value.
# Exit 0 = clean, 1 = at least one hit, 2 = bad usage.
#   -Staged        added lines of `git diff --cached`
#   -Range <revs>  every commit in the range, one by one (a secret added and then removed is still caught)
#   -All           all lines of all tracked files in the working tree
param([string]$Root = '', [switch]$Staged, [string]$Range = '', [switch]$All)
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
$utf8 = New-Object Text.UTF8Encoding($false)
if (-not $Root) { $Root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')) }
if (-not ($Staged -or $Range -or $All)) { Write-Output 'שימוש: privacy-scan.ps1 -Root <dir> (-Staged | -Range <revs> | -All)'; exit 2 }

function Git { & git.exe -C $Root -c core.quotepath=false -c i18n.logOutputEncoding=utf-8 @args 2>$null }

# --- rules ---
$tokenPatterns = @(
  'sk-ant-[A-Za-z0-9_\-]{20,}', 'ghp_[A-Za-z0-9]{20,}', 'gho_[A-Za-z0-9]{20,}', 'github_pat_[A-Za-z0-9_]{20,}',
  'AKIA[0-9A-Z]{16}', 'AIza[0-9A-Za-z_\-]{35}', '-----BEGIN [A-Z ]*PRIVATE KEY', 'xox[bp]-[A-Za-z0-9-]{10,}',
  'ya29\.[A-Za-z0-9_\-]{10,}', 'GOCSPX-[A-Za-z0-9_\-]{10,}',
  '(refresh_token|client_secret)["'']?\s*[:=]\s*["'']?[A-Za-z0-9_\-./~+]{6,}'
)
$passwordPattern = '(?i)(password|passwd|passcode|pwd|סיסמה|סיסמא)["'']?\s*[:=]\s*["''][^"''\s+]{4,}["'']|[?&]pwd=[^&\s]|(password|passwd|passcode|סיסמה|סיסמא)\s*[:=]\s*(?=[^\s"''<>+]*\d)[^\s"''<>+]{6,}'
$emailPattern = '(?<![A-Za-z0-9._%+\-])[A-Za-z0-9._%+\-]+@([A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,})'
$phonePattern = '(?<!\d)05\d-?\d{7}(?!\d)'
$linkPattern = 'docs\.google\.com/spreadsheets/d/|drive\.google\.com/drive/folders/'
# a real deployment id or script project link: the repository is public, so live addresses stay in Script properties and the git-ignored config
$deployPattern = 'AKfycb[A-Za-z0-9_\-]{30,}|script\.google\.com/(u/\d+/)?home/projects/[A-Za-z0-9_\-]{20,}'
$blockedName = '(?i)(^|/)\.env[^/]*$|\.(pem|key|p12|csv|xlsx|sqlite|zip)$|(^|/)\.clasp\.json$|(^|/)\.clasprc\.json$|(^|/)credentials[^/]*$|^backups/'

$allow = @{}
$af = Join-Path $Root 'config/privacy-allow.txt'
if (Test-Path -LiteralPath $af) {
  foreach ($l in [IO.File]::ReadAllLines($af, $utf8)) { $t = $l.Trim().ToLowerInvariant(); if ($t -and -not $t.StartsWith('#')) { $allow[$t] = $true } }
}
$private = @()
$pf = Join-Path $Root 'config/private-strings.local.txt'
if (Test-Path -LiteralPath $pf) { $private = @([IO.File]::ReadAllLines($pf, $utf8) | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }

# The scanner and its test hold the patterns and build fake values on purpose.
$selfExempt = @('tools/privacy-scan.ps1', 'tests/privacy-guard.test.ps1', 'config/privacy-allow.txt')

$hits = [ordered]@{}
function Hit([string]$rule, [string]$file) { $hits["$rule : $file"] = $true }

function Test-Name([string]$file) {
  if ($file -cmatch '^$') { return }
  if ($file -match $blockedName) { Hit 'שם קובץ חסום' $file }
  foreach ($s in $private) { if ($file.IndexOf($s, [StringComparison]::OrdinalIgnoreCase) -ge 0) { Hit 'מחרוזת אישית' $file } }
}
function Test-Line([string]$file, [string]$line) {
  foreach ($s in $private) { if ($line.IndexOf($s, [StringComparison]::OrdinalIgnoreCase) -ge 0) { Hit 'מחרוזת אישית' $file } }
  if ($selfExempt -contains $file) { return }
  $inTests = $file.StartsWith('tests/')
  foreach ($p in $tokenPatterns) {
    $m = [regex]::Match($line, $p)
    if (-not $m.Success) { continue }
    if ($inTests -and $m.Value -match 'test') { continue }   # fake fixtures such as sk-ant-...test...
    Hit 'מפתח או טוקן' $file
  }
  if (-not $inTests -and [regex]::IsMatch($line, $passwordPattern)) { Hit 'סיסמה' $file }
  foreach ($m in [regex]::Matches($line, $emailPattern)) {
    if (-not ($allow.ContainsKey($m.Value.ToLowerInvariant()) -or $allow.ContainsKey($m.Groups[1].Value.ToLowerInvariant()))) { Hit 'כתובת מייל' $file }
  }
  if ([regex]::IsMatch($line, $phonePattern)) { Hit 'מספר טלפון' $file }
  if ([regex]::IsMatch($line, $linkPattern)) { Hit 'קישור לקובץ Google' $file }
  if ([regex]::IsMatch($line, $deployPattern)) { Hit 'כתובת פריסה של Google' $file }
}

function Scan-Diff($lines) {
  $cur = ''; $skip = $false
  foreach ($line in $lines) {
    $l = "$line"
    if ($l.StartsWith('diff --git ')) {
      $m = [regex]::Match($l, ' b/(.+)$'); $cur = if ($m.Success) { $m.Groups[1].Value } else { '' }; $skip = $false; continue
    }
    if ($l.StartsWith('deleted file mode')) { $skip = $true; continue }   # removing a file leaks nothing new
    if ($l.StartsWith('+++ ') -or $l.StartsWith('--- ')) { continue }
    if ($cur -and -not $skip -and -not $script:namedFiles.ContainsKey($cur)) { $script:namedFiles[$cur] = $true; Test-Name $cur }
    if ($cur -and -not $skip -and $l.StartsWith('+')) { Test-Line $cur $l.Substring(1) }
  }
}
$namedFiles = @{}

if ($All) {
  foreach ($f in @(Git ls-files)) {
    $f = "$f"
    $path = Join-Path $Root $f
    if (-not $f -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
    Test-Name $f
    $bytes = [IO.File]::ReadAllBytes($path)
    if ([Array]::IndexOf($bytes, [byte]0, 0, [Math]::Min(8000, $bytes.Length)) -ge 0) { continue }   # binary: name checked only
    foreach ($l in $utf8.GetString($bytes) -split "`r?`n") { Test-Line $f $l }
  }
} elseif ($Staged) {
  # names of staged files with no content change (e.g. a binary add) are covered by the diff --git header
  Scan-Diff @(Git diff --cached -U0 --no-color --no-ext-diff)
} else {
  Scan-Diff @(Git log -p -U0 --no-color --no-ext-diff --format= @($Range -split '\s+' | Where-Object { $_ }))
}

foreach ($k in $hits.Keys) { Write-Output $k }
if ($hits.Count) { exit 1 } else { exit 0 }
