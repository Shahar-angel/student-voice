# Builds "קישורים.html" (the clickable links page) and the links section of README.md
# from config/deployment.json, using the exact permanent-link format that apps-script/Code.gs generates.
# Run by the project hook; can also be run by hand:  powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-links.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$utf8 = New-Object System.Text.UTF8Encoding($false)
$cfg  = [IO.File]::ReadAllText((Join-Path $root 'config\deployment.json'), $utf8) | ConvertFrom-Json
$code = [IO.File]::ReadAllText((Join-Path $root 'apps-script\Code.gs'), $utf8)

# Take the permanent link format from the server code so the page can never drift from what the app shows.
# These links do not depend on any course: after sign-in, each person reaches their own course.
$s = [regex]::Match($code, "function studentHome_\(\) \{ return appUrl_\(\) \+ '([^']*)'; \}")
$t = [regex]::Match($code, "function staffHome_\(\) \{ return appUrl_\(\) \+ '([^']*)'; \}")
if (-not $s.Success -or -not $t.Success) { Write-Output 'build-links: could not read studentHome_/staffHome_ from Code.gs'; exit 1 }

function Enc([string]$x) { [System.Net.WebUtility]::HtmlEncode($x) }
$app = $cfg.appUrl
$stamp = Get-Date -Format 'dd.MM.yyyy HH:mm'

$stu = $app + $s.Groups[1].Value
$stf = $app + $t.Groups[1].Value

# Asleep: the live deployment was taken down (its id is listed in retiredDeploymentIds of the local config).
# The wake-up card shows only then; once a new deploymentId is written to the config, the next rebuild drops it.
$asleep = @($cfg.retiredDeploymentIds) -contains $cfg.deploymentId
$wake = ''
if ($asleep) {
  $parent = Split-Path -Parent $root
  $backupDir = Join-Path $parent 'גיבוי-הגדרות'
  $bundle = @(Get-ChildItem -LiteralPath $parent -Filter '*.bundle' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
  $commit = "$($cfg.backupCommit)"
  $wake = @"
  <section class="card wake">
    <h2>😴 המערכת כבויה כרגע</h2>
    <p>הקישורים בהמשך הדף מובילים לכתובת שכובתה, ולכן לא ייפתחו. <b>הם יתעדכנו כאן אוטומטית ברגע שהמערכת תופעל מחדש</b>, והכרטיס הזה ייעלם. כל הנתונים (קורסים, פניות, משתמשים והגדרות) שמורים ב-Google.</p>
    <h3>איך מעירים את המערכת</h3>
    <ol>
      <li>נכנסים לחשבון המנהל ופותחים את <a href="$(Enc $cfg.scriptProject)" target="_blank" rel="noopener">קוד המערכת ב-Google</a>. <b>פריסה</b> ← <b>פריסה חדשה</b> ← גלגל שיניים ← <b>אפליקציית אינטרנט</b>. הפעלה בתור: <b>אני</b>. למי יש גישה: <b>כולם</b>. לוחצים <b>פריסה</b> ומעתיקים את הכתובת.</li>
      <li>אותו דבר ב<a href="$(Enc $cfg.senderProject)" target="_blank" rel="noopener">פרויקט שולח המיילים</a>: <b>פריסה חדשה</b> ← <b>אפליקציית אינטרנט</b> (ההגדרות כבר מוכנות) ← מעתיקים את הכתובת.</li>
      <li>בכל פרויקט: גלגל שיניים (<b>הגדרות הפרויקט</b>) ← <b>מאפייני סקריפט</b>. במערכת מוסיפים <code>SENDER_URL</code> = כתובת השולח. בשולח מוסיפים <code>MAIN_URL</code> = כתובת המערכת.</li>
      <li>כותבים ל-Claude Code: <b>"להפעיל את המערכת מחדש"</b> ומדביקים את שתי הכתובות. הוא מעדכן את <code>config/deployment.json</code>, מעלה את הקוד העדכני, והדף הזה נבנה מחדש עם הקישורים החדשים.</li>
      <li>מומלץ לפני ששולחים קישורים: להגביל כל קורס לרשימת משתתפים (לשונית <b>שיתוף</b> ← <b>להגביל לרשימה</b>), ולקבוע תקרת הוצאה ב-console.anthropic.com (Settings ← Limits).</li>
    </ol>
    <h3>איפה הגיבויים של הקבצים האלה</h3>
    <ul>
      <li><b>עותק מקומי:</b><br><code>$(Enc (Join-Path $backupDir 'deployment.json'))</code><br><code>$(Enc (Join-Path $backupDir 'קישורים.html'))</code></li>
$(if ($commit) { "      <li><b>ב-Git:</b> בשמירה <code>$(Enc $commit)</code>. שחזור:<br><code>git show $($commit):config/deployment.json &gt; config/deployment.json</code></li>" })
$(if ($bundle.Count) { "      <li><b>גיבוי ההיסטוריה המלאה:</b><br><code>$(Enc $bundle[0])</code></li>" })
      <li><b>ב-Google:</b> מזהי הפרויקטים מופיעים ב-script.google.com, ב<b>הגדרות הפרויקט</b> של כל פרויקט.</li>
    </ul>
  </section>
"@
}

$html = @"
<!DOCTYPE html>
<html dir="rtl" lang="he">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>קול הסטודנטים · קישורים</title>
<!-- נוצר אוטומטית מ-config/deployment.json על ידי tools/build-links.ps1. לא לערוך ידנית. -->
<style>
  :root { --bg:#F3F4F8; --card:#fff; --fg:#151A29; --muted:#5A6278; --line:#DDE0EA; --accent:#4352D9; --band:#1C2160; }
  @media (prefers-color-scheme: dark) { :root { --bg:#0F1220; --card:#181C2E; --fg:#E8EAF4; --muted:#9CA3BD; --line:#2A3048; --accent:#8E9AFF; --band:#151A45; } }
  * { box-sizing: border-box; } body { margin:0; background:var(--bg); color:var(--fg); font-family: Assistant, "Segoe UI", Arial, sans-serif; font-size:17px; line-height:1.5; }
  header { background:var(--band); color:#EEF0FF; padding:28px 16px 22px; } header div, main { max-width:760px; margin:0 auto; }
  h1 { margin:0 0 6px; font-size:1.9rem; } header p { margin:0; color:#A9B0E6; }
  main { padding:24px 16px 48px; display:flex; flex-direction:column; gap:16px; }
  .card { background:var(--card); border:1px solid var(--line); border-radius:12px; padding:16px; display:flex; flex-direction:column; gap:12px; }
  h2 { margin:0; font-size:1.25rem; } h2 span { color:var(--muted); font-weight:400; font-size:.95rem; margin-inline-start:10px; }
  .link { display:grid; grid-template-columns: 1fr auto; gap:6px 12px; align-items:center; border-top:1px solid var(--line); padding-top:12px; }
  .link:first-of-type { border-top:0; padding-top:0; }
  .link b { display:block; } .link small { color:var(--muted); }
  .link input { grid-column: 1 / -1; direction:ltr; font-family: Consolas, monospace; font-size:.78rem; padding:6px 8px; border:1px solid var(--line); border-radius:8px; background:var(--bg); color:var(--fg); width:100%; }
  .btn { background:var(--accent); color:#fff; text-decoration:none; border-radius:10px; padding:8px 18px; font-weight:700; white-space:nowrap; }
  .note { color:var(--muted); font-size:.92rem; } .note b { color:var(--fg); }
  .wake { border:2px solid #E0A100; } .wake h3 { margin:6px 0 0; font-size:1.05rem; } .wake ol, .wake ul { margin:0; padding-inline-start:22px; display:flex; flex-direction:column; gap:6px; }
  .wake p { margin:0; } .wake a { color:var(--accent); } .wake code { direction:ltr; unicode-bidi:isolate; display:inline-block; max-width:100%; vertical-align:bottom; font-family:Consolas, monospace; font-size:.85rem; background:var(--bg); padding:1px 5px; border-radius:5px; word-break:break-all; }
</style>
</head>
<body>
<header><div><h1>קול הסטודנטים</h1><p>הקישורים למערכת · עודכן $stamp</p></div></header>
<main>
$wake  <section class="card">
    <div class="link"><div><b>דף המנהל</b><small>כל הקורסים, יצירה ומחיקה, ניהול אנשי הנהלה. נכנסים בחשבון המנהל</small></div><a class="btn" href="$(Enc $app)" target="_blank" rel="noopener">פתיחה</a><input readonly value="$(Enc $app)" aria-label="קישור למנהל" onclick="this.select()"></div>
    <div class="link"><div><b>קוד המערכת ב-Google (Apps Script)</b><small>העורך שבו נמצאים Code.gs ו-Index, הגדרות הפרויקט (מפתח Claude) והפריסות. בחשבון המנהל</small></div><a class="btn" href="$(Enc $cfg.scriptProject)" target="_blank" rel="noopener">פתיחה</a><input readonly value="$(Enc $cfg.scriptProject)" aria-label="קישור לעורך הקוד" onclick="this.select()"></div>
  </section>
  <section class="card">
    <div class="link"><div><b>דף הסטודנטים</b><small>אותו קישור לכל הקורסים. שולחים לסטודנטים; כל אחד מגיע לקורס שלו, או בוחר מרשימה אם יש לו כמה</small></div><a class="btn" href="$(Enc $stu)" target="_blank" rel="noopener">פתיחה</a><input readonly value="$(Enc $stu)" aria-label="קישור לסטודנטים" onclick="this.select()"></div>
    <div class="link"><div><b>דף הנהלת הקורס</b><small>אותו קישור לכל הקורסים. מי שאישרת מגיע ללוח של הקורס שלו; מי שלא אושר בוחר קורס ושולח בקשת הרשאה</small></div><a class="btn" href="$(Enc $stf)" target="_blank" rel="noopener">פתיחה</a><input readonly value="$(Enc $stf)" aria-label="קישור להנהלה" onclick="this.select()"></div>
  </section>
  <p class="note"><b>כדאי לפתוח בחלון גלישה בסתר</b> (Ctrl+Shift+N): כשהדפדפן מחובר לכמה חשבונות גוגל, גוגל מחזירה שגיאה. לסטודנטים זה לא נדרש.<br>
  הקישור עצמו לא נותן גישה: כל אחד נכנס עם המייל שלו, והתפקיד נקבע לפי המייל.</p>
</main>
</body>
</html>
"@
[IO.File]::WriteAllText((Join-Path $root 'קישורים.html'), $html, $utf8)

# Same links in README.md, between markers.
$md = @("- **דף המנהל:** $app", "- **דף הסטודנטים (לכל הקורסים):** $stu", "- **דף הנהלת הקורס (לכל הקורסים):** $stf", "- **קוד המערכת ב-Google (Apps Script):** $($cfg.scriptProject)")
$readme = Join-Path $root 'README.md'
$t = [IO.File]::ReadAllText($readme, $utf8)
$block = "<!-- links:start -->`n" + ($md -join "`n") + "`n<!-- links:end -->"
$new = [regex]::Replace($t, '(?s)<!-- links:start -->.*?<!-- links:end -->', { param($m) $block })
if ($new -ne $t) { [IO.File]::WriteAllText($readme, $new, $utf8) }
Write-Output ("build-links: קישורים.html עודכן (קישורים קבועים)" + $(if ($asleep) { ' · המערכת כבויה: נוספו הוראות הפעלה מחדש' } else { '' }))
