################################################################################
##  File:  Dump-Diagnostics.ps1
##  Desc:  TEMPORARY. Prints diagnostics collected since the previous dump so they end up
##         in the Packer log. With DIAG_FINAL=true also removes all diagnostics artifacts
##         from the VM. Do not merge into main.
################################################################################

$diagDir = 'C:\diag'
$label = if ($env:DIAG_LABEL) { $env:DIAG_LABEL } else { 'unlabeled' }
$nowUtc = [DateTime]::UtcNow
$proc = Get-Process -Id $PID
$startupSec = ($nowUtc - $proc.StartTime.ToUniversalTime()).TotalSeconds

Write-Host "=== DIAG dump: $label ==="
Write-Host ("utcNow={0} user={1} sessionProcStart={2:o} sessionStartupSec={3:N1}" -f $nowUtc.ToString('o'), $env:USERNAME, $proc.StartTime.ToUniversalTime(), $startupSec)

$stateFile = Join-Path $diagDir 'dump.state'
$state = if (Test-Path $stateFile) { Get-Content $stateFile | ConvertFrom-Json } else { [pscustomobject]@{ Since = $nowUtc.AddMinutes(-5).ToString('o'); SampleLine = 0; SessionLine = 0 } }
$since = [datetime]::Parse($state.Since, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)

# Time to start a new PowerShell session with and without profiles, plus the profile hook cost
Write-Host '--- in-band probes (current user) ---'
$withProfile = Measure-Command { powershell.exe -NonInteractive -Command '1' | Out-Null }
$noProfile = Measure-Command { powershell.exe -NoProfile -NonInteractive -Command '1' | Out-Null }
$listModule = Measure-Command { Get-Module -ListAvailable -Name PowerHTML | Out-Null }
Write-Host ("new session with profile={0:N1}s, -NoProfile={1:N1}s, Get-Module -ListAvailable PowerHTML={2:N1}s" -f $withProfile.TotalSeconds, $noProfile.TotalSeconds, $listModule.TotalSeconds)

Write-Host '--- PowerShell modules ---'
$moduleScan = Measure-Command { $allModules = @(Get-Module -ListAvailable) }
Write-Host ("Get-Module -ListAvailable: {0} modules in {1:N1}s; PSModulePath entries={2}" -f $allModules.Count, $moduleScan.TotalSeconds, (($env:PSModulePath -split ';').Count))
if ($env:DIAG_MODULES -eq 'true') {
    Get-InstalledModule -ErrorAction SilentlyContinue | Sort-Object Name |
        ForEach-Object { Write-Host ("  installed: {0} {1}" -f $_.Name, $_.Version) }
}

Write-Host '--- PowerShell sessions started since last dump (sessions.log) ---'
$sessionsFile = Join-Path $diagDir 'sessions.log'
if (Test-Path $sessionsFile) {
    $sessions = @(Get-Content $sessionsFile)
    $sessions | Select-Object -Skip $state.SessionLine | ForEach-Object {
        if ($_ -match 'procStart=(\S+) profileBegin=(\S+)') {
            $delta = ([datetime]::Parse($Matches[2], [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind') - [datetime]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind')).TotalSeconds
            "{0} engineStartup={1:N1}s" -f $_, $delta
        } else { $_ }
    } | Write-Host
    $state.SessionLine = $sessions.Count
}

Write-Host '--- sampler output since last dump (samples.log) ---'
$samplesFile = Join-Path $diagDir 'samples.log'
if (Test-Path $samplesFile) {
    $samples = @(Get-Content $samplesFile)
    $new = @($samples | Select-Object -Skip $state.SampleLine)
    $new | Write-Host
    $state.SampleLine = $samples.Count

    $cpu = @($new | ForEach-Object { if ($_ -match ' cpu=(\d+)') { [int]$Matches[1] } })
    $mem = @($new | ForEach-Object { if ($_ -match 'availMB=(\d+)') { [int]$Matches[1] } })
    $psNp = @($new | ForEach-Object { if ($_ -match 'psNoProfile=([\d.,]+)s') { [double]($Matches[1] -replace ',', '.') } })
    if ($cpu.Count) {
        Write-Host ("SUMMARY samples={0} cpuAvg={1:N0} cpuMax={2} minAvailMB={3} psNoProfileMax={4}s" -f $new.Count, ($cpu | Measure-Object -Average).Average, ($cpu | Measure-Object -Maximum).Maximum, ($mem | Measure-Object -Minimum).Minimum, ($psNp | Measure-Object -Maximum).Maximum)
    }
} else {
    Write-Host 'samples.log not found - sampler is not running'
}

Write-Host '--- services / Defender ---'
Get-Service -Name WinRM, WinDefend, wuauserv, TrustedInstaller, BITS -ErrorAction SilentlyContinue |
    ForEach-Object { Write-Host ("{0}={1}" -f $_.Name, $_.Status) }
try {
    $mp = Get-MpComputerStatus -ErrorAction Stop
    Write-Host ("Defender: RealTimeProtection={0} AMServiceEnabled={1}" -f $mp.RealTimeProtectionEnabled, $mp.AMServiceEnabled)
} catch { Write-Host "Defender status unavailable: $($_.Exception.Message)" }

Write-Host '--- event log warnings/errors since last dump ---'
foreach ($log in 'System', 'Microsoft-Windows-WinRM/Operational', 'Microsoft-Windows-PowerShell/Operational', 'Microsoft-Windows-Windows Defender/Operational') {
    $events = @(Get-WinEvent -FilterHashtable @{ LogName = $log; StartTime = $since.ToLocalTime(); Level = 1, 2, 3 } -MaxEvents 15 -ErrorAction SilentlyContinue)
    Write-Host ("[{0}] {1} event(s)" -f $log, $events.Count)
    foreach ($e in $events) {
        $msg = if ($e.Message) { ($e.Message -replace '\s+', ' ') } else { '' }
        Write-Host ("  {0:o} id={1} {2}: {3}" -f $e.TimeCreated.ToUniversalTime(), $e.Id, $e.ProviderName, $msg.Substring(0, [Math]::Min(180, $msg.Length)))
    }
}

$state.Since = $nowUtc.ToString('o')

if ($env:DIAG_FINAL -eq 'true') {
    Write-Host '--- removing diagnostics artifacts ---'
    Stop-ScheduledTask -TaskName 'DiagSampler' -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName 'DiagSampler' -Confirm:$false -ErrorAction SilentlyContinue
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
        Where-Object { $_.CommandLine -like '*C:\diag\Sampler.ps1*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

    $profilePath = Join-Path $PSHOME 'profile.ps1'
    if (Test-Path $profilePath) {
        $remaining = @(Get-Content $profilePath | Where-Object { $_ -notmatch '# DIAG$' })
        if ($remaining.Count) { Set-Content -Path $profilePath -Value $remaining } else { Remove-Item $profilePath -Force }
    }
    Remove-Item -Path $diagDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host ("Sampler task present: {0}; {1} exists: {2}" -f [bool](Get-ScheduledTask -TaskName 'DiagSampler' -ErrorAction SilentlyContinue), $diagDir, (Test-Path $diagDir))
} else {
    $state | ConvertTo-Json | Set-Content -Path $stateFile
}
