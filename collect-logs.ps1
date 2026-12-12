<#
.SYNOPSIS
    EZ Trading Computers - Windows log collector (read-only).

.DESCRIPTION
    Collects the System and Application event logs and crash minidumps from the
    last 14 days (by default), removes personal information, and saves one zip
    on the desktop, named with a random reference ID (for example
    EZ-Logs-EZ-7KQ4M2.zip). The ID identifies the case, not the PC or the person.

    This script only READS. It changes no settings, installs nothing, and fixes
    nothing. It leaves no logs behind: its temporary files are removed, and once
    the zip has been copied or emailed it offers to delete the zip too.

    Run it from an ADMINISTRATOR PowerShell window:
        irm https://raw.githubusercontent.com/kmmdev27/ez-support-tools/main/collect-logs.ps1 | iex

    With options (for example, an issue that started on Nov 20):
        & ([scriptblock]::Create((irm https://raw.githubusercontent.com/kmmdev27/ez-support-tools/main/collect-logs.ps1))) -IssueStart 2026-11-20

.PARAMETER Days
    How many days back to collect. Default 14.

.PARAMETER IssueStart
    For an ongoing issue: the date it began. Collection starts 14 days (or -Days)
    before this date instead of before today.

.PARAMETER NoDumps
    Leave crash minidumps out. Minidumps are memory snapshots and cannot be
    scrubbed of personal information the way text logs can.

.PARAMETER Reference
    Use this reference (for example an osTicket number) instead of a random ID.
    Letters, digits and dashes only.

.PARAMETER Customer
    The customer is running this alone: at the end, show the zip in File
    Explorer and print plain steps for emailing it (no mail app is launched).
    Without -Customer or -Tech, the script asks.

.PARAMETER SendTo
    Optional. The address the customer should email the zip to. It is shown
    on screen and copied to the clipboard. Nothing is sent by the script.

.PARAMETER Tech
    A technician is connected: skip the question and leave the zip for
    TeamViewer file transfer.

.PARAMETER NoRedact
    Keep personal information in the logs. Only for EZ's own test machines.
#>
param(
    [ValidateRange(1, 365)][int]$Days = 14,
    [Nullable[datetime]]$IssueStart = $null,
    [switch]$NoDumps,
    [string]$Reference = '',
    [switch]$NoRedact,
    [switch]$Customer,
    [switch]$Tech,
    [string]$SendTo = ''
)

# Everything lives in this function so that "return" ends the script without
# closing the PowerShell window when it is run with irm | iex. ("exit" would
# close the customer's window and hide the error message.)
function Invoke-EZLogCollection {
    param($Days, $IssueStart, $NoDumps, $Reference, $NoRedact, $Customer, $Tech, $SendTo)

    $ScriptVersion = '1.2.0'
    $EmailLimitBytes = 18MB   # Gmail's 25 MB limit includes encoding overhead; ~18 MB files are safe
    $ScriptUrl     = 'https://raw.githubusercontent.com/kmmdev27/ez-support-tools/main/collect-logs.ps1'
    $MaxEventsPerLog = 100000   # safety cap so a log flood cannot fill the disk

    function Write-Step($text)  { Write-Host "  - $text" -ForegroundColor Cyan }
    function Write-Stop($why, [string[]]$howToFix) {
        Write-Host ''
        Write-Host '  LOG COLLECTION DID NOT RUN' -ForegroundColor Red
        Write-Host "  Why: $why" -ForegroundColor Yellow
        Write-Host '  How to fix it:' -ForegroundColor Yellow
        $i = 1
        foreach ($line in $howToFix) { Write-Host "    $i. $line"; $i++ }
        Write-Host ''
        Write-Host '  Nothing on this PC was changed.' -ForegroundColor Gray
        Write-Host ''
    }

    Write-Host ''
    Write-Host "  EZ Trading Computers - log collector v$ScriptVersion" -ForegroundColor White
    Write-Host '  Read-only: this collects logs, changes nothing, and leaves no logs behind.' -ForegroundColor Gray
    Write-Host ''

    # ---------------------------------------------------------------- checks
    if ($env:OS -ne 'Windows_NT') {
        Write-Stop 'This script only works on Windows.' @('Run it on the customer''s Windows PC.')
        return
    }

    if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
        Write-Stop "PowerShell is locked to $($ExecutionContext.SessionState.LanguageMode) mode on this PC (usually by antivirus, AppLocker or a company policy), so the script cannot read the event logs." @(
            'Check whether security software on this PC restricts PowerShell.',
            'If it does, collect logs by hand: Event Viewer > Windows Logs > System > Save All Events As, then the same for Application.')
        return
    }

    if ($PSVersionTable.PSVersion.Major -lt 5) {
        Write-Stop "This PC has PowerShell $($PSVersionTable.PSVersion), and the script needs 5.1 or newer." @(
            'Install Windows Management Framework 5.1 from Microsoft, or update Windows.',
            'Then run the command again.')
        return
    }

    # Reference ID: random, or the ticket number the tech passed in. Never derived
    # from the PC, its hardware or the person.
    if ($Reference) {
        $Reference = ($Reference -replace '[^A-Za-z0-9-]', '')
        if ($Reference.Length -gt 24) { $Reference = $Reference.Substring(0, 24) }
    }
    if (-not $Reference) {
        $alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'   # no 0/O, 1/I/L: easy to read over the phone
        $bytes = New-Object byte[] 6
        $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
        $rng.GetBytes($bytes); $rng.Dispose()
        $Reference = 'EZ-' + (-join ($bytes | ForEach-Object { $alphabet[$_ % $alphabet.Length] }))
    }
    if ($SendTo -and $SendTo -notmatch '^[^@\s''"]+@[^@\s''"]+\.[A-Za-z]{2,}$') { $SendTo = '' }

    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host '  This window is not running as Administrator.' -ForegroundColor Yellow
        Write-Host '  Administrator access is needed to read crash dumps and the full System log.' -ForegroundColor Yellow
        Write-Host ''
        $answer = Read-Host '  Open an Administrator window and run it there now? (Y/N)'
        if ($answer -match '^\s*[Yy]') {
            try {
                # Carry the same options over to the new window
                $opt = "-Days $Days -Reference '$Reference'"
                if ($IssueStart) { $opt += " -IssueStart '$(([datetime]$IssueStart).ToString('yyyy-MM-dd'))'" }
                if ($NoDumps)   { $opt += ' -NoDumps' }
                if ($NoRedact)  { $opt += ' -NoRedact' }
                if ($Customer)  { $opt += ' -Customer' }
                if ($Tech)      { $opt += ' -Tech' }
                if ($SendTo)    { $opt += " -SendTo '$SendTo'" }
                if ($PSCommandPath) {
                    $args2 = "-NoProfile -ExecutionPolicy Bypass -NoExit -File `"$PSCommandPath`" $opt"
                } else {
                    $args2 = "-NoProfile -ExecutionPolicy Bypass -NoExit -Command `"[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; & ([scriptblock]::Create((irm '$ScriptUrl'))) $opt`""
                }
                Start-Process -FilePath 'powershell.exe' -ArgumentList $args2 -Verb RunAs -ErrorAction Stop | Out-Null
                Write-Host ''
                Write-Host '  A new Administrator window opened. Continue there; you can close this one.' -ForegroundColor Green
                Write-Host ''
                return
            } catch {
                Write-Stop 'Windows did not allow the Administrator window to open (the permission prompt was cancelled, or this account is not an administrator).' @(
                    'Click Start and type: powershell',
                    'Right-click "Windows PowerShell" and choose "Run as administrator", then click Yes.',
                    'If Windows asks for a password, an administrator of this PC has to enter it.',
                    'In the new window, paste the same command again and press Enter.')
                return
            }
        }
        Write-Stop 'The window is not running as Administrator.' @(
            'Click Start and type: powershell',
            'Right-click "Windows PowerShell" and choose "Run as administrator", then click Yes.',
            'In the new window, paste the same command again and press Enter.')
        return
    }

    $eventLogSvc = Get-Service -Name EventLog -ErrorAction SilentlyContinue
    if (-not $eventLogSvc -or $eventLogSvc.Status -ne 'Running') {
        Write-Stop 'The Windows Event Log service is not running, so there are no logs to read.' @(
            'Note this in the ticket: a stopped Event Log service is itself a finding.',
            'Do not start it from this script; the tech decides whether to start it (services.msc > Windows Event Log).')
        return
    }

    # Is a technician connected, or is the customer doing this alone?
    if (-not $Customer -and -not $Tech) {
        Write-Host '  Is an EZ technician connected to this PC right now?' -ForegroundColor White
        $who = Read-Host '  Type Y if a technician is connected, or N if you are doing this yourself (Y/N)'
        $Customer = ($who -match '^\s*[Nn]')
        Write-Host ''
    }
    if ($Customer) {
        Write-Host '  When it finishes, it will show you how to email the file to EZ. This takes a few minutes.' -ForegroundColor Gray
        Write-Host ''
    }

    # Room for the output: allow ~500 MB
    try {
        $drive = Get-PSDrive -Name ($env:TEMP.Substring(0, 1)) -ErrorAction Stop
        if ($drive.Free -lt 500MB) {
            Write-Stop ("Drive {0}: has only {1:N0} MB free, and the logs need up to about 500 MB." -f $drive.Name, ($drive.Free / 1MB)) @(
                'Free some space on the drive (for example, empty the Recycle Bin).',
                'Run the command again.')
            return
        }
    } catch { }

    # ---------------------------------------------------------------- window
    $end   = Get-Date
    $anchor = if ($IssueStart) { [datetime]$IssueStart } else { $end }
    $start = $anchor.Date.AddDays(-$Days)
    Write-Step ("Collecting events from {0:yyyy-MM-dd} to {1:yyyy-MM-dd HH:mm}" -f $start, $end)

    # ---------------------------------------------------------------- redaction
    $redactor = $null
    if (-not $NoRedact) {
        Write-Step 'Preparing personal-information filter'
        $names = New-Object System.Collections.Generic.List[string]
        $generic = @('user','users','admin','administrator','owner','guest','public','default','default user',
                     'all users','defaultaccount','wdagutilityaccount','pc','test','trader','support','ez','local',
                     'windows user','windows','microsoft','home','office','family','customer')
        $add = {
            param($n)
            if ($n) {
                $n = $n.Trim()
                if ($n.Length -ge 3 -and ($generic -notcontains $n.ToLowerInvariant()) -and -not $names.Contains($n)) { $names.Add($n) }
            }
        }

        $pcName = $env:COMPUTERNAME
        # Profile folder names (C:\Users\<name>)
        try {
            Get-CimInstance Win32_UserProfile -ErrorAction Stop | Where-Object { -not $_.Special -and $_.LocalPath } |
                ForEach-Object { & $add (Split-Path $_.LocalPath -Leaf) }
        } catch {
            Get-ChildItem -Path (Join-Path $env:SystemDrive 'Users') -Directory -ErrorAction SilentlyContinue | ForEach-Object { & $add $_.Name }
        }
        # Local accounts and their full names
        try {
            Get-CimInstance Win32_UserAccount -Filter 'LocalAccount=True' -ErrorAction Stop | ForEach-Object {
                & $add $_.Name
                if ($_.FullName) { & $add $_.FullName }
            }
        } catch { }
        & $add $env:USERNAME
        # Registered owner / organization shown in Windows "About"
        try {
            $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
            foreach ($v in @($cv.RegisteredOwner, $cv.RegisteredOrganization)) {
                if ($v) { & $add $v }
            }
        } catch { }
        # Wi-Fi network names (often contain family names or addresses)
        $wifi = New-Object System.Collections.Generic.List[string]
        try {
            $out = & netsh.exe wlan show profiles 2>$null
            foreach ($line in $out) {
                if ($line -match '^\s+[^:]+\s:\s(.+)$') {
                    $ssid = $Matches[1].Trim()
                    if ($ssid.Length -ge 3 -and -not $wifi.Contains($ssid)) { $wifi.Add($ssid) }
                }
            }
        } catch { }

        $domain = $env:USERDOMAIN
        $redactor = New-EZRedactor -ComputerName $pcName -Domain $domain -Names $names -WifiNames $wifi
    }

    # ---------------------------------------------------------------- work dir
    $stamp   = $end.ToString('yyyyMMdd-HHmmss')
    $work    = Join-Path $env:TEMP "EZLogs-$Reference-$stamp"
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    $utf8 = New-Object System.Text.UTF8Encoding($false)

    $levelNames = @{ 0 = 'Information'; 1 = 'Critical'; 2 = 'Error'; 3 = 'Warning'; 4 = 'Information'; 5 = 'Verbose' }
    $counts  = [ordered]@{}
    $levelCounts = @{}
    $topErrors = @{}
    $notable = [ordered]@{
        'Unexpected shutdown or power loss (Kernel-Power 41)' = 0
        'Previous shutdown was unexpected (EventLog 6008)'    = 0
        'Blue screen recorded (BugCheck 1001)'                = 0
        'Hardware error reported (WHEA-Logger)'               = 0
        'Disk or storage errors (disk 7/11/51/153, Ntfs 55)'  = 0
        'Display driver stopped responding (Display 4101)'    = 0
        'Application crashes (Application Error 1000)'        = 0
        'Application hangs (Application Hang 1002)'           = 0
        'Windows Update failures (WindowsUpdateClient 20)'    = 0
        'Time sync problems (Time-Service warnings/errors)'   = 0
    }

    foreach ($logName in @('System', 'Application')) {
        Write-Step "Reading the $logName log"
        $file = Join-Path $work ("{0}.log" -f $logName.ToLowerInvariant())
        $writer = New-Object System.IO.StreamWriter($file, $false, $utf8)
        $writer.NewLine = "`n"
        $n = 0
        try {
            $events = Get-WinEvent -FilterHashtable @{ LogName = $logName; StartTime = $start; EndTime = $end } `
                                   -MaxEvents $MaxEventsPerLog -ErrorAction Stop
        } catch {
            $events = @()
            if ($_.FullyQualifiedErrorId -notmatch 'NoMatchingEventsFound') {
                Write-Host "    Could not read the $logName log: $($_.Exception.Message)" -ForegroundColor Yellow
            }
        }
        # Oldest first so the file reads top to bottom like a timeline
        for ($i = $events.Count - 1; $i -ge 0; $i--) {
            $e = $events[$i]
            $lvl = if ($levelNames.ContainsKey([int]$e.Level)) { $levelNames[[int]$e.Level] } else { "Level$($e.Level)" }
            $msg = $null
            try { $msg = $e.Message } catch { }
            if (-not $msg) {
                $msg = 'No message text. Data: ' + (($e.Properties | ForEach-Object { $_.Value }) -join ' | ')
            }
            $msg = ($msg -replace "(`r`n|`r|`n|`t)+", ' ').Trim()
            $line = '{0} PC {1} {2}[{3}]: (Event {4}) {5}' -f $e.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'),
                    $lvl, $e.ProviderName, $e.ProcessId, $e.Id, $msg
            if ($redactor) { $line = & $redactor $line }
            $writer.WriteLine($line)
            $n++

            $levelCounts["$logName/$lvl"] = 1 + [int]$levelCounts["$logName/$lvl"]
            if ($lvl -eq 'Critical' -or $lvl -eq 'Error') {
                $k = "$($e.ProviderName) $($e.Id)"
                $topErrors[$k] = 1 + [int]$topErrors[$k]
            }
            $p = $e.ProviderName; $id = $e.Id
            if     ($p -eq 'Microsoft-Windows-Kernel-Power' -and $id -eq 41)          { $notable['Unexpected shutdown or power loss (Kernel-Power 41)']++ }
            elseif ($p -eq 'EventLog' -and $id -eq 6008)                              { $notable['Previous shutdown was unexpected (EventLog 6008)']++ }
            elseif ($id -eq 1001 -and $p -match 'WER-SystemErrorReporting|BugCheck')  { $notable['Blue screen recorded (BugCheck 1001)']++ }
            elseif ($p -eq 'Microsoft-Windows-WHEA-Logger')                           { $notable['Hardware error reported (WHEA-Logger)']++ }
            elseif (($p -match '^(disk|stornvme|storahci|iaStor\w*)$' -and $id -in 7,11,51,153) -or ($p -eq 'Ntfs' -and $id -eq 55)) { $notable['Disk or storage errors (disk 7/11/51/153, Ntfs 55)']++ }
            elseif ($p -eq 'Display' -and $id -eq 4101)                               { $notable['Display driver stopped responding (Display 4101)']++ }
            elseif ($p -eq 'Application Error' -and $id -eq 1000)                     { $notable['Application crashes (Application Error 1000)']++ }
            elseif ($p -eq 'Application Hang' -and $id -eq 1002)                      { $notable['Application hangs (Application Hang 1002)']++ }
            elseif ($p -eq 'Microsoft-Windows-WindowsUpdateClient' -and $id -eq 20)   { $notable['Windows Update failures (WindowsUpdateClient 20)']++ }
            elseif ($p -eq 'Microsoft-Windows-Time-Service' -and $e.Level -in 2,3)    { $notable['Time sync problems (Time-Service warnings/errors)']++ }
        }
        $writer.Close()
        $counts[$logName] = $n
        $capNote = if ($n -ge $MaxEventsPerLog) { " (hit the $MaxEventsPerLog cap: oldest events left out)" } else { '' }
        Write-Host "    $n events$capNote"
    }

    # ---------------------------------------------------------------- dumps
    $dumpCount = 0
    if (-not $NoDumps) {
        $dumpDir = Join-Path $env:SystemRoot 'Minidump'
        if (Test-Path $dumpDir) {
            $dumps = Get-ChildItem -Path $dumpDir -Filter *.dmp -File -ErrorAction SilentlyContinue |
                     Where-Object { $_.LastWriteTime -ge $start }
            if ($dumps) {
                Write-Step "Copying $(@($dumps).Count) crash minidump(s)"
                $dst = Join-Path $work 'Minidump'
                New-Item -ItemType Directory -Path $dst -Force | Out-Null
                foreach ($d in $dumps) {
                    try { Copy-Item -LiteralPath $d.FullName -Destination $dst -ErrorAction Stop; $dumpCount++ }
                    catch { Write-Host "    Skipped $($d.Name): $($_.Exception.Message)" -ForegroundColor Yellow }
                }
            }
        }
    }

    # ---------------------------------------------------------------- summary
    Write-Step 'Writing the summary'
    $os = $null; try { $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop } catch { }
    $cvInfo = $null; try { $cvInfo = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop } catch { }
    $boot = if ($os) { $os.LastBootUpTime } else { $null }
    $summary = [ordered]@{
        tool            = 'ez-collect-logs'
        schemaVersion   = 1
        reference       = $Reference
        scriptVersion   = $ScriptVersion
        collectedAt     = $end.ToString('o')
        windowStart     = $start.ToString('o')
        windowEnd       = $end.ToString('o')
        lookBackDays    = $Days
        issueStart      = if ($IssueStart) { ([datetime]$IssueStart).ToString('yyyy-MM-dd') } else { $null }
        timeZone        = [TimeZoneInfo]::Local.Id
        redacted        = (-not $NoRedact)
        os              = [ordered]@{
            caption      = if ($os) { $os.Caption } else { $null }
            version      = if ($os) { $os.Version } else { $null }
            displayVersion = if ($cvInfo) { $cvInfo.DisplayVersion } else { $null }
            build        = if ($cvInfo) { "$($cvInfo.CurrentBuild).$($cvInfo.UBR)" } else { $null }
            lastBoot     = if ($boot) { $boot.ToString('o') } else { $null }
            uptimeHours  = if ($boot) { [math]::Round(($end - $boot).TotalHours, 1) } else { $null }
        }
        eventCounts     = $counts
        levelCounts     = $levelCounts
        minidumps       = $dumpCount
        notable         = $notable
        topErrors       = @($topErrors.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 20 |
                            ForEach-Object { [ordered]@{ source = $_.Key; count = $_.Value } })
    }
    [IO.File]::WriteAllText((Join-Path $work 'summary.json'), ($summary | ConvertTo-Json -Depth 5), $utf8)

    $txt = New-Object System.Text.StringBuilder
    [void]$txt.AppendLine("Reference: $Reference")
    [void]$txt.AppendLine("EZ log collection - $($end.ToString('yyyy-MM-dd HH:mm')) ($([TimeZoneInfo]::Local.Id))")
    [void]$txt.AppendLine("Window: $($start.ToString('yyyy-MM-dd')) to $($end.ToString('yyyy-MM-dd HH:mm'))  ($Days days" + $(if ($IssueStart) { " before issue start $($summary.issueStart))" } else { ')' }))
    if ($os) { [void]$txt.AppendLine("Windows: $($os.Caption) $($summary.os.displayVersion) build $($summary.os.build)") }
    if ($boot) { [void]$txt.AppendLine("Last boot: $($boot.ToString('yyyy-MM-dd HH:mm'))  (up $($summary.os.uptimeHours) hours)") }
    [void]$txt.AppendLine("Events: System $($counts['System']), Application $($counts['Application']).  Minidumps: $dumpCount")
    [void]$txt.AppendLine("Personal info removed: $(-not $NoRedact)")
    [void]$txt.AppendLine('')
    [void]$txt.AppendLine('Things worth a look (counts are hints, not a diagnosis):')
    foreach ($k in $notable.Keys) { if ($notable[$k] -gt 0) { [void]$txt.AppendLine(("  {0,5}  {1}" -f $notable[$k], $k)) } }
    [void]$txt.AppendLine('')
    [void]$txt.AppendLine('Most frequent Critical/Error sources (provider + event ID):')
    foreach ($t in $summary.topErrors) { [void]$txt.AppendLine(("  {0,5}  {1}" -f $t.count, $t.source)) }
    [void]$txt.AppendLine('')
    [void]$txt.AppendLine('Files: system.log, application.log (one line per event, oldest first), summary.json, Minidump\ (if any).')
    [IO.File]::WriteAllText((Join-Path $work 'summary.txt'), $txt.ToString(), $utf8)

    # ---------------------------------------------------------------- zip
    Write-Step 'Zipping'
    # The zip goes straight to the Public Desktop: it shows on every user's desktop
    # (also when the admin window runs as a different account), and TeamViewer
    # file transfer can reach it. Nothing is kept anywhere else.
    $outDir = Join-Path $env:PUBLIC 'Desktop'
    $zipPath = Join-Path $outDir "EZ-Logs-$Reference.zip"
    $droppedDumps = $false
    $tooBig = $false
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
        if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force -ErrorAction Stop }
        [IO.Compression.ZipFile]::CreateFromDirectory($work, $zipPath, [IO.Compression.CompressionLevel]::Optimal, $false)

        # Email services refuse attachments over ~20-25 MB. For a customer emailing
        # it, rebuild without crash dumps if needed.
        if ($Customer -and (Get-Item -LiteralPath $zipPath).Length -gt $EmailLimitBytes) {
            $dumpFolder = Join-Path $work 'Minidump'
            if (Test-Path $dumpFolder) {
                Write-Step 'Too big to email; zipping again without crash dumps'
                Remove-Item -LiteralPath $dumpFolder -Recurse -Force -ErrorAction SilentlyContinue
                Remove-Item -LiteralPath $zipPath -Force
                [IO.Compression.ZipFile]::CreateFromDirectory($work, $zipPath, [IO.Compression.CompressionLevel]::Optimal, $false)
                $droppedDumps = $true
            }
            if ((Get-Item -LiteralPath $zipPath).Length -gt $EmailLimitBytes) { $tooBig = $true }
        }
    } catch {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        Write-Stop "The zip file could not be created: $($_.Exception.Message)" @(
            "Check that $outDir can be written to and the drive has free space.",
            'Run the command again. (The temporary files were removed.)')
        return
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }

    $fileName = Split-Path $zipPath -Leaf
    $sizeMb = [math]::Round((Get-Item -LiteralPath $zipPath).Length / 1MB, 1)
    Write-Host ''
    Write-Host '  DONE' -ForegroundColor Green
    Write-Host "  Reference: $Reference" -ForegroundColor White
    Write-Host "  File on the desktop: $fileName ($sizeMb MB)"
    Write-Host ''

    if (-not $Customer) {
        Write-Host '  Next: the EZ technician copies this file with TeamViewer file transfer' -ForegroundColor Gray
        Write-Host "  and adds the reference $Reference to the ticket." -ForegroundColor Gray
        try { Start-Process explorer.exe "/select,`"$zipPath`"" } catch { }
    } else {
        if ($tooBig) {
            Write-Host '  The file is too big to email, even without crash dumps.' -ForegroundColor Yellow
            Write-Host '  Please email EZ support without the file, include the reference above,' -ForegroundColor Yellow
            Write-Host '  and EZ will arrange a remote session to collect it.' -ForegroundColor Yellow
            Write-Host ''
        }
        # No mail app is launched on purpose: many customers use webmail, and with no
        # mail app set up Windows shows a confusing "pick an app" or Mail setup screen.
        # Explorer with the file selected always works.
        try { Set-Clipboard -Value $(if ($SendTo) { $SendTo } else { $Reference }) -ErrorAction Stop } catch { }
        if (-not $tooBig) { try { Start-Process explorer.exe "/select,`"$zipPath`"" } catch { } }

        Write-Host '  NOW PLEASE EMAIL THIS FILE TO EZ TRADING COMPUTERS' -ForegroundColor Green
        Write-Host ''
        Write-Host '    1. Open your email the way you normally do (Gmail, Outlook.com, Yahoo, etc.)'
        Write-Host '       and start a new message.'
        if ($SendTo) {
            Write-Host "    2. Send it to: $SendTo"
            Write-Host '       (This address is already copied. Right-click the To box and choose Paste.)'
        } else {
            Write-Host '    2. Send it to the EZ support address from the email EZ sent you'
            Write-Host '       (the same email that had these instructions in it).'
        }
        Write-Host "       Put this reference in the subject: $Reference"
        if ($tooBig) {
            Write-Host '    3. Do not attach the file; it is too big to email.'
        } else {
            Write-Host "    3. Attach the file `"$fileName`"."
            Write-Host '       It is on your desktop, and it is highlighted in the folder window that just opened.'
            Write-Host '       You can drag it from that window into the email.'
        }
        Write-Host '    4. In the message, write your name, phone number, order or ticket number if you have one,'
        Write-Host '       and a short description of the problem and when it started.'
        Write-Host '    5. Click Send. EZ will get back to you after reviewing the logs.'
        if ($droppedDumps) {
            Write-Host ''
            Write-Host '  (Crash dumps were left out to keep the file small enough to email.)' -ForegroundColor Gray
        }
    }

    # Leave nothing behind: offer to delete the zip once it has been handed off.
    Write-Host ''
    $who = if ($Customer) { 'emailed' } else { 'copied by the technician' }
    $ans = Read-Host "  Once the file has been $who, type D and press Enter to delete it from this PC"
    if ($ans -match '^\s*[Dd]') {
        try {
            Remove-Item -LiteralPath $zipPath -Force -ErrorAction Stop
            Write-Host '  Deleted. No log files are left on this PC.' -ForegroundColor Green
        } catch {
            Write-Host "  Could not delete it ($($_.Exception.Message)). Please delete $fileName from the desktop." -ForegroundColor Yellow
        }
    } else {
        Write-Host "  Kept. When you no longer need it, delete $fileName from the desktop." -ForegroundColor Gray
    }
    Write-Host ''
}

# Builds a scriptblock that removes personal information from one line of text.
function New-EZRedactor {
    param([string]$ComputerName, [string]$Domain, [string[]]$Names, [string[]]$WifiNames)

    $opts = [Text.RegularExpressions.RegexOptions]'IgnoreCase, Compiled, CultureInvariant'
    $rules = New-Object System.Collections.Generic.List[object]
    $add = { param($pattern, $replacement) $rules.Add(@{ Re = New-Object Text.RegularExpressions.Regex($pattern, $opts); To = $replacement }) }
    $edge = { param($word) '(?<![A-Za-z0-9])' + [regex]::Escape($word) + '(?![A-Za-z0-9])' }

    # Order matters: specific first, generic word swaps last.
    & $add '[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}' '[EMAIL]'
    & $add '([A-Z]:\\Users\\|\\\\Users\\|\\Users\\|/Users/)(?!Public\b|Default\b|All Users\b)(?:[^\\/"''\s:;,|]+(?: [^\\/"''\s:;,|]+)*(?=[\\/])|[^\\/"''\s:;,|]+)' '$1[USER]'
    & $add '\bS-1-5-21-\d+-\d+-\d+(-\d+)?\b' '[SID]'
    # Public IPv4 addresses (private, loopback and link-local stay, they are not personal)
    & $add '(?<![\w.=])(?!(?:10|127)\.)(?!192\.168\.)(?!172\.(?:1[6-9]|2\d|3[01])\.)(?!169\.254\.)(?!0\.)(?!255\.)(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}(?![\w.])' '[IP]'

    foreach ($w in @($WifiNames | Where-Object { $_ } | Sort-Object Length -Descending)) { & $add (& $edge $w) '[WIFI]' }
    if ($ComputerName) { & $add (& $edge $ComputerName) '[PC]' }
    if ($Domain -and $Domain -ne $ComputerName -and $Domain.Length -ge 3 -and $Domain -notin @('WORKGROUP', 'NT AUTHORITY')) { & $add (& $edge $Domain) '[DOMAIN]' }
    foreach ($n in @($Names | Where-Object { $_ } | Sort-Object Length -Descending)) { & $add (& $edge $n) '[USER]' }

    $frozen = $rules.ToArray()
    return {
        param([string]$text)
        foreach ($r in $frozen) { $text = $r.Re.Replace($text, $r.To) }
        return $text
    }.GetNewClosure()
}

Invoke-EZLogCollection -Days $Days -IssueStart $IssueStart -NoDumps:$NoDumps -Reference $Reference -NoRedact:$NoRedact -Customer:$Customer -Tech:$Tech -SendTo $SendTo
