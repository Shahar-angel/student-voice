# Stop hook for this project: at the end of every assistant turn, commit the work locally and, when a task ended, ask Claude to get the user's approval to push.
#  - pending activity-log entries (יומן-פעולות/רשומות/*.json without done_at) get time/branch/files/testSummary/done_at, index.html is rebuilt
#  - tools/privacy-scan.ps1 -Staged runs first; on a hit nothing is committed (git reset) and only the rule and the file are named
#  - on main only יומן-פעולות/ is committed (code changes belong on a feature branch)
#  - it never pushes and never deploys. If a task ended (an entry was completed) and commits are not on GitHub, it blocks ONCE with an
#    instruction for Claude to run `git push`; the PreToolUse guard (pre-tool-guard.ps1) then asks the user. stop_hook_active stops any loop.
#  - otherwise, unpushed commits only produce a reminder message
# Always exits 0. Reports through {"systemMessage": "..."} or {"decision":"block","reason":"..."}.
# Root: -Root, else env ACTIVITY_LOG_ROOT, else two levels above this script.
param([string]$Root = '')
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
$utf8 = New-Object Text.UTF8Encoding($false)
$env:GIT_TERMINAL_PROMPT = '0'

function Out-Msg([string]$m) { Write-Output (@{ systemMessage = $m } | ConvertTo-Json -Compress) }

try {
  $payload = $null
  if ([Console]::IsInputRedirected) {
    try { [Console]::InputEncoding = [Text.Encoding]::UTF8; $payload = [Console]::In.ReadToEnd() | ConvertFrom-Json } catch { $payload = $null }
  }
  if ($payload -and $payload.stop_hook_active -eq $true) { exit 0 }

  if (-not $Root) { $Root = $env:ACTIVITY_LOG_ROOT }
  if (-not $Root) { $Root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..')) }
  Set-Location $Root

  function GitC { $out = & git.exe -c core.quotepath=false -c i18n.commitEncoding=utf-8 @args 2>&1; $script:gitExit = $LASTEXITCODE; $out }
  # Commits that are not on GitHub: ahead of upstream, or on no remote ref at all when there is no upstream.
  function Get-Unpushed {
    $null = GitC rev-parse --abbrev-ref '@{u}'
    $r = @(if ($gitExit -eq 0) { '@{u}..HEAD' } else { 'HEAD'; '--not'; '--remotes' })
    $n = ((GitC rev-list --count @r) | Out-String).Trim()
    if ($gitExit -eq 0 -and $n -match '^\d+$') { [int]$n } else { 0 }
  }

  $null = GitC rev-parse --is-inside-work-tree
  if ($gitExit -ne 0) { exit 0 }
  $branch = ((GitC rev-parse --abbrev-ref HEAD) | Out-String).Trim()
  if ($gitExit -ne 0 -or -not $branch -or $branch -eq 'HEAD') { exit 0 }

  $logName = 'יומן-פעולות'
  $status = @(GitC status --porcelain -uall | Where-Object { $_ -and "$_".Length -gt 3 })
  if ($status.Count -eq 0 -and (Get-Unpushed) -eq 0) { exit 0 }

  $changed = @($status | ForEach-Object {
    $p = "$_".Substring(3)
    if ($p -match ' -> ') { $p = ($p -split ' -> ')[-1] }
    $p.Trim('"')
  })
  $codeChanged = @($changed | Where-Object { $_ -ne "$logName/" -and -not $_.StartsWith("$logName/") })

  # --- 2. pending entries ---
  $entriesDir = Join-Path $Root "$logName\רשומות"
  $builder = Join-Path $Root 'tools\build-activity-log.ps1'
  $titles = @()
  if (Test-Path $entriesDir) {
    $testSummary = $null
    $lr = Join-Path $Root 'tests\last-results.md'
    if (Test-Path $lr) { $testSummary = [IO.File]::ReadAllLines($lr, $utf8) | Where-Object { $_ -match 'עברו:' } | Select-Object -First 1 }
    foreach ($f in (Get-ChildItem $entriesDir -Filter *.json -File)) {
      try {
        $e = [IO.File]::ReadAllText($f.FullName, $utf8) | ConvertFrom-Json
        if ($e -isnot [pscustomobject] -or -not $e.title -or $e.done_at) { continue }
      } catch { continue }
      $now = Get-Date -Format 'yyyy-MM-ddTHH:mm:ss'
      if (-not $e.time) { $e | Add-Member -NotePropertyName time -NotePropertyValue $now -Force }
      $e | Add-Member -NotePropertyName branch -NotePropertyValue $branch -Force
      $e | Add-Member -NotePropertyName files -NotePropertyValue @($codeChanged) -Force
      if ($testSummary) { $e | Add-Member -NotePropertyName testSummary -NotePropertyValue "$testSummary".TrimStart('-', ' ') -Force }
      $e | Add-Member -NotePropertyName done_at -NotePropertyValue $now -Force
      [IO.File]::WriteAllText($f.FullName, ($e | ConvertTo-Json -Depth 6), $utf8)
      $t = ("$($e.title)" -replace '\s+', ' ').Trim()
      if ($t.Length -gt 200) { $t = $t.Substring(0, 200) }
      $titles += $t
    }
  }
  if (Test-Path $builder) { try { & $builder -Root $Root } catch { } }

  # --- 3/4. stage (main: only the log), then run the privacy scan on what is staged ---
  $null = GitC reset -q
  if ($branch -eq 'main') { $null = GitC add -A -- $logName } else { $null = GitC add -A }

  $scanner = Join-Path $Root 'tools\privacy-scan.ps1'
  if (-not (Test-Path -LiteralPath $scanner)) {
    $null = GitC reset -q
    Out-Msg 'סורק הפרטיות (tools/privacy-scan.ps1) חסר. לא נשמר דבר.'
    exit 0
  }
  $scanOut = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $scanner -Root $Root -Staged 2>&1 | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
  if ($LASTEXITCODE -ne 0) {
    $null = GitC reset -q
    Out-Msg ('נמצא מידע פרטי או מה שנראה כמו מפתח או סיסמה: ' + ($scanOut -join '; ') + '. לא נשמר. יש להסיר אותו ולהמשיך.')
    exit 0
  }

  # --- 5. commit (local only) ---
  $messages = @()
  $staged = @(GitC diff --cached --name-only | Where-Object { $_ })
  if ($staged.Count) {
    $subject = if ($titles.Count) { $titles -join '; ' } else { "עדכון אוטומטי: $($staged.Count) קבצים" }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('stop-commit-' + [Guid]::NewGuid().ToString('N') + '.txt')
    [IO.File]::WriteAllText($tmp, $subject + "`n`nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`n", $utf8)
    $null = GitC commit -q -F $tmp
    $commitExit = $gitExit
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    if ($commitExit -ne 0) { Out-Msg 'השמירה ב-Git נכשלה. השינויים נשארו במחשב.'; exit 0 }
    $messages += "נשמר ב-Git במחשב: $branch ($($staged.Count) קבצים)"
  }
  if ($branch -eq 'main' -and $codeChanged.Count) {
    $messages += 'שינויי קוד ב-main לא נשמרו. יש להעביר אותם לענף יכולת חדש.'
  }

  # --- 6. what is not on GitHub yet ---
  $unpushed = Get-Unpushed
  if ($titles.Count -and $unpushed -gt 0) {
    $reason = "Task finished and $unpushed commits on $branch are not on GitHub. Tell the user in one Hebrew sentence what is waiting, then run ``git push -u origin $branch``; the PreToolUse guard shows the user the approval prompt, and that prompt is the question. If they decline, stop; do not retry. After an approved push of main that changed apps-script*/, run tools/deploy-google.ps1, which asks again."
    $o = [ordered]@{ decision = 'block'; reason = $reason }
    if ($messages.Count) { $o['systemMessage'] = ($messages -join ' | ') }
    Write-Output ($o | ConvertTo-Json -Compress)
    exit 0
  }
  if ($unpushed -gt 0) { $messages += "יש $unpushed שמירות שעדיין לא הועלו ל-GitHub." }
  if ($messages.Count) { Out-Msg ($messages -join ' | ') }
} catch {
  Out-Msg 'hook השמירה האוטומטית נתקל בשגיאה ולא השלים. השינויים נשארו במחשב.'
}
exit 0
