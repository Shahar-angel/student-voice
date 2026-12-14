# PreToolUse hook (Bash|PowerShell): guards everything that leaves this computer or changes the live site.
#  - deny: git push with --no-verify or a force flag, changing/unsetting core.hooksPath, making the repo public
#  - ask:  any git push (after a privacy scan of what would go up; a hit is a deny), deploy-google.ps1 without -DryRun, clasp push/deploy
#  - anything else: silent exit 0. It never crashes: an error while handling a git push fails closed with "ask".
# Reads the hook JSON on stdin; answers {"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask|deny","permissionDecisionReason":"..."}}.
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
$script:gitPushSeen = $false
function Answer([string]$decision, [string]$reason) {
  # Console write, not Write-Output: Answer may run inside a captured subexpression
  [Console]::WriteLine((@{ hookSpecificOutput = [ordered]@{ hookEventName = 'PreToolUse'; permissionDecision = $decision; permissionDecisionReason = $reason } } | ConvertTo-Json -Compress -Depth 4))
  exit 0
}
# Describes what a push would send (branch, commits, files, privacy scan). A scan hit answers "deny" and exits.
function Push-Summary {
  $g = { & git.exe -C $cwd -c core.quotepath=false @args 2>$null }
  $root = ((& $g rev-parse --show-toplevel) | Out-String).Trim()
  $branch = ((& $g rev-parse --abbrev-ref HEAD) | Out-String).Trim()
  if (-not $root -or -not $branch) { throw 'not a git repository' }
  $null = & $g rev-parse --abbrev-ref '@{u}'
  $range = if ($LASTEXITCODE -eq 0) { '@{u}..HEAD' } else { 'HEAD --not --remotes' }
  $rangeArgs = @($range -split '\s+')
  $count = [int]((& $g rev-list --count @rangeArgs) | Out-String).Trim()
  $files = @(& $g log --name-only --format= @rangeArgs | Where-Object { $_ } | Sort-Object -Unique)
  $scanner = Join-Path $root 'tools\privacy-scan.ps1'
  if (-not (Test-Path -LiteralPath $scanner)) { $scanner = Join-Path $PSScriptRoot '..\..\tools\privacy-scan.ps1' }
  $scanOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $scanner -Root $root -Range $range
  if ($LASTEXITCODE -ne 0) {
    Answer 'deny' ('הדחיפה נחסמה: נמצא מידע פרטי או סוד בשמירות שעומדות לעלות. ' + (($scanOut | Where-Object { $_ }) -join '; ') + '. יש להסיר את המידע (גם מהשמירות הקודמות) ולנסות שוב.')
  }
  "דחיפה ל-GitHub: ענף $branch, $count שמירות, $($files.Count) קבצים. סריקת פרטיות: נקייה. שום דבר לא משתנה באתר החי אלא אם מבצעים פריסה."
}

try {
  $raw = ''
  try { [Console]::InputEncoding = [Text.Encoding]::UTF8; $raw = [Console]::In.ReadToEnd() } catch { }
  $payload = $null
  try { $payload = $raw | ConvertFrom-Json } catch { exit 0 }
  $cmd = if ($payload -and $payload.tool_input) { "$($payload.tool_input.command)" } else { '' }
  if (-not $cmd.Trim()) { exit 0 }
  $cwd = if ($payload.cwd) { "$($payload.cwd)" } else { (Get-Location).Path }

  $script:deny = @(); $script:ask = @()
  $sep = @{ ';' = 2; '&' = 3; '|' = 4; "`r" = 5; "`n" = 6 }
  $unhide = { param([string]$v) $v = $v.Replace([string][char]1, ' '); foreach ($k in $sep.Keys) { $v = $v.Replace([string][char]$sep[$k], $k) }; $v }
  $hide = { param($m) $v = $m.Groups[1].Value; $v = [regex]::Replace($v, '[ \t]', [string][char]1); [regex]::Replace($v, '[;&|\r\n]', { param($c) [string][char]$sep["$($c.Value)"] }) }

  # Checks one command text. Text inside quotes and heredocs must never look like a command: drop heredoc bodies, then keep
  # quoted text but hide its spaces and separators behind placeholder characters. A shell run with -c/-Command//c is analysed again on its argument.
  function Analyze([string]$text, [int]$depth) {
    $s = [regex]::Replace($text, '<<-?\s*([''"]?)(\w+)\1[^\r\n]*\r?\n[\s\S]*?\r?\n[ \t]*\2[ \t]*(?=\r?\n|$)', "`n")
    $s = [regex]::Replace($s, '@([''"])[ \t]*\r?\n[\s\S]*?\r?\n\1@', '""')
    $s = [regex]::Replace($s, '"((?:[^"\\]|\\.)*)"', $hide)
    $s = [regex]::Replace($s, "'([^']*)'", $hide)
    $segments = @([regex]::Split($s, '[;&|\r\n]+') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    foreach ($seg in $segments) {
      $seg = $seg -replace '^(?:\S+=\S*\s+)+', ''   # leading VAR=value
      if ($depth -lt 3 -and $seg -match '(?i)^(?:&\s+)?(?:\S*[/\\])?(?:bash|sh|zsh|powershell|pwsh|cmd)(?:\.exe)?\s+(?:\S+\s+)*?(?:-c|-command|/c)\s+(.+)$') {
        Analyze (& $unhide $Matches[1]) ($depth + 1)
      }
      if ($seg -match '(?i)^(?:&\s+)?(?:\S*[/\\])?git(?:\.exe)?((?:\s+(?:-c|-C|--git-dir|--work-tree)\s+\S+|\s+--?[\w-]+(?:=\S+)?)*)\s+([a-z][\w-]*)\b(.*)$') {
        $opts = $Matches[1]; $sub = $Matches[2].ToLower(); $rest = $Matches[3]
        if ($opts -match '(?i)core\.hookspath') { $script:deny += 'שינוי core.hooksPath נחסם: בדיקת הפרטיות לפני דחיפה חייבת להישאר פעילה.' }
        if ($sub -eq 'config' -and $rest -match '(?i)core\.hookspath(.*)$') {
          $after = $Matches[1].Trim()
          $isRead = ($rest -match '(?i)\s--get(-all|-regexp)?\b|\s(--list|-l)\b') -or ($after -eq '' -and $rest -notmatch '(?i)--(unset|unset-all|add|replace-all)\b')
          if (-not $isRead -and $after -notmatch '^tools/githooks$') { $script:deny += 'שינוי core.hooksPath נחסם: מותר רק להפנות ל-tools/githooks.' }
        }
        if ($sub -eq 'push') {
          $script:gitPushSeen = $true
          if ($rest -match '(?i)(^|\s)--no-verify\b') { $script:deny += 'דחיפה עם --no-verify נחסמה: היא מדלגת על בדיקת הפרטיות.' }
          elseif ($rest -match '(?i)(^|\s)(--force\b|--force-with-lease\b|--force-if-includes\b|-[a-z]*f[a-z]*(\s|$)|\+\S)') { $script:deny += 'דחיפה בכוח (force) נחסמה.' }
          else { $script:ask += 'git push' }
        }
      }
      elseif ($seg -match '(?i)^(?:&\s+)?gh(?:\.exe)?\s+repo\s+edit\b.*--visibility[\s=]+public') { $script:deny += 'הפיכת המאגר לציבורי נחסמה: המאגר נשאר פרטי.' }
      elseif ($seg -match '(?i)^(?:&\s+)?gh(?:\.exe)?\s+repo\s+create\b.*--public\b') { $script:deny += 'יצירת מאגר ציבורי נחסמה: המאגרים נשארים פרטיים.' }
      elseif ($seg -match '(?i)^(?:&\s+)?(?:(?:powershell|pwsh)(?:\.exe)?\b.*?|\S*)deploy-google\.ps1' -and $seg -notmatch '(?i)-DryRun\b') {
        $script:ask += 'פריסה לאתר החי (tools/deploy-google.ps1): הקוד של האפליקציה ב-Google יתעדכן.'
      }
      elseif ($seg -match '(?i)^(?:&\s+)?(?:npx\s+)?(?:\S*[/\\])?clasp(?:\.cmd)?\s+(push|deploy|create-deployment|update-deployment)\b') {
        $script:ask += 'פקודת clasp שמעדכנת את הפרויקט ב-Google.'
      }
    }
  }
  Analyze $cmd 0
  $deny = $script:deny; $ask = $script:ask

  if ($deny.Count) { Answer 'deny' (($deny | Select-Object -Unique) -join ' ') }
  if (-not $ask.Count) { exit 0 }

  $reasons = @($ask | Where-Object { $_ -ne 'git push' })
  if ($ask -contains 'git push') {
    $reasons = @(Push-Summary) + $reasons
  }
  Answer 'ask' ($reasons -join ' ')
} catch {
  if ($script:gitPushSeen) { Answer 'ask' 'דחיפה ל-GitHub: לא הצלחתי לחשב מה יעלה ולסרוק אותו. לאשר רק אם ברור מה נדחף.' }
  exit 0
}

