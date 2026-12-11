# 会社のスキルを、Windows のタスクスケジューラに定期実行として登録する(同じ名前で再実行すると上書き)。
# 例: 毎月の全社レビューを、毎週日曜 10:00 に試す(スキルの中で「その月にまだなら実行」と判断させる)
#   powershell -ExecutionPolicy Bypass -File register-task.ps1 -Skill company-review -Weekly Sunday -At 10:00
# 例: 平日 7:30 に毎日のスキルを動かす
#   powershell -ExecutionPolicy Bypass -File register-task.ps1 -Skill my-daily-skill -Weekdays -At 07:30
# 登録先: タスクスケジューラの \ai-company\<Skill>。サインインしている間だけ動く(パスワードは保存しない)。
# 消すとき: powershell -ExecutionPolicy Bypass -File register-task.ps1 -Skill <Skill> -Remove
# 登録した予定は schedule.txt にも書く。会話の開始時のフックが、予定とログを比べて「来なかった回」を CEO に渡す
param(
    [Parameter(Mandatory = $true)][string]$Skill,
    [string]$At = '10:00',
    [string]$Weekly,          # 曜日(Sunday など)。指定すると毎週その曜日
    [switch]$Weekdays,        # 平日(月〜金)の毎日
    [switch]$WakeToRun,       # スリープ中なら PC を起こして実行する
    [switch]$Remove           # 登録を消す(schedule.txt からも消す)
)

$ErrorActionPreference = 'Stop'

# 予定の一覧(1 行 1 件: スキル|daily・weekdays・weekly|曜日|時刻|登録した日時)。同じスキルの古い行は消してから書く
$schedule = Join-Path $PSScriptRoot 'schedule.txt'
function Save-Schedule([string]$line) {
    $lines = @()
    if (Test-Path -LiteralPath $schedule) {
        $lines = @(Get-Content -LiteralPath $schedule -Encoding utf8 | Where-Object { $_ -and -not $_.StartsWith("$Skill|") })
    }
    if ($line) { $lines += $line }
    [System.IO.File]::WriteAllLines($schedule, [string[]]$lines, (New-Object System.Text.UTF8Encoding $false))
}

if ($Remove) {
    Unregister-ScheduledTask -TaskPath '\ai-company\' -TaskName $Skill -Confirm:$false -ErrorAction SilentlyContinue
    Save-Schedule ''
    Write-Output "消しました: \ai-company\$Skill"
    return
}

$runner = Join-Path $PSScriptRoot 'run-skill.ps1'
# powershell.exe を直接起動すると、Windows 11 では既定の端末(Windows Terminal)が窓を開き、-WindowStyle Hidden が効かない。
# その窓を閉じると実行が強制終了する(終了コード 0xC000013A)。conhost --headless を通すと、窓を出さずに最後まで動く
$psArgs = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$runner`" -Skill $Skill"
$action = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless powershell.exe $psArgs"

if ($Weekly) {
    $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek $Weekly -At $At
} elseif ($Weekdays) {
    $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday, Tuesday, Wednesday, Thursday, Friday -At $At
} else {
    $trigger = New-ScheduledTaskTrigger -Daily -At $At
}

# 時刻に PC が切れていたら、起動後に実行する。失敗したら 15 分後に 2 回まで再試行する
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -RestartCount 2 -RestartInterval (New-TimeSpan -Minutes 15) `
    -ExecutionTimeLimit (New-TimeSpan -Hours 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -WakeToRun:$WakeToRun
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited

Register-ScheduledTask -TaskPath '\ai-company\' -TaskName $Skill -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
$kind = if ($Weekly) { 'weekly' } elseif ($Weekdays) { 'weekdays' } else { 'daily' }
Save-Schedule ("{0}|{1}|{2}|{3}|{4}" -f $Skill, $kind, $Weekly, $At, (Get-Date -Format 'yyyy-MM-dd HH:mm'))
Write-Output "登録しました: \ai-company\$Skill"
Write-Output "試しに今すぐ動かす: Start-ScheduledTask -TaskPath '\ai-company\' -TaskName $Skill"
Write-Output "ログ: $env:LOCALAPPDATA\ai-company\logs"
