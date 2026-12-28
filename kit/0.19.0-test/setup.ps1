# Puts PTech VitalWatch on this PC for the person who is signed in, or takes it off with -Remove.
# No administrator rights needed. Works with the Windows PowerShell that comes with Windows.
param([switch]$Remove, [switch]$Wait)
$ErrorActionPreference = "Stop"

$Name     = "PTech VitalWatch"
$Version  = "0.19.0-test"
$Dir      = Join-Path $env:LOCALAPPDATA "Programs\$Name"
$Private  = Join-Path $env:LOCALAPPDATA "PTech Care Link Test"
$Shared   = Join-Path $env:ProgramData "PTech Care Link"       # the name Triage looks for; it stays
# The program was called PTech Care Link before version 0.10. That copy is taken off, so there are never two.
$OldName  = "PTech Care Link"
$OldDir   = Join-Path $env:LOCALAPPDATA "Programs\$OldName"
$Shortcut = Join-Path ([Environment]::GetFolderPath("Programs")) "$Name.lnk"
$Exe      = Join-Path $Dir "PTechVitalWatch.exe"
$RegKey   = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$Name"
$RunKey   = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$TaskName = $Name
$HelperTask = "PTech VitalWatch Drive Check"

function Get-TrustedProgramFilesDir {
    try {
        $view = if ([Environment]::Is64BitOperatingSystem) { [Microsoft.Win32.RegistryView]::Registry64 } else { [Microsoft.Win32.RegistryView]::Default }
        $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, $view)
        try {
            $sub = $base.OpenSubKey("SOFTWARE\Microsoft\Windows\CurrentVersion")
            try {
                if ($sub) {
                    $val = [string]$sub.GetValue("ProgramFilesDir")
                    if ($val -and [IO.Path]::IsPathRooted($val)) { return $val }
                }
            } finally { if ($sub) { $sub.Dispose() } }
        } finally { $base.Dispose() }
    } catch {}
    return [Environment]::GetFolderPath("ProgramFiles")
}

function Get-TrustedProgramDataDir {
    $val = [Environment]::GetFolderPath("CommonApplicationData")
    if ($val -and [IO.Path]::IsPathRooted($val)) { return $val }
    return "C:\ProgramData"
}

$HelperDir  = Join-Path (Get-TrustedProgramFilesDir) "PTech VitalWatch"
$HelperData = Join-Path (Get-TrustedProgramDataDir) "PTech VitalWatch"

function Register-Watchdog {
    # Per-user scheduled task (no admin rights): starts at sign-in and checks every 5 minutes in case
    # VitalWatch crashed or was closed by accident. --background exits silently if a copy is already running.
    try {
        $action    = New-ScheduledTaskAction -Execute $Exe -Argument "--background" -WorkingDirectory $Dir
        $user      = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        $atLogon   = New-ScheduledTaskTrigger -AtLogOn -User $user
        $repeat    = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5)
        $repeat.Repetition.StopAtDurationEnd = $false
        $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -Hidden -ExecutionTimeLimit ([TimeSpan]::Zero)
        $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
        try {
            Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger @($atLogon, $repeat) -Settings $settings -Principal $principal -Force | Out-Null
        } catch {
            # Some PCs want an administrator for a sign-in trigger. The Run entry already starts it at sign-in.
            Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $repeat -Settings $settings -Principal $principal -Force | Out-Null
        }
    } catch {
        Write-Host "Could not set up the watchdog task ($($_.Exception.Message)). VitalWatch will still start when you sign in."
    }
}

function Unregister-Watchdog {
    try {
        if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction Stop
        }
    } catch {
        Write-Host "Could not remove the watchdog task $TaskName ($($_.Exception.Message))."
    }
}

function Test-IsAdmin {
    try {
        $me = [Security.Principal.WindowsIdentity]::GetCurrent()
        return ([Security.Principal.WindowsPrincipal]::new($me)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Test-TaskNotFoundError($err) {
    if ($null -eq $err) { return $false }
    $ex = $err.Exception
    while ($null -ne $ex) {
        $hr = $ex.HResult
        if ($hr -eq -2147024894 -or $hr -eq -2147024893) { return $true }
        $ex = $ex.InnerException
    }
    return $false
}

function Get-HelperTaskState([string]$name) {
    try {
        $svc = New-Object -ComObject "Schedule.Service"
        $svc.Connect()
        $folder = $svc.GetFolder("\")
        try {
            $task = $folder.GetTask($name)
            return @{ status = "found"; task = $task; folder = $folder; message = "" }
        } catch {
            if (Test-TaskNotFoundError $_) {
                return @{ status = "missing"; task = $null; folder = $folder; message = "" }
            }
            return @{ status = "error"; task = $null; folder = $folder; message = [string]$_.Exception.Message }
        }
    } catch {
        return @{ status = "error"; task = $null; folder = $null; message = [string]$_.Exception.Message }
    }
}

function ConvertTo-UInt32Mask([int]$mask) {
    return [BitConverter]::ToUInt32([BitConverter]::GetBytes($mask), 0)
}

function Test-RightsSafeForUsers([uint32]$mask) {
    $writeMask = [uint32]0x500D0156
    if (($mask -band $writeMask) -ne 0) { return $false }
    return ($mask -eq [uint32]0x000200A9 -or $mask -eq [uint32]0x001200A9)
}

function Test-LockedAcl([string]$path, [bool]$isDir, [string[]]$allowedOwners = @('S-1-5-18', 'S-1-5-32-544'), [string[]]$fullControlSids = @('S-1-5-18', 'S-1-5-32-544')) {
    try {
        $acl = Get-Acl -LiteralPath $path
        if (-not $acl.AreAccessRulesProtected) { return $false }
        $ownerSid = $acl.GetOwner([System.Security.Principal.SecurityIdentifier]).Value
        if ($ownerSid -notin $allowedOwners) { return $false }
        $expectedCount = $fullControlSids.Count + 1
        $rules = @($acl.Access)
        if ($rules.Count -ne $expectedCount) { return $false }
        $seen = @{}
        $fullMask = [uint32]0x001F01FF
        $expectedInherit = if ($isDir) { [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit' } else { [System.Security.AccessControl.InheritanceFlags]::None }
        foreach ($rule in $rules) {
            if ($rule.IsInherited) { return $false }
            if ($rule.AccessControlType -ne [System.Security.AccessControl.AccessControlType]::Allow) { return $false }
            if ($rule.InheritanceFlags -ne $expectedInherit -or $rule.PropagationFlags -ne [System.Security.AccessControl.PropagationFlags]::None) { return $false }
            $sid = $rule.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value
            if ($seen.ContainsKey($sid)) { return $false }
            $seen[$sid] = $true
            $m = ConvertTo-UInt32Mask ([int]$rule.FileSystemRights)
            if ($sid -in $fullControlSids) {
                if (($m -band $fullMask) -ne $fullMask) { return $false }
            } elseif ($sid -eq 'S-1-5-32-545') {
                if (-not (Test-RightsSafeForUsers $m)) { return $false }
            } else {
                return $false
            }
        }
        foreach ($req in $fullControlSids) { if (-not $seen.ContainsKey($req)) { return $false } }
        if (-not $seen.ContainsKey('S-1-5-32-545')) { return $false }
        return $true
    } catch {
        return $false
    }
}

function Get-FileIdentity([string]$path) {
    $fsutil = Join-Path ([Environment]::SystemDirectory) 'fsutil.exe'
    $out = (& $fsutil file queryfileid $path 2>$null) -join ' '
    if ($LASTEXITCODE -ne 0) { return '' }
    if ($out -match '0x[0-9a-fA-F]+') { return $Matches[0].ToLowerInvariant() }
    return ''
}

function Remove-HelperDirContents([string]$dirPath, [string[]]$allowedNames, [string]$tempPattern, [string[]]$allowedOwners = @('S-1-5-18', 'S-1-5-32-544'), [string[]]$fullControlSids = @('S-1-5-18', 'S-1-5-32-544')) {
    $issues = @()
    if (-not (Test-Path -LiteralPath $dirPath)) { return $issues }
    $dirItem = Get-Item -LiteralPath $dirPath -Force
    if ($dirItem.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        return @("$dirPath (is a link, left alone)")
    }
    if (-not $dirItem.PSIsContainer) {
        return @("$dirPath (not a folder, left alone)")
    }
    if (-not (Test-LockedAcl $dirPath $true $allowedOwners $fullControlSids)) {
        return @("$dirPath (untrusted folder owner or permissions, left alone)")
    }
    $dirId = Get-FileIdentity $dirPath
    if (-not $dirId) {
        return @("$dirPath (could not verify folder identity, left alone)")
    }
    $verifyDirStable = {
        if (-not (Test-Path -LiteralPath $dirPath)) { return $false }
        $it = Get-Item -LiteralPath $dirPath -Force
        if (-not $it.PSIsContainer -or ($it.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
        if ((Get-FileIdentity $dirPath) -ne $dirId) { return $false }
        return (Test-LockedAcl $dirPath $true $allowedOwners $fullControlSids)
    }
    # Holding the directory as cwd opens it without FILE_SHARE_DELETE on NTFS.
    $pushed = $false
    try {
        try {
            Push-Location -LiteralPath $dirPath -ErrorAction Stop
            $pushed = $true
        } catch {
            return @("$dirPath (could not pin folder during cleanup, left alone)")
        }
        if (-not (& $verifyDirStable)) {
            return @("$dirPath (folder changed or became untrusted, left alone)")
        }
        $unexpected = $false
        foreach ($entry in @(Get-ChildItem -LiteralPath $dirPath -Force)) {
            if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                $issues += "$($entry.FullName) (is a link, left alone)"
                $unexpected = $true
                continue
            }
            if ($entry.PSIsContainer) {
                $issues += "$($entry.FullName) (unexpected subfolder, left alone)"
                $unexpected = $true
                continue
            }
            $isAllowed = ($allowedNames -contains $entry.Name) -or ($tempPattern -and $entry.Name -match $tempPattern)
            if (-not $isAllowed) {
                $issues += "$($entry.FullName) (unexpected file, left alone)"
                $unexpected = $true
                continue
            }
            $deleted = $false
            $lastErr = ""
            for ($i = 0; $i -lt 5; $i++) {
                if (-not (& $verifyDirStable)) {
                    $issues += "$dirPath (folder changed or became untrusted, stopped cleanup)"
                    return $issues
                }
                if (-not (Test-Path -LiteralPath $entry.FullName)) {
                    $deleted = $true
                    break
                }
                $cur = Get-Item -LiteralPath $entry.FullName -Force
                if ($cur.PSIsContainer -or ($cur.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    $lastErr = "entry changed or became a link, left alone"
                    $unexpected = $true
                    break
                }
                try {
                    Remove-Item -LiteralPath $entry.FullName -Force -ErrorAction Stop
                    $deleted = $true
                    break
                } catch {
                    $lastErr = [string]$_.Exception.Message
                    Start-Sleep -Milliseconds 300
                }
            }
            if (-not $deleted) {
                $issues += "$($entry.FullName) ($lastErr)"
            }
        }
    } finally {
        if ($pushed) { Pop-Location }
    }
    if (-not (& $verifyDirStable)) {
        if (Test-Path -LiteralPath $dirPath) {
            $issues += "$dirPath (folder changed or became untrusted, left alone)"
        }
        return $issues
    }
    $remaining = @(Get-ChildItem -LiteralPath $dirPath -Force -ErrorAction SilentlyContinue)
    if ($remaining.Count -eq 0) {
        try {
            [IO.Directory]::Delete($dirPath, $false)
        } catch {
            $issues += "$dirPath ($($_.Exception.Message))"
        }
    } elseif (-not $unexpected) {
        $issues += "$dirPath (not empty, left alone)"
    }
    return $issues
}

function Remove-DriveHealthHelper {
    # Removes the optional elevated drive health helper (exact root task, recognized files only, empty folders)
    # and verifies everything is gone. When unelevated (e.g. Settings > Apps), report clearly without blocking.
    $left = @()
    $isAdmin = Test-IsAdmin
    $state = Get-HelperTaskState $HelperTask
    if ($state.status -eq "error") {
        if ($isAdmin) { $left += "task $HelperTask (could not query: $($state.message))" }
        else { $left += "task $HelperTask (could not check)" }
    } elseif ($state.status -eq "found") {
        if ($isAdmin) {
            try {
                try { $state.task.Stop(0) } catch {}
                for ($i = 0; $i -lt 6; $i++) {
                    if ($state.task.State -ne 4) { break }
                    Start-Sleep -Milliseconds 500
                }
                $state.folder.DeleteTask($HelperTask, 0)
            } catch {
                $left += "task $HelperTask ($($_.Exception.Message))"
            }
            $verify = Get-HelperTaskState $HelperTask
            if ($verify.status -eq "found") {
                $msg = "task $HelperTask (still present)"
                if ($msg -notin $left) { $left += $msg }
            } elseif ($verify.status -eq "error") {
                $left += "task $HelperTask (could not verify removal: $($verify.message))"
            }
        } else {
            $left += "task $HelperTask"
        }
    }

    $targets = @(
        @{ path = $HelperData; allowed = @("drive-health.json"); temp = '^\.drive-health-[0-9a-fA-F]{32}\.tmp$' },
        @{ path = $HelperDir;  allowed = @("drivecheck.ps1");    temp = '^\.drivecheck-[0-9a-fA-F]{32}\.tmp$' }
    )
    foreach ($t in $targets) {
        if (-not (Test-Path -LiteralPath $t.path)) { continue }
        if ($isAdmin) {
            foreach ($issue in @(Remove-HelperDirContents $t.path $t.allowed $t.temp)) {
                if ($issue) { $left += $issue }
            }
            if ((Test-Path -LiteralPath $t.path) -and -not ($left | Where-Object { $_ -like "$($t.path)*" })) {
                $left += "$($t.path) (still present)"
            }
        } else {
            $left += $t.path
        }
    }

    if ($isAdmin) { return $left }
    return $left
}

function Stop-CareLink {
    # Only VitalWatch itself and its own window: never the PC's own browser windows.
    $window = Join-Path $Private "window"
    foreach ($p in Get-CimInstance Win32_Process) {
        $line = [string]$p.CommandLine
        $path = [string]$p.ExecutablePath
        $ours = ($path -eq $Exe) -or ($path -and $path.StartsWith($OldDir + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) -or
                ($p.Name -match '^(msedge|chrome)\.exe$' -and $line.IndexOf($window, [StringComparison]::OrdinalIgnoreCase) -ge 0)
        if ($ours) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }
    }
    Start-Sleep -Seconds 1
}

function Remove-Folder($path) {
    # A folder that is a link to somewhere else is left alone.
    if (-not (Test-Path -LiteralPath $path)) { return }
    if ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "$path is a link to another folder, so it was left alone." }
    for ($i = 0; ; $i++) {
        try { [IO.Directory]::Delete($path, $true); return } catch { if ($i -ge 4) { throw }; Start-Sleep -Seconds 1 }
    }
}

function Remove-OldName {
    $link = Join-Path ([Environment]::GetFolderPath("Programs")) "$OldName.lnk"
    if (Test-Path -LiteralPath $link) { Remove-Item -LiteralPath $link -Force }
    $key = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$OldName"
    if (Test-Path -Path $key) { Remove-Item -Path $key -Recurse -Force }
    Remove-ItemProperty -Path $RunKey -Name $OldName -ErrorAction SilentlyContinue
    try { Remove-Folder $OldDir } catch { Write-Host "Could not delete the old folder $OldDir. It is no longer used." }
}

function Save-ConnectFile {
    $src = Join-Path $PSScriptRoot "connect.json"
    if (-not (Test-Path -LiteralPath $src)) { return }
    try {
        $item = Get-Item -LiteralPath $src -Force
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            Write-Host "Skipped connect.json (not a regular file)."
            return
        }
        if ($item.Length -le 0 -or $item.Length -gt 2048) {
            Write-Host "Skipped connect.json (unexpected size)."
            return
        }
        $bytes = [IO.File]::ReadAllBytes($src)
        if ($bytes.Length -le 0 -or $bytes.Length -gt 2048) {
            Write-Host "Skipped connect.json (unexpected size)."
            return
        }
        $text = [System.Text.Encoding]::UTF8.GetString($bytes)
        $data = $text | ConvertFrom-Json
        if ($null -eq $data -or $data -is [array] -or $data -isnot [PSCustomObject]) {
            Write-Host "Skipped connect.json (invalid format)."
            return
        }
        $vProp = $data.PSObject.Properties["v"]
        $fdProp = $data.PSObject.Properties["frontDesk"]
        $invProp = $data.PSObject.Properties["invite"]
        if ($null -eq $vProp -or $null -eq $fdProp -or $null -eq $invProp) {
            Write-Host "Skipped connect.json (missing fields)."
            return
        }
        $v = $vProp.Value
        $fd = $fdProp.Value
        $inv = $invProp.Value
        if (-not (($v -is [int] -or $v -is [long]) -and $v -eq 1)) {
            Write-Host "Skipped connect.json (unsupported version)."
            return
        }
        if ($fd -isnot [string] -or $fd -notmatch '^https://[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}(:\d{1,5})?/?\z') {
            Write-Host "Skipped connect.json (invalid address)."
            return
        }
        if ($inv -isnot [string] -or $inv -cnotmatch '^[A-Za-z0-9_-]{43}\z') {
            Write-Host "Skipped connect.json (invalid link)."
            return
        }
        if (Test-Path -LiteralPath $Private) {
            if ((Get-Item -LiteralPath $Private -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
                Write-Host "Skipped connect.json (private folder is a link)."
                return
            }
        } else {
            New-Item -ItemType Directory -Path $Private -Force | Out-Null
        }
        $dst = Join-Path $Private "connect.json"
        if ((Test-Path -LiteralPath $dst) -and ((Get-Item -LiteralPath $dst -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            Write-Host "Skipped connect.json (destination is a link)."
            return
        }
        $tmp = Join-Path $Private (".connect-" + [Guid]::NewGuid().ToString("N") + ".tmp")
        try {
            $acl = New-Object System.Security.AccessControl.FileSecurity
            $acl.SetAccessRuleProtection($true, $false)
            $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
            $rule = New-Object System.Security.AccessControl.FileSystemAccessRule($me, [System.Security.AccessControl.FileSystemRights]::FullControl, [System.Security.AccessControl.AccessControlType]::Allow)
            $acl.AddAccessRule($rule)
            # Locked to this user while still empty, then filled.
            [IO.File]::WriteAllBytes($tmp, (New-Object byte[] 0))
            Set-Acl -LiteralPath $tmp -AclObject $acl
            [IO.File]::WriteAllBytes($tmp, $bytes)
            Move-Item -LiteralPath $tmp -Destination $dst -Force
        } finally {
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        }
        Write-Host "Saved connection link for first start."
    } catch {
        Write-Host "Skipped connect.json (could not be validated or saved)."
    }
}

function Install-CareLink {
    $from = Join-Path $PSScriptRoot "program"
    if (-not (Test-Path -LiteralPath (Join-Path $from "PTechVitalWatch.exe"))) { throw "The program folder is missing. Unzip the whole download first, then start the installer from the unzipped folder." }
    Unregister-Watchdog
    Stop-CareLink
    Remove-OldName
    Remove-Folder $Dir
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    Copy-Item -Path (Join-Path $from "*") -Destination $Dir -Recurse -Force
    Copy-Item -LiteralPath $PSCommandPath -Destination (Join-Path $Dir "setup.ps1") -Force

    $link = (New-Object -ComObject WScript.Shell).CreateShortcut($Shortcut)
    $link.TargetPath = $Exe
    $link.WorkingDirectory = $Dir
    $link.IconLocation = "$Exe,0"
    $link.Description = "PTech VitalWatch (test version)"
    $link.Save()

    New-Item -Path $RegKey -Force | Out-Null
    $values = @{
        DisplayName = "$Name (test version)"; DisplayVersion = $Version; Publisher = "Perrone Technologies"
        InstallLocation = $Dir; DisplayIcon = $Exe
        UninstallString = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $Dir 'setup.ps1')`" -Remove -Wait"
    }
    foreach ($k in $values.Keys) { Set-ItemProperty -Path $RegKey -Name $k -Value $values[$k] }
    foreach ($k in "NoModify", "NoRepair") { Set-ItemProperty -Path $RegKey -Name $k -Value 1 -Type DWord }
    # Starts by the clock, without a window, when this person signs in.
    if (-not (Test-Path -Path $RunKey)) { New-Item -Path $RunKey -Force | Out-Null }
    Set-ItemProperty -Path $RunKey -Name $Name -Value "`"$Exe`" --background"
    Register-Watchdog
    Save-ConnectFile
    Start-Process -FilePath $Exe -ArgumentList "--background"

    Write-Host "PTech VitalWatch is installed and running."
    Write-Host "Look for its icon by the clock. If it is not there, click the ^ arrow next to the clock."
}

function Remove-CareLink {
    Set-Location ([IO.Path]::GetTempPath())
    Unregister-Watchdog
    Stop-CareLink
    Remove-OldName
    $left = @()
    $helperNeedsAdmin = @()
    $isAdmin = Test-IsAdmin
    foreach ($d in $Shared, $Private, $Dir) { try { Remove-Folder $d } catch { $left += "$d ($($_.Exception.Message))" } }
    foreach ($item in @(Remove-DriveHealthHelper)) {
        if (-not $item) { continue }
        if ($isAdmin) { $left += $item } else { $helperNeedsAdmin += $item }
    }
    if ($left) { throw "Could not remove: $($left -join '; '). Close VitalWatch and Triage, then try again." }
    if (Test-Path -LiteralPath $Shortcut) { Remove-Item -LiteralPath $Shortcut -Force }
    if (Test-Path -Path $RegKey) { Remove-Item -Path $RegKey -Recurse -Force }
    Remove-ItemProperty -Path $RunKey -Name $Name -ErrorAction SilentlyContinue
    if ($helperNeedsAdmin.Count -gt 0) {
        Write-Host "PTech VitalWatch was removed for this user, but the drive health helper remains (needs administrator rights): $($helperNeedsAdmin -join '; '). Use Triage's Remove button or run Remove VitalWatch.bat as administrator to finish removing it."
    } else {
        Write-Host "PTech VitalWatch is off this PC."
    }
}

$code = 0
try { if ($Remove) { Remove-CareLink } else { Install-CareLink } }
catch { Write-Host $_.Exception.Message; $code = 1 }
if ($Wait) { Read-Host "Press Enter to close" | Out-Null }
exit $code
