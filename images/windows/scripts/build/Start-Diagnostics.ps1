################################################################################
##  File:  Start-Diagnostics.ps1
##  Desc:  TEMPORARY. Starts a background sampler (scheduled task) that records VM health
##         and probe timings, and logs the start of every PowerShell session.
##         Used to investigate slow provisioner startup. Removed by Dump-Diagnostics.ps1
##         when DIAG_FINAL=true. Do not merge into main.
################################################################################

$diagDir = 'C:\diag'
New-Item -Path $diagDir -ItemType Directory -Force | Out-Null

$sampler = @'
$logFile = 'C:\diag\samples.log'
$sampleIntervalSec = 30
$probeIntervalSec = 60
$prev = @{}
$lastProbe = [datetime]::MinValue

function Measure-Sec([scriptblock] $Action) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try { & $Action | Out-Null; $res = 'ok' } catch { $res = 'err' }
    "{0:N1}s({1})" -f $sw.Elapsed.TotalSeconds, $res
}

function Test-Tcp([string] $HostName, [int] $Port = 443, [int] $TimeoutMs = 5000) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $client = New-Object Net.Sockets.TcpClient
    try {
        $res = if ($client.ConnectAsync($HostName, $Port).Wait($TimeoutMs)) { 'ok' } else { 'timeout' }
    } catch { $res = 'err' } finally { $client.Close() }
    "{0}={1:N1}s({2})" -f $HostName, $sw.Elapsed.TotalSeconds, $res
}

while ($true) {
    try {
        $counters = (Get-Counter -Counter @(
            '\Processor(_Total)\% Processor Time',
            '\Memory\Available MBytes',
            '\PhysicalDisk(_Total)\Avg. Disk Queue Length',
            '\PhysicalDisk(_Total)\Avg. Disk sec/Transfer'
        ) -ErrorAction Stop).CounterSamples | ForEach-Object { $_.CookedValue }

        $procs = Get-Process | Where-Object { $_.CPU -ne $null }
        $top = $procs | ForEach-Object {
            $delta = $_.CPU - $(if ($prev.ContainsKey($_.Id)) { $prev[$_.Id] } else { $_.CPU })
            [pscustomobject]@{ Name = $_.Name; Delta = $delta }
        } | Sort-Object Delta -Descending | Select-Object -First 3
        $prev = @{}
        $procs | ForEach-Object { $prev[$_.Id] = $_.CPU }
        $topText = ($top | ForEach-Object { "{0}:{1:N0}s" -f $_.Name, $_.Delta }) -join ','

        $line = "{0} cpu={1:N0} availMB={2:N0} diskQ={3:N2} diskSec={4:N3} wsmprovhost={5} powershell={6} top={7}" -f `
            [DateTime]::UtcNow.ToString('o'), $counters[0], $counters[1], $counters[2], $counters[3],
            @(Get-Process wsmprovhost -ErrorAction SilentlyContinue).Count,
            @(Get-Process powershell -ErrorAction SilentlyContinue).Count, $topText

        if (([datetime]::UtcNow - $lastProbe).TotalSeconds -ge $probeIntervalSec) {
            $lastProbe = [datetime]::UtcNow
            $probes = @(
                "psNoProfile=$(Measure-Sec { powershell.exe -NoProfile -NonInteractive -Command '1' })",
                "listPowerHTML=$(Measure-Sec { powershell.exe -NoProfile -NonInteractive -Command 'Get-Module -ListAvailable -Name PowerHTML' })",
                "dnsGallery=$(Measure-Sec { [Net.Dns]::GetHostAddresses('www.powershellgallery.com') })",
                "wsman=$(Measure-Sec { Test-WSMan -ComputerName localhost -ErrorAction Stop })",
                "tcp:$(Test-Tcp 'www.powershellgallery.com')",
                "tcp:$(Test-Tcp 'github.com')"
            )
            $line += " probes: " + ($probes -join ' ')
        }
        Add-Content -Path $logFile -Value $line
    } catch {
        Add-Content -Path $logFile -Value ("{0} sampler-error: {1}" -f [DateTime]::UtcNow.ToString('o'), $_.Exception.Message)
    }
    Start-Sleep -Seconds $sampleIntervalSec
}
'@
Set-Content -Path (Join-Path $diagDir 'Sampler.ps1') -Value $sampler -Encoding UTF8

# Log the start of every Windows PowerShell session (including Packer provisioner sessions)
# to separate process startup time from profile and script time. The line is tagged for removal.
$sessionMarker = 'try { $p = [Diagnostics.Process]::GetCurrentProcess(); Add-Content -Path C:\diag\sessions.log -Value (''{0} pid={1} user={2} procStart={3} profileBegin={4}'' -f [DateTime]::UtcNow.ToString(''o''), $PID, $env:USERNAME, $p.StartTime.ToUniversalTime().ToString(''o''), [DateTime]::UtcNow.ToString(''o'')) } catch {} # DIAG'
Add-Content -Path (Join-Path $PSHOME 'profile.ps1') -Value $sessionMarker

$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -File C:\diag\Sampler.ps1'
$trigger = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask -TaskName 'DiagSampler' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName 'DiagSampler'

Write-Host '=== DIAG baseline ==='
Write-Host ("OS: {0}" -f (Get-CimInstance Win32_OperatingSystem).Version)
Write-Host ("CPU cores: {0}, RAM MB: {1:N0}" -f (Get-CimInstance Win32_ComputerSystem).NumberOfLogicalProcessors, ((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1MB))
Write-Host ("DNS servers: {0}" -f ((Get-DnsClientServerAddress -AddressFamily IPv4 | ForEach-Object { $_.ServerAddresses }) -join ','))
Write-Host ("WinHTTP proxy: {0}" -f ((netsh winhttp show proxy) -join ' '))
Write-Host ("Proxy env: HTTP_PROXY={0} HTTPS_PROXY={1}" -f $env:HTTP_PROXY, $env:HTTPS_PROXY)
Write-Host ("PSModulePath entries: {0}" -f (($env:PSModulePath -split ';').Count))
Write-Host ("Sampler task state: {0}" -f (Get-ScheduledTask -TaskName 'DiagSampler').State)
Write-Host ("UTC now: {0}" -f [DateTime]::UtcNow.ToString('o'))
