# Tests for the privacy protections: tools/privacy-scan.ps1, tools/githooks/pre-push and .claude/hooks/pre-tool-guard.ps1.
# Everything runs in throwaway repos; every "secret" is a fake value built at runtime. Nothing real is pushed.
# Output: one line per check, "✅ name" or "❌ name - detail", then "TOTAL n FAILED m". Exit code 0 = all passed.
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
$utf8 = New-Object Text.UTF8Encoding($false)
$repo = Split-Path -Parent $PSScriptRoot
$base = Join-Path ([IO.Path]::GetTempPath()) ('privacy-test-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $base | Out-Null
$env:GIT_TERMINAL_PROMPT = '0'
$results = @()

function Check([string]$name, [bool]$ok, [string]$detail = '') {
  $script:results += [pscustomobject]@{ name = $name; ok = $ok }
  if ($ok) { Write-Output "✅ $name" } else { Write-Output "❌ $name - $detail" }
}
function G([string]$dir) { $o = & git -C $dir -c core.quotepath=false @args 2>&1; $script:gx = $LASTEXITCODE; ($o | Out-String).Trim() }
function Write-Text([string]$path, [string]$text) {
  New-Item -ItemType Directory -Force (Split-Path -Parent $path) | Out-Null
  [IO.File]::WriteAllText($path, $text, $utf8)
}
# A repo with the scanner, the allowlist, the pre-push hook and the guard copied in, one commit, optionally with a bare origin.
function New-Repo([string]$id, [bool]$withOrigin = $false) {
  $d = Join-Path $base $id
  $work = Join-Path $d 'work'; $bare = Join-Path $d 'origin.git'
  New-Item -ItemType Directory -Force $work | Out-Null
  $null = G $work init -q -b main
  $null = G $work config user.email 't@example.com'
  $null = G $work config user.name 'Tester'
  $null = G $work config commit.gpgsign false
  $null = G $work config core.autocrlf false
  foreach ($p in @('tools\privacy-scan.ps1', 'config\privacy-allow.txt', 'tools\githooks\pre-push', '.claude\hooks\pre-tool-guard.ps1')) {
    $dest = Join-Path $work $p
    New-Item -ItemType Directory -Force (Split-Path -Parent $dest) | Out-Null
    Copy-Item (Join-Path $repo $p) $dest
  }
  Write-Text (Join-Path $work 'README.md') "hello`n"
  $null = G $work add -A
  $null = G $work commit -q -m init
  if ($withOrigin) {
    New-Item -ItemType Directory -Force $bare | Out-Null
    $null = G $bare init -q --bare -b main
    $null = G $work remote add origin $bare
    $null = G $work push -q -u origin main
    $null = G $work config core.hooksPath tools/githooks   # enabled only after the first push, like on a real clone
  }
  [pscustomobject]@{ work = $work; bare = $bare }
}
function Scan($r, [string[]]$scanArgs) {
  $o = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $r.work 'tools\privacy-scan.ps1') -Root $r.work @scanArgs 2>&1
  $script:sx = $LASTEXITCODE
  ($o | Out-String).Trim()
}

# Fake values, assembled at runtime so no source line looks like a real one.
$fakeToken = 'ghp_' + ('a' * 30)
$fakeGoogleToken = 'ya29.' + ('b' * 25)
$fakeSecret = 'GOCSPX-' + ('c' * 25)
$fakeAnthropic = 'sk-ant-' + ('x' * 30)
$fakeRefresh = 'refresh_token' + '": "' + ('r' * 20) + '"'
$fakePassword = 'password' + ' = "' + 'hunter22' + '"'
$fakePassHe = 'סיסמה' + ': "' + 'abcd1234' + '"'
$fakeUrlPwd = 'https://zoom.example.com/j/1?' + 'pwd=' + 'Zk3dEx9'
$fakeMail = 'jane.doe' + '@' + 'gmail.com'
$fakePhone = '052' + '-' + '1234567'
$fakeSheet = 'https://docs.google.com/' + 'spreadsheets/d/' + '1AbCdEf'
$fakeFolder = 'https://drive.google.com/' + 'drive/folders/' + '1AbCdEf'

try {
  # ============ scanner ============
  $cases = @(
    @('token ghp', 'a.txt', "x $fakeToken", 'מפתח או טוקן', $fakeToken),
    @('token ya29', 'a.txt', "x $fakeGoogleToken", 'מפתח או טוקן', $fakeGoogleToken),
    @('token GOCSPX', 'a.txt', "x $fakeSecret", 'מפתח או טוקן', $fakeSecret),
    @('token sk-ant (not a test fixture) in code', 'a.txt', "x $fakeAnthropic", 'מפתח או טוקן', $fakeAnthropic),
    @('refresh_token value', 'a.json', "{ `"$fakeRefresh }", 'מפתח או טוקן', ('r' * 20)),
    @('password assignment', 'a.js', $fakePassword, 'סיסמה', 'hunter22'),
    @('Hebrew password assignment', 'a.md', $fakePassHe, 'סיסמה', 'abcd1234'),
    @('pwd in a URL', 'a.md', $fakeUrlPwd, 'סיסמה', 'Zk3dEx9'),
    @('e-mail outside the allowlist', 'a.md', "mail $fakeMail now", 'כתובת מייל', $fakeMail),
    @('Israeli mobile number', 'a.md', "call $fakePhone", 'מספר טלפון', $fakePhone),
    @('Google Sheets link', 'a.md', "see $fakeSheet", 'קישור לקובץ Google', '1AbCdEf'),
    @('Drive folder link', 'a.md', "see $fakeFolder", 'קישור לקובץ Google', '1AbCdEf'),
    @('live web app address', 'a.md', ('https://script.google.com/macros/s/AKfycb' + 'Zq9' * 12 + '/exec'), 'כתובת פריסה של Google', ('Zq9' * 12)),
    @('script project link', 'a.md', ('https://script.google.com/u/1/home/projects/1' + 'Zq9' * 12 + '/edit'), 'כתובת פריסה של Google', ('Zq9' * 12)),
    @('blocked name .csv', 'data.csv', 'a,b', 'שם קובץ חסום', 'data.csv'),
    @('blocked name .env', '.env', 'A=1', 'שם קובץ חסום', '.env'),
    @('blocked name .pem', 'k.pem', 'x', 'שם קובץ חסום', 'k.pem'),
    @('blocked name credentials*', 'credentials.json', '{}', 'שם קובץ חסום', 'credentials.json'),
    @('blocked folder backups/', 'backups/x.txt', 'x', 'שם קובץ חסום', 'backups/x.txt')
  )
  foreach ($c in $cases) {
    $r = New-Repo 'scan'
    Write-Text (Join-Path $r.work $c[1]) ($c[2] + "`n")
    $null = G $r.work add -A -f
    $out = Scan $r @('-Staged')
    $leak = ($c[4] -ne $c[1]) -and $out.Contains($c[4])
    Check "Scanner: $($c[0]) is found (rule and file named, value never printed)" ($sx -eq 1 -and $out -match [regex]::Escape($c[3]) -and $out -match [regex]::Escape($c[1]) -and -not $leak) $out
    Remove-Item -Recurse -Force (Split-Path -Parent $r.work)
  }

  $r = New-Repo 'clean'
  Write-Text (Join-Path $r.work 'notes.md') "plain text with a@test.local, student1@gmail.com and user@users.noreply.github.com`nhttps://script.google.com/macros/s/AKfycbxxxx/exec`n"
  Write-Text (Join-Path $r.work 'tests\fixture.js') ("var k = '" + 'sk-ant-' + 'test' * 8 + "'; var password = 'fake-pass-1';`n")
  $null = G $r.work add -A
  foreach ($u in @(@('unquoted Hebrew password', ('סיסמה' + ': ' + 'abc12345')), @('unquoted password with =', ('password' + '=' + 'Zk3dEx9')))) {
    Write-Text (Join-Path $r.work 'pw.md') ($u[1] + "`n"); $null = G $r.work add -A
    $out = Scan $r @('-Staged')
    Check "Scanner: $($u[0]) is found, value not printed" ($sx -eq 1 -and $out -match 'סיסמה : pw\.md' -and $out -notmatch 'abc12345|Zk3dEx9') $out
    $null = G $r.work reset -q; Remove-Item (Join-Path $r.work 'pw.md') -Force
  }
  Write-Text (Join-Path $r.work 'pw.js') ("var a = 'סיסמה" + ": ' + z.pass;`nסיסמה: אחרי הכניסה`nסיסמה: <שם>`n"); $null = G $r.work add -A
  $out = Scan $r @('-Staged')
  Check 'Scanner: code and prose around the word password do not hit (no digit, quote, plus or angle bracket)' ($sx -eq 0) $out
  $null = G $r.work reset -q; Remove-Item (Join-Path $r.work 'pw.js') -Force
  $null = G $r.work add -A
  $out = Scan $r @('-Staged')
  Check 'Scanner: a clean diff passes (allowlisted addresses, app URL, tests/ fixtures)' ($sx -eq 0 -and $out -eq '') $out
  $null = G $r.work commit -q -m clean
  $out = Scan $r @('-Range', 'HEAD~1..HEAD')
  Check 'Scanner: clean range passes' ($sx -eq 0) $out
  $out = Scan $r @('-Range', 'HEAD..HEAD')
  Check 'Scanner: empty range passes' ($sx -eq 0 -and $out -eq '') $out
  $out = Scan $r @('-All')
  Check 'Scanner: -All on a clean repo passes' ($sx -eq 0) $out
  $out = Scan $r @()
  Check 'Scanner: no mode is a usage error' ($sx -eq 2) $out

  # a removed address of an allowlisted domain stays allowed, a domain not on the list is found
  Write-Text (Join-Path $r.work 'allow.txt') "x"
  Write-Text (Join-Path $r.work 'config\privacy-allow.txt') ([IO.File]::ReadAllText((Join-Path $r.work 'config\privacy-allow.txt'), $utf8) + "`ngmail.com`n")
  Write-Text (Join-Path $r.work 'mail.md') "$fakeMail`n"
  $null = G $r.work add -A
  $out = Scan $r @('-Staged')
  Check 'Scanner: the allowlist is honored (domain added to config/privacy-allow.txt)' ($sx -eq 0) $out
  $null = G $r.work reset -q --hard

  # private strings
  $personal = 'Zorbax Quimby'
  Write-Text (Join-Path $r.work 'config\private-strings.local.txt') "$personal`n`n"
  Write-Text (Join-Path $r.work 'who.md') "written by zorbax QUIMBY`n"
  $null = G $r.work add -A -f
  $out = Scan $r @('-Staged')
  Check 'Scanner: a private string is found case-insensitively, never printed' ($sx -eq 1 -and $out -match 'מחרוזת אישית : who\.md' -and $out -notmatch 'orbax') $out
  $null = G $r.work reset -q; Remove-Item (Join-Path $r.work 'who.md') -Force -ErrorAction SilentlyContinue
  Write-Text (Join-Path $r.work "Zorbax-notes.md") "x`n"
  $null = G $r.work add -A -f
  $out = Scan $r @('-Staged')
  Check 'Scanner: a private string in a file name is found' ($sx -eq 1 -and $out -match 'מחרוזת אישית') $out
  $null = G $r.work reset -q
  Remove-Item (Join-Path $r.work 'config\private-strings.local.txt') -Force -ErrorAction SilentlyContinue
  Remove-Item (Join-Path $r.work 'Zorbax-notes.md') -Force -ErrorAction SilentlyContinue

  # binary, very long line, Hebrew file name, secret added and then removed, -All
  [IO.File]::WriteAllBytes((Join-Path $r.work 'blob.bin'), [byte[]](0, 1, 2, 255, 0, 7, 8))
  $null = G $r.work add -A
  $out = Scan $r @('-Staged')
  Check 'Scanner: a binary file does not crash it' ($sx -eq 0) $out
  $null = G $r.work reset -q --hard; Remove-Item (Join-Path $r.work 'blob.bin') -Force -ErrorAction SilentlyContinue
  Write-Text (Join-Path $r.work 'long.txt') (('a' * 300000) + "`n")
  $null = G $r.work add -A
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $out = Scan $r @('-Staged')
  Check 'Scanner: a very long clean line passes quickly' ($sx -eq 0 -and $sw.Elapsed.TotalSeconds -lt 30) "$($sw.Elapsed.TotalSeconds)s $out"
  Write-Text (Join-Path $r.work 'long.txt') ((('a' * 300000) + " $fakeToken") + "`n")
  $null = G $r.work add -A
  $out = Scan $r @('-Staged')
  Check 'Scanner: a token at the end of a very long line is found' ($sx -eq 1 -and $out -match 'long\.txt') $out
  $null = G $r.work reset -q --hard; Remove-Item (Join-Path $r.work 'long.txt') -Force -ErrorAction SilentlyContinue
  Write-Text (Join-Path $r.work 'מסמך-בדיקה.md') "$fakeToken`n"
  $null = G $r.work add -A
  $out = Scan $r @('-Staged')
  Check 'Scanner: a Hebrew file name is reported as is' ($sx -eq 1 -and $out -match 'מפתח או טוקן : מסמך-בדיקה\.md') $out
  $null = G $r.work commit -q -m "add secret"
  Write-Text (Join-Path $r.work 'מסמך-בדיקה.md') "removed`n"
  $null = G $r.work add -A; $null = G $r.work commit -q -m "remove secret"
  $out = Scan $r @('-Range', 'HEAD~2..HEAD')
  Check 'Scanner: a secret added and removed again inside the range is still found' ($sx -eq 1 -and $out -match 'מסמך-בדיקה\.md' -and -not $out.Contains($fakeToken)) $out
  Write-Text (Join-Path $r.work 'tracked.md') "$fakeMail`n"
  $null = G $r.work add -A; $null = G $r.work commit -q -m "mail"
  $out = Scan $r @('-All')
  Check '-All finds a problem in a tracked file' ($sx -eq 1 -and $out -match 'כתובת מייל : tracked\.md') $out
  Remove-Item (Join-Path $r.work 'tracked.md') -Force
  $null = G $r.work add -A; $null = G $r.work commit -q -m "drop"
  Write-Text (Join-Path $r.work 'untracked.md') "$fakeToken`n"
  $out = Scan $r @('-All')
  Check 'Scanner: -All ignores untracked files' ($sx -eq 0) $out

  # ============ pre-push gate ============
  $r = New-Repo 'push' $true
  $w = $r.work
  Write-Text (Join-Path $w 'ok.md') "fine`n"; $null = G $w add -A; $null = G $w commit -q -m ok
  $out = G $w push origin main
  Check 'Pre-push: a clean commit is pushed' ($gx -eq 0 -and (G $r.bare rev-parse main) -eq (G $w rev-parse HEAD)) $out
  $good = G $w rev-parse HEAD

  Write-Text (Join-Path $w 'bad.md') "$fakeToken`n"; $null = G $w add -A; $null = G $w commit -q -m bad
  $out = G $w push origin main
  Check 'Pre-push: a commit with a token is blocked, rule and file named, value not printed' ($gx -ne 0 -and (G $r.bare rev-parse main) -eq $good -and $out -match 'מפתח או טוקן : bad\.md' -and -not $out.Contains($fakeToken)) $out
  Write-Text (Join-Path $w 'bad.md') "gone`n"; $null = G $w add -A; $null = G $w commit -q -m 'remove it'
  $out = G $w push origin main
  Check 'Pre-push: a token added and removed in a later commit is still blocked' ($gx -ne 0 -and (G $r.bare rev-parse main) -eq $good) $out
  $null = G $w reset -q --hard $good

  $null = G $w checkout -q -b feat-new
  Write-Text (Join-Path $w 'f.md') "feature`n"; $null = G $w add -A; $null = G $w commit -q -m feat
  $out = G $w push -u origin feat-new
  Check 'Pre-push: a clean new branch is pushed' ($gx -eq 0 -and (G $r.bare rev-parse --verify feat-new) -match '^[0-9a-f]{40}$') $out
  $null = G $w checkout -q -b feat-bad
  Write-Text (Join-Path $w 'f2.md') "$fakeMail`n"; $null = G $w add -A; $null = G $w commit -q -m badfeat
  $out = G $w push -u origin feat-bad
  Check 'Pre-push: a new branch with private data is blocked' ($gx -ne 0 -and (G $r.bare rev-parse --verify feat-bad) -notmatch '^[0-9a-f]{40}$' -and $out -match 'כתובת מייל : f2\.md') $out
  $out = G $w push origin --delete feat-new
  Check 'Pre-push: deleting a remote branch is allowed' ($gx -eq 0 -and (G $r.bare rev-parse --verify feat-new) -notmatch '^[0-9a-f]{40}$') $out

  # ============ guard ============
  $r = New-Repo 'guard' $true
  $w = $r.work
  $guardScript = Join-Path $w '.claude\hooks\pre-tool-guard.ps1'
  function Run-Guard([string]$command, [string]$cwd = $w, [string]$rawStdin = '') {
    $stdin = if ($rawStdin) { $rawStdin } else { @{ tool_name = 'Bash'; cwd = $cwd; tool_input = @{ command = $command } } | ConvertTo-Json -Compress }
    $o = $stdin | & powershell -NoProfile -ExecutionPolicy Bypass -File $guardScript 2>&1
    $script:guardExit = $LASTEXITCODE
    ($o | Out-String).Trim()
  }
  function Decision([string]$out) { if (-not $out) { return '' }; try { ($out | ConvertFrom-Json).hookSpecificOutput.permissionDecision } catch { 'BAD:' + $out } }
  $table = @(
    @('git push', 'ask'), @('git push -u origin feat-x', 'ask'), @('git.exe push origin main', 'ask'), @('git -c a=b push', 'ask'),
    @('git -C . push origin main', 'ask'), @('ls && git push', 'ask'), @('echo hi; git push origin x', 'ask'), @("git status`ngit push", 'ask'),
    @('true || git push', 'ask'), @('git add . | git push', 'ask'), @('GIT_TRACE=1 git push', 'ask'),
    @('git push --no-verify', 'deny'), @('git push origin main --no-verify', 'deny'), @('git push --force', 'deny'), @('git push -f origin main', 'deny'),
    @('git push --force-with-lease', 'deny'), @('git push origin +main', 'deny'), @('git push -fu origin x', 'deny'),
    @('git config core.hooksPath /tmp/x', 'deny'), @('git config --unset core.hooksPath', 'deny'), @('git config core.hooksPath', ''), @('git config --get core.hooksPath', ''), @('git config --local core.hooksPath', ''), @('git config core.hooksPath /x/y', 'deny'), @('git config --unset-all core.hooksPath', 'deny'),
    @('git -c core.hooksPath=/dev/null push', 'deny'),
    @('git config core.hooksPath tools/githooks', ''),
    @('bash -c "git push"', 'ask'), @("sh -c 'git push origin x'", 'ask'), @('powershell -Command "git push"', 'ask'), @('pwsh -NoProfile -c "git push"', 'ask'),
    @('cmd /c git push', 'ask'), @('bash -c "ls && git push"', 'ask'), @('bash -c "git push --force"', 'deny'), @("sh -c 'git push --no-verify'", 'deny'),
    @('powershell -Command "git config core.hooksPath /x"', 'deny'), @('bash -c "echo git push"', ''), @("bash -c 'git status'", ''),
    @('powershell -Command "& tools/deploy-google.ps1"', 'ask'),
    @('gh repo edit --visibility public', 'deny'), @('gh repo edit x --visibility=public', 'deny'), @('gh repo create x --public', 'deny'),
    @('gh repo create x --private', ''), @('gh repo edit --visibility private', ''),
    @('powershell -File tools/deploy-google.ps1', 'ask'), @('powershell -NoProfile -ExecutionPolicy Bypass -File tools/deploy-google.ps1 -SkipTests', 'ask'),
    @('powershell -File tools/deploy-google.ps1 -DryRun', ''), @('cat tools/deploy-google.ps1', ''), @('git add tools/deploy-google.ps1', ''),
    @('clasp push', 'ask'), @('npx clasp deploy', 'ask'), @('clasp create-deployment', 'ask'), @('clasp update-deployment x', 'ask'), @('clasp pull', ''),
    @("git commit -m 'git push later'", ''), @('git commit -m "x; git push"', ''), @('grep "git push" notes.txt', ''), @('echo git push', ''),
    @("git commit -F - <<'EOF'`ngit push`nEOF", ''), @("cat <<EOF`ngit push --force`nEOF", ''),
    @('git status', ''), @('git log --oneline', ''), @('git pull', ''), @('git fetch', ''), @('ls -la', ''), @('', '')
  )
  foreach ($t in $table) {
    $out = Run-Guard $t[0]
    $d = Decision $out
    Check ("Guard: '" + (($t[0] -replace "`n", ' / ')) + "' -> " + $(if ($t[1]) { $t[1] } else { 'silent' })) ($d -eq $t[1] -and $guardExit -eq 0) "$d $out"
  }
  $out = Run-Guard 'git push -u origin main'
  $j = $out | ConvertFrom-Json
  Check 'Guard: a clean push asks and says what goes up (branch, commits, files, scan, live site)' ($j.hookSpecificOutput.hookEventName -eq 'PreToolUse' -and $j.hookSpecificOutput.permissionDecisionReason -match 'ענף main, 0 שמירות' -and $j.hookSpecificOutput.permissionDecisionReason -match 'סריקת פרטיות: נקייה' -and $j.hookSpecificOutput.permissionDecisionReason -match 'באתר החי') $out
  Write-Text (Join-Path $w 'one.md') "one`n"; $null = G $w add -A; $null = G $w commit -q -m one
  Write-Text (Join-Path $w 'two.md') "two`n"; $null = G $w add -A; $null = G $w commit -q -m two
  $out = Run-Guard 'git push'
  $j = $out | ConvertFrom-Json
  Check 'Guard: counts the commits and files that would go up' ($j.hookSpecificOutput.permissionDecision -eq 'ask' -and $j.hookSpecificOutput.permissionDecisionReason -match '2 שמירות, 2 קבצים') $out
  Write-Text (Join-Path $w 'leak.md') "$fakeToken`n"; $null = G $w add -A; $null = G $w commit -q -m leak
  Write-Text (Join-Path $w 'leak.md') "clean`n"; $null = G $w add -A; $null = G $w commit -q -m unleak
  $out = Run-Guard 'git push'
  Check 'Guard: private data among the commits turns the push into a deny, naming rule and file only' ((Decision $out) -eq 'deny' -and $out -match 'מפתח או טוקן : leak\.md' -and -not $out.Contains($fakeToken)) $out
  $nonRepo = Join-Path $base 'not-a-repo'; New-Item -ItemType Directory -Force $nonRepo | Out-Null
  $out = Run-Guard 'git push' $nonRepo
  Check 'Guard: if it cannot work out what goes up, a push still asks (fails closed)' ((Decision $out) -eq 'ask') $out
  $out = Run-Guard '' $w '{ not json'
  Check 'Guard: malformed JSON is silent' ($out -eq '' -and $guardExit -eq 0) $out
  $out = Run-Guard '' $w '{}'
  Check 'Guard: JSON without a command is silent' ($out -eq '' -and $guardExit -eq 0) $out
  $out = Run-Guard '' $w ''
  Check 'Guard: empty input is silent' ($out -eq '' -and $guardExit -eq 0) $out

  # ============ static ============
  $gi = [IO.File]::ReadAllText((Join-Path $repo '.gitignore'), $utf8)
  Check '.gitignore keeps config/private-strings.local.txt out of Git' ($gi -match '(?m)^config/private-strings\.local\.txt\s*$')
  $settings = [IO.File]::ReadAllText((Join-Path $repo '.claude\settings.json'), $utf8) | ConvertFrom-Json
  Check 'settings.json registers the guard for Bash and PowerShell' ($settings.hooks.PreToolUse[0].matcher -eq 'Bash|PowerShell' -and $settings.hooks.PreToolUse[0].hooks[0].command -match 'pre-tool-guard\.ps1')
  $allowText = [IO.File]::ReadAllText((Join-Path $repo 'config\privacy-allow.txt'), $utf8)
  Check 'config/privacy-allow.txt holds no real-looking addresses outside the allowed domains' (@([regex]::Matches($allowText, '[\w.+-]+@([\w-]+\.)+\w+') | Where-Object { $_.Value -notmatch '@(test\.local|example\.(com|org)|gmail\.com)$' }).Count -eq 0)
} finally {
  Remove-Item -Recurse -Force $base -ErrorAction SilentlyContinue
}
$failed = @($results | Where-Object { -not $_.ok }).Count
Write-Output "TOTAL $($results.Count) FAILED $failed"
if ($failed) { exit 1 } else { exit 0 }
