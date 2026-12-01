<#
===============================================================================
 AdobeNuke.ps1 - Exhaustive Adobe removal engine
 Embedded into AdobeNuke.exe by Program.cs. Do not run directly unless you want
 to edit the logic; run the compiled EXE instead (it self-elevates to admin).
===============================================================================
#>
[CmdletBinding()]
param(
    [string]$LogDir,
    [switch]$ScanOnly
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

# ------------------------------------------------------------------ counters --
$script:Procs   = 0
$script:Svcs    = 0
$script:Tasks   = 0
$script:RegKeys = 0
$script:Files   = 0
$script:Failed  = @()

# --------------------------------------------------------------- admin check --
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "ERROR: This tool must run as Administrator (right-click -> Run as administrator)." -ForegroundColor Red
    exit 1
}

# ------------------------------------------------------------------- logging --
if ([string]::IsNullOrWhiteSpace($LogDir)) { $LogDir = (Get-Location).Path }
$script:LogFile = Join-Path $LogDir ("AdobeRemoval_Log_{0}.txt" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
try {
    "AdobeNuke log - started $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" | Out-File -FilePath $script:LogFile -Encoding UTF8
} catch {
    $script:LogFile = Join-Path $env:TEMP ("AdobeRemoval_Log_{0}.txt" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
}

function Write-Log {
    param([string]$Message, [string]$Color = 'Gray')
    $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $Message
    Write-Host $line -ForegroundColor $Color
    try { Add-Content -Path $script:LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue } catch {}
}

function Write-Heading {
    param([string]$Text)
    Write-Host ""
    Write-Host ("-" * 62) -ForegroundColor DarkCyan
    Write-Host $Text -ForegroundColor Cyan
    Write-Host ("-" * 62) -ForegroundColor DarkCyan
}

# ------------------------------------------------------------------- helpers --
function Expand-WildcardPath {
    param([string]$Path)
    if ($Path -match '[\*\?]') {
        $items = @(Get-Item -Path $Path -Force -ErrorAction SilentlyContinue)
        foreach ($i in $items) { $i.FullName }
    } else {
        $Path
    }
}

function Remove-AdobePath {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { return }

    for ($attempt = 1; $attempt -le 4; $attempt++) {
        try {
            Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
            $script:Files++
            Write-Log "  Deleted: $Path" 'Green'
            return
        } catch {
            if ($attempt -eq 1) {
                # Take ownership + grant Administrators full control, then retry.
                & takeown.exe /F $Path /R /D Y 2>$null | Out-Null
                & icacls.exe $Path /grant '*S-1-5-32-544:(OI)(CI)F' /T /Q 2>$null | Out-Null
            }
            Start-Sleep -Milliseconds 250
        }
    }

    # Last resort: extended-length path via cmd.exe (handles very long paths).
    try {
        & cmd.exe /c "rd /s /q `"\\?\$Path`"" 2>$null | Out-Null
        if (-not (Test-Path -LiteralPath $Path)) {
            $script:Files++
            Write-Log "  Deleted (long path): $Path" 'Green'
            return
        }
    } catch {}

    $script:Failed += $Path
    Write-Log "  FAILED to delete: $Path" 'Red'
}

function Remove-RegKeySafe {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    if ($ScanOnly) { Write-Log "  [scan] Would remove registry key: $Path" 'DarkYellow'; return $true }
    try {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
        return $true
    } catch {
        Write-Log "  FAILED registry key: $Path ($($_.Exception.Message))" 'Red'
        return $false
    }
}

# -------------------------------------------------------------------- banner --
Write-Host ""
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "                       A D O B E   N U K E" -ForegroundColor Cyan
Write-Host "        Aggressive, exhaustive Adobe removal utility v1.1" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host ""
Write-Log "Mode: $(if ($ScanOnly) { 'SCAN ONLY (nothing will be changed)' } else { 'DESTRUCTIVE REMOVAL' })" 'Yellow'
Write-Log "Log file: $script:LogFile" 'Gray'

if (-not $ScanOnly) {
    Write-Host ""
    Write-Host "WARNING: This will PERMANENTLY delete all detected Adobe software," -ForegroundColor Red
    Write-Host "         including processes, services, tasks, registry entries," -ForegroundColor Red
    Write-Host "         folders, files and shortcuts. This cannot be undone." -ForegroundColor Red
    Write-Host ""
    $answer = Read-Host "Type YES (all caps) to continue, anything else to abort"
    if ($answer -ne 'YES') {
        Write-Log "Aborted by user. No changes were made." 'Yellow'
        exit 0
    }
}

# ============================================================================
# PHASE 1 - TERMINATE PROCESSES
# ============================================================================
Write-Heading "PHASE 1/6: Terminating Adobe processes"

function Get-AdobeProcesses {
    $found = @()
    $procs = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)

    # Never terminate ourselves, our launcher, or any ancestor process.
    # (AdobeNuke.exe / the temp .ps1 both contain the word "Adobe".)
    $byId = @{}
    foreach ($p in $procs) { $byId[[int]$p.ProcessId] = $p }
    $protected = New-Object 'System.Collections.Generic.HashSet[int]'
    $cur = [int]$PID
    for ($i = 0; $i -lt 32 -and $cur -gt 0; $i++) {
        if (-not $byId.ContainsKey($cur)) { break }
        [void]$protected.Add($cur)
        $cur = [int]$byId[$cur].ParentProcessId
    }

    $strongNames = @(
        'Adobe','Acrobat','AcroRd32','Photoshop','Illustrator','InDesign','Premiere',
        'AfterFX','Lightroom','Dreamweaver','Animate','Audition','MediaEncoder',
        'CCXProcess','CoreSync','CreativeCloud','AdobeIPCBroker','AdobeDesktopService',
        'AdobeGCInvoker','AGSService','AGMService','AdobeCRDaemon','AdobeCollabSync',
        'AdobeUpdateService','AdobeARM','AdobeApplicationManager'
    )
    foreach ($p in $procs) {
        $name = [string]$p.Name
        $path = [string]$p.ExecutablePath
        $cmd  = [string]$p.CommandLine

        # Safety: never stop the launcher, this host, or the temp script runner.
        if ($protected.Contains([int]$p.ProcessId)) { continue }
        if ($name -match '(?i)^AdobeNuke') { continue }
        if ($cmd -match '(?i)AdobeNuke') { continue }

        # Match on an "Adobe" path component only - not just anywhere in the
        # command line. Otherwise something innocent like
        # notepad.exe "C:\Notes\adobe ideas.txt" would get killed and the user
        # would lose unsaved work.
        $hit = $false
        if ($path -match '(?i)[\\/]adobe[\\/]') { $hit = $true }
        if ($cmd  -match '(?i)[\\/]adobe[\\/]') { $hit = $true }
        if (-not $hit) {
            foreach ($s in $strongNames) { if ($name -like "*$s*") { $hit = $true; break } }
        }
        if ($hit) { $found += $p }
    }
    $found
}

$adobeProcs = Get-AdobeProcesses
if ($adobeProcs.Count -eq 0) {
    Write-Log "  No Adobe processes running." 'Gray'
} else {
    foreach ($p in $adobeProcs) {
        $label = "{0} (PID {1})" -f $p.Name, $p.ProcessId
        if ($ScanOnly) {
            Write-Log "  [scan] Would stop process: $label" 'DarkYellow'
        } else {
            try {
                Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop
                $script:Procs++
                Write-Log "  Stopped process: $label" 'Green'
            } catch {
                Write-Log "  FAILED to stop process: $label" 'Red'
            }
        }
    }
}
Start-Sleep -Milliseconds 500

# ============================================================================
# PHASE 2 - SERVICES
# ============================================================================
Write-Heading "PHASE 2/6: Stopping and deleting Adobe services"

$svcList = @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | Where-Object {
    $_.Name -match '(?i)adobe|agsservice|agmservice' -or
    $_.DisplayName -match '(?i)adobe' -or
    $_.PathName -match '(?i)adobe'
})
if ($svcList.Count -eq 0) {
    Write-Log "  No Adobe services found." 'Gray'
} else {
    foreach ($s in $svcList) {
        if ($ScanOnly) {
            Write-Log "  [scan] Would delete service: $($s.Name)" 'DarkYellow'
            continue
        }
        try { Stop-Service -Name $s.Name -Force -ErrorAction SilentlyContinue } catch {}
        try {
            & sc.exe stop $s.Name 2>$null | Out-Null
            & sc.exe delete $s.Name 2>$null | Out-Null
            $script:Svcs++
            Write-Log "  Deleted service: $($s.Name) ($($s.DisplayName))" 'Green'
        } catch {
            Write-Log "  FAILED to delete service: $($s.Name)" 'Red'
        }
    }
}

# ============================================================================
# PHASE 3 - SCHEDULED TASKS
# ============================================================================
Write-Heading "PHASE 3/6: Removing Adobe scheduled tasks"

$taskList = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
    $t = $_
    $ex = (($t.Actions | ForEach-Object { "{0} {1}" -f $_.Execute, $_.Arguments }) -join ' ')
    $t.TaskName -match '(?i)adobe|acrobat|creativecloud|gcinvoker' -or
    $t.TaskPath -match '(?i)adobe' -or
    $ex -match '(?i)adobe'
})
if ($taskList.Count -eq 0) {
    Write-Log "  No Adobe scheduled tasks found." 'Gray'
} else {
    foreach ($t in $taskList) {
        $label = "{0}{1}" -f $t.TaskPath, $t.TaskName
        if ($ScanOnly) {
            Write-Log "  [scan] Would unregister task: $label" 'DarkYellow'
            continue
        }
        try {
            Disable-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -ErrorAction SilentlyContinue | Out-Null
            Unregister-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -Confirm:$false -ErrorAction Stop
            $script:Tasks++
            Write-Log "  Removed task: $label" 'Green'
        } catch {
            Write-Log "  FAILED to remove task: $label" 'Red'
        }
    }
}

# ============================================================================
# PHASE 4 - REGISTRY
# ============================================================================
Write-Heading "PHASE 4/6: Scrubbing Adobe registry entries"

# 4a. Uninstall entries
$uninstallRoots = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
    'HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
)
foreach ($root in $uninstallRoots) {
    if (-not (Test-Path -LiteralPath $root)) { continue }
    $keys = @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue)
    foreach ($key in $keys) {
        $props = Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction SilentlyContinue
        if (-not $props) { continue }
        $display   = [string]$props.DisplayName
        $publisher = [string]$props.Publisher
        $uninstall = [string]$props.UninstallString
        $match = $display   -match '(?i)adobe|acrobat|photoshop|illustrator|indesign|premiere|after effects|lightroom|creative cloud|dreamweaver|animate|audition' -or
                 $publisher -match '(?i)adobe' -or
                 $uninstall -match '(?i)adobe'
        if ($match) {
            if (Remove-RegKeySafe $key.PSPath) {
                $script:RegKeys++
                Write-Log "  $(if ($ScanOnly) {'[scan] Would remove'} else {'Removed'}) uninstall entry: $display" 'Green'
            }
        }
    }
}

# 4b. Software / Classes keys whose names are Adobe-related
$regScanParents = @(
    'HKLM:\SOFTWARE',
    'HKLM:\SOFTWARE\WOW6432Node',
    'HKCU:\SOFTWARE',
    'Registry::HKEY_CLASSES_ROOT'
)
# Anything STARTING with "adobe" is fair game. Product names need word
# boundaries so we don't clobber unrelated keys that merely contain one
# (e.g. an "AnimatedSomething" key is not Adobe Animate).
$namePattern = '(?i)(^adobe|\b(acrobat|photoshop|illustrator|indesign|premiere|after effects|lightroom|creative cloud|creativecloud|ccxprocess|coresync|dreamweaver|animate|audition)\b)'
foreach ($parent in $regScanParents) {
    if (-not (Test-Path -LiteralPath $parent)) { continue }
    $subkeys = @(Get-ChildItem -LiteralPath $parent -ErrorAction SilentlyContinue)
    foreach ($k in $subkeys) {
        if ($k.PSChildName -match $namePattern) {
            if (Remove-RegKeySafe $k.PSPath) {
                $script:RegKeys++
                Write-Log "  $(if ($ScanOnly) {'[scan] Would remove'} else {'Removed'}) registry key: $parent\$($k.PSChildName)" 'Green'
            }
        }
    }
}

# 4c. Run / RunOnce startup entries pointing at Adobe
$runPaths = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
)
foreach ($rp in $runPaths) {
    if (-not (Test-Path -LiteralPath $rp)) { continue }
    $item = Get-ItemProperty -LiteralPath $rp -ErrorAction SilentlyContinue
    if (-not $item) { continue }
    foreach ($prop in $item.PSObject.Properties) {
        if ($prop.Name -like 'PS*') { continue }
        if ([string]$prop.Value -match '(?i)adobe') {
            if ($ScanOnly) {
                Write-Log "  [scan] Would remove startup entry: $rp :: $($prop.Name)" 'DarkYellow'
            } else {
                try {
                    Remove-ItemProperty -LiteralPath $rp -Name $prop.Name -Force -ErrorAction Stop
                    $script:RegKeys++
                    Write-Log "  Removed startup entry: $rp :: $($prop.Name)" 'Green'
                } catch {
                    Write-Log "  FAILED startup entry: $rp :: $($prop.Name)" 'Red'
                }
            }
        }
    }
}

# 4d. App Paths entries resolving into Adobe folders
$appPathRoots = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths'
)
foreach ($apr in $appPathRoots) {
    if (-not (Test-Path -LiteralPath $apr)) { continue }
    foreach ($k in @(Get-ChildItem -LiteralPath $apr -ErrorAction SilentlyContinue)) {
        $v = (Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction SilentlyContinue).'(default)'
        if ([string]$v -match '(?i)adobe') {
            if (Remove-RegKeySafe $k.PSPath) {
                $script:RegKeys++
                Write-Log "  $(if ($ScanOnly) {'[scan] Would remove'} else {'Removed'}) App Path: $($k.PSChildName)" 'Green'
            }
        }
    }
}

# 4e. PATH environment variables
foreach ($scope in @('Machine', 'User')) {
    $p = [Environment]::GetEnvironmentVariable('Path', $scope)
    if (-not $p) { continue }
    $parts   = $p -split ';'
    $kept    = @($parts | Where-Object { $_ -notmatch '(?i)adobe' })
    $dropped = @($parts | Where-Object { $_ -match '(?i)adobe' })
    if (($kept -join ';') -ne $p) {
        foreach ($d in $dropped) { Write-Log "    - PATH entry: $d" 'DarkYellow' }
        if ($ScanOnly) {
            Write-Log "  [scan] Would remove Adobe entries from PATH ($scope scope)" 'DarkYellow'
        } else {
            [Environment]::SetEnvironmentVariable('Path', ($kept -join ';'), $scope)
            $script:RegKeys++
            Write-Log "  Cleaned PATH environment variable ($scope scope)" 'Green'
        }
    }
}

# ============================================================================
# PHASE 5 - FILES AND FOLDERS
# ============================================================================
Write-Heading "PHASE 5/6: Deleting Adobe files and folders"

$PF   = $env:ProgramFiles
$PF86 = ${env:ProgramFiles(x86)}
$PD   = $env:ProgramData
$LA   = $env:LOCALAPPDATA
$RA   = $env:APPDATA
$UP   = $env:USERPROFILE
$PUB  = $env:PUBLIC
$WIN  = $env:WINDIR

# Well-known locations (fast path).
$explicit = @(
    "$PF\Adobe",
    "$PF86\Adobe",
    "$PD\Adobe",
    "$LA\Adobe",
    "$RA\Adobe",
    "$UP\AppData\LocalLow\Adobe",
    "$UP\Documents\Adobe",
    "$PUB\Documents\Adobe",
    "$LA\Adobe Fonts",
    "$RA\Adobe Fonts",
    "$PD\Adobe Fonts",
    "$UP\.adobe",
    "$LA\Programs\Adobe",
    "$LA\Programs\Adobe Creative Cloud",
    "$PD\Microsoft\Windows\Start Menu\Programs\Adobe",
    "$RA\Microsoft\Windows\Start Menu\Programs\Adobe",
    "$PUB\Desktop\Adobe Creative Cloud.lnk",
    "$UP\Desktop\Adobe Creative Cloud.lnk",
    "$WIN\Fonts\AdobeFnt*.lst",
    "$env:TEMP\Adobe*",
    "$WIN\Temp\Adobe*"
)

# Recursive sweep roots (catches Adobe-named items anywhere common software lives).
$scanRoots = @(
    $PF,
    $PF86,
    $PD,
    $LA,
    $RA,
    "$UP\AppData\LocalLow",
    "$UP\Desktop",
    "$PUB\Desktop",
    "$PD\Microsoft\Windows\Start Menu\Programs",
    "$RA\Microsoft\Windows\Start Menu\Programs"
)

$targets = New-Object System.Collections.Generic.List[string]
foreach ($t in $explicit) {
    foreach ($e in @(Expand-WildcardPath $t)) { $targets.Add($e) }
}
foreach ($root in $scanRoots) {
    if (-not (Test-Path -LiteralPath $root)) { continue }

    # Your Desktop is YOURS: a folder like "Desktop\Adobe tutorials" is your
    # own stuff, not an Adobe install, so the recursive sweep skips it there.
    # Only Adobe-named shortcuts (.lnk) are fair game on the Desktop.
    $isDesktopRoot = ($root -eq "$UP\Desktop" -or $root -eq "$PUB\Desktop")

    # Recurse directories only. Deleting a matching folder also deletes its
    # contents, so walking every individual file would be pointless and slow.
    $dirs = @()
    if (-not $isDesktopRoot) {
        $dirs = @(Get-ChildItem -LiteralPath $root -Recurse -Force -Directory -ErrorAction SilentlyContinue -Attributes !ReparsePoint)
    }
    foreach ($d in $dirs) {
        $full = $d.FullName
        # Windows' own CloudStore/INetCache contains mangled tile names that
        # can include "adobe"; those are OS cache, not Adobe installations.
        # Also skip TeX distributions (MiKTeX/TeX Live) and PDF viewer font
        # maps - they ship folders of Adobe-named font metrics that are part
        # of THOSE apps, not Adobe software.
        if ($full -match '(?i)\\CloudStore\\|\\INetCache\\|\\WER\\|\\cMap\\Adobe-|\\MiKTeX\\|\\texlive\\') { continue }
        if ($full -match '(?i)adobe') { $targets.Add($full) }
    }

    # Loose matching files (shortcuts, logs) directly in each scan root.
    foreach ($f in @(Get-ChildItem -LiteralPath $root -Force -File -ErrorAction SilentlyContinue)) {
        if ($isDesktopRoot -and $f.Extension -ne '.lnk') { continue }
        if ($f.FullName -match '(?i)adobe') { $targets.Add($f.FullName) }
    }
}

# Collapse everything inside an Adobe folder into that folder itself. Example:
# 48,000 individual files under C:\Program Files\Adobe -> 1 folder deletion.
$keptPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$collapsed = New-Object System.Collections.Generic.List[string]
foreach ($p in @($targets | Sort-Object { $_.Length })) {
    if ($keptPaths.Contains($p)) { continue }
    $ancestor = Split-Path -Path $p -Parent
    $covered = $false
    while ($ancestor) {
        if ($keptPaths.Contains($ancestor)) { $covered = $true; break }
        $parent = Split-Path -Path $ancestor -Parent
        if ($parent -eq $ancestor) { break }
        $ancestor = $parent
    }
    if (-not $covered) {
        [void]$keptPaths.Add($p)
        $collapsed.Add($p)
    }
}

$uniqueTargets = @($collapsed | Sort-Object { $_.Length } -Descending)
Write-Log "  Found $($uniqueTargets.Count) top-level Adobe target(s) (collapsed from $($targets.Count) raw matches)." 'Gray'

foreach ($p in $uniqueTargets) {
    if (-not (Test-Path -LiteralPath $p)) { continue }
    if ($ScanOnly) {
        Write-Log "  [scan] Would delete: $p" 'DarkYellow'
        continue
    }
    Remove-AdobePath -Path $p
}

# ============================================================================
# PHASE 6 - FINAL SWEEP
# ============================================================================
if (-not $ScanOnly) {
    Write-Heading "PHASE 6/6: Final sweep (respawned processes & locked files)"

    # Re-check processes that may have respawned after services/tasks were removed.
    foreach ($p in @(Get-AdobeProcesses)) {
        try {
            Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
            $script:Procs++
            Write-Log "  Re-stopped respawned process: $($p.Name) (PID $($p.ProcessId))" 'Green'
        } catch {}
    }

    # Retry anything that failed on the first pass.
    $retry = @($script:Failed)
    $script:Failed = @()
    foreach ($p in $retry) {
        if (Test-Path -LiteralPath $p) { Remove-AdobePath -Path $p }
    }
}

# ============================================================================
# SUMMARY
# ============================================================================
Write-Heading "SUMMARY"
if ($ScanOnly) { Write-Log "SCAN ONLY - NO CHANGES WERE MADE." 'Yellow' }
Write-Log "Processes stopped       : $script:Procs" 'White'
Write-Log "Services deleted        : $script:Svcs" 'White'
Write-Log "Scheduled tasks removed : $script:Tasks" 'White'
Write-Log "Registry keys/values    : $script:RegKeys" 'White'
Write-Log "Files/folders deleted   : $script:Files" 'White'
if ($script:Failed.Count -gt 0) {
    Write-Log "Items needing retry     : $($script:Failed.Count)" 'Yellow'
    foreach ($f in $script:Failed) { Write-Log "    $f" 'Yellow' }
    Write-Log "Reboot your PC, then run this tool again to finish the cleanup." 'Yellow'
} else {
    Write-Log "All detected items were handled successfully." 'Green'
}
Write-Log "Full log: $script:LogFile" 'Gray'

if (-not $ScanOnly) {
    Write-Host ""
    $rb = Read-Host "A reboot is strongly recommended. Reboot now? (y/N)"
    if ($rb -match '^[yY]') {
        Write-Log "Rebooting now..." 'Yellow'
        Restart-Computer -Force
    } else {
        Write-Log "Please reboot manually when convenient." 'Yellow'
    }
}

Write-Host ""
exit 0
