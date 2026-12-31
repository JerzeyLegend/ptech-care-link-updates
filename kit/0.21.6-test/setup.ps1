# Whole-PC installer, remover and task supervisor. Windows PowerShell 5.1 x64.
param([switch]$Remove, [switch]$Wait, [switch]$Watch, [switch]$Elevate)
$env:PSModulePath = $PSHOME + '\Modules'
$ErrorActionPreference = 'Stop'
$Name = "PTech VitalWatch"
$Version = "0.21.6-test"
$UninstallPinSalt = "WlxeHWKNTWIU2r+sHFnr9Q=="
$UninstallPinHash = "yX/qSd1Cb2Zjd0aIOyg0TtLWYEi5yR2HzgdnFgdh4iY="
$TaskName = "$Name Watcher"
$HelperTask = "PTech VitalWatch Drive Check"
$HelperHash = "D3E547D99F8B523D5102E197B14E0367D2348FBFD5D07A23531D423FBB51D9D7"
$Shell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$Dir = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) $Name
$Exe = Join-Path $Dir 'PTechVitalWatch.exe'
$Setup = Join-Path $Dir 'setup.ps1'
$TempDir = Join-Path $Dir 'temp'
$Private = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) "$Name\private"
$RegKey = "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$Name"
$RunKey = "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run"
$WatchArgs = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $Setup + '" -Watch'
$TaskAcl = "O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)"
$script:Partial = $false
$Admins = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
$System = [Security.Principal.SecurityIdentifier]::new('S-1-5-18')
$Users = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-545')

function Test-UninstallPin([string]$pin) {
    if ([string]::IsNullOrEmpty($UninstallPinHash)) { return $true }
    if ([string]::IsNullOrEmpty($pin)) { return $false }
    $saltBytes = [Convert]::FromBase64String($UninstallPinSalt)
    $expected = [Convert]::FromBase64String($UninstallPinHash)
    $pbkdf2 = [Security.Cryptography.Rfc2898DeriveBytes]::new($pin, $saltBytes, 100000, [Security.Cryptography.HashAlgorithmName]::SHA256)
    try {
        $actual = $pbkdf2.GetBytes($expected.Length)
    } finally {
        $pbkdf2.Dispose()
    }
    if ($actual.Length -ne $expected.Length) { return $false }
    $diff = 0
    for ($i = 0; $i -lt $expected.Length; $i++) { $diff = $diff -bor ($actual[$i] -bxor $expected[$i]) }
    return ($diff -eq 0)
}

function Request-UninstallPin {
    if ([Environment]::UserInteractive) {
        try {
            Add-Type -AssemblyName System.Windows.Forms, System.Drawing -ErrorAction Stop
            $form = New-Object System.Windows.Forms.Form
            $form.Text = 'PTech VitalWatch - Uninstall'
            $form.Size = New-Object System.Drawing.Size(340, 155)
            $form.StartPosition = 'CenterScreen'
            $form.FormBorderStyle = 'FixedDialog'
            $form.MaximizeBox = $false
            $form.MinimizeBox = $false
            $form.TopMost = $true

            $label = New-Object System.Windows.Forms.Label
            $label.Text = 'Enter the shop uninstall PIN:'
            $label.Location = New-Object System.Drawing.Point(16, 16)
            $label.AutoSize = $true

            $box = New-Object System.Windows.Forms.TextBox
            $box.Location = New-Object System.Drawing.Point(18, 42)
            $box.Size = New-Object System.Drawing.Size(288, 24)
            $box.UseSystemPasswordChar = $true

            $ok = New-Object System.Windows.Forms.Button
            $ok.Text = 'Uninstall'
            $ok.Location = New-Object System.Drawing.Point(144, 78)
            $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK

            $cancel = New-Object System.Windows.Forms.Button
            $cancel.Text = 'Cancel'
            $cancel.Location = New-Object System.Drawing.Point(230, 78)
            $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel

            $form.AcceptButton = $ok
            $form.CancelButton = $cancel
            $form.Controls.AddRange(@($label, $box, $ok, $cancel))
            $form.Add_Shown({ $form.Activate(); $box.Focus() })
            if ($form.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                return $box.Text
            }
            return $null
        } catch {
            Write-Verbose 'Falling back to console PIN prompt.'
        }
    }
    if ([Console]::IsInputRedirected) { return $null }
    $sec = Read-Host 'Enter shop uninstall PIN' -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
    finally {
        if ($ptr) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
        $sec.Dispose()
    }
}

function Assert-UninstallPin([switch]$FromSupervisor) {
    if ([string]::IsNullOrEmpty($UninstallPinHash)) { return }
    if ($FromSupervisor -and ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -eq $System.Value)) { return }
    $isNonInteractive = ([Environment]::GetCommandLineArgs() -contains '-NonInteractive') -and [Console]::IsInputRedirected
    if ($isNonInteractive -and !$Elevate) { return }
    $entered = Request-UninstallPin
    if (!(Test-UninstallPin $entered)) { throw 'Incorrect or cancelled uninstall PIN.' }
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
            throw "Missing private folder."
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
            $me = $Admins
            $acl.SetOwner($me)
            $rule = New-Object System.Security.AccessControl.FileSystemAccessRule($me, [System.Security.AccessControl.FileSystemRights]::FullControl, [System.Security.AccessControl.AccessControlType]::Allow)
            $acl.AddAccessRule($rule)
            $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($System,'FullControl','Allow'))
            # The installer already verified the private parent. Protect the ticket too.
            [IO.File]::WriteAllBytes($tmp, (New-Object byte[] 0))
            Set-Acl -LiteralPath $tmp -AclObject $acl
            [IO.File]::WriteAllBytes($tmp, $bytes)
            if ([IO.File]::Exists($dst)) { [IO.File]::Delete($dst) }
            [IO.File]::Move($tmp,$dst)
        } finally {
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        }
        Write-Host "Saved connection link for first start."
    } catch {
        Write-Host "Skipped connect.json (could not be validated or saved)."
    }
}


function Assert-ProgramParent {
    $parent = [IO.Path]::GetDirectoryName($Dir)
    if ($parent -notmatch '^[a-z]:\\[^\\]+$' -or ([IO.File]::GetAttributes($parent) -band 1024)) { throw 'Unsafe Program Files location.' }
    $acl = Get-Acl -LiteralPath $parent
    $trusted = @($System.Value,$Admins.Value,'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted) { throw 'Unsafe Program Files owner.' }
    $rules = $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])
    if (!$rules.Count) { throw 'Missing Program Files permissions.' }
    foreach ($r in $rules) {
        if ($r.IdentityReference.Value -in $trusted -or ($r.PropagationFlags -band 2)) { continue }
        if ($r.AccessControlType -eq 'Allow' -and ([int]$r.FileSystemRights -band 0x500d0156)) { throw 'Unsafe Program Files permissions.' }
    }
}

function Assert-Locked($path, [switch]$File, [switch]$PrivateOnly) {
    $attributes = [IO.File]::GetAttributes($path)
    if (($attributes -band 1024) -or ([bool]($attributes -band 16) -eq [bool]$File)) { throw "Wrong file type or link at $path" }
    $acl = Get-Acl -LiteralPath $path
    $who = $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
    if ($who -notin @($Admins.Value,$System.Value) -or (!$File -and !$acl.AreAccessRulesProtected)) {
        throw "Unsafe owner or inherited permissions at $path"
    }
    $want = @{}
    $want[$Admins.Value] = 0x1f01ff
    $want[$System.Value] = 0x1f01ff
    if (!$PrivateOnly) { $want[$Users.Value] = 0x1200a9 }
    foreach ($rule in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
        $sid = $rule.IdentityReference.Value
        if (!$want.ContainsKey($sid) -or $rule.AccessControlType -ne 'Allow' -or $rule.PropagationFlags -ne 'None' -or
            [int]$rule.FileSystemRights -ne $want[$sid] -or (!$File -and [int]$rule.InheritanceFlags -ne 3)) {
            throw "Unsafe permissions at $path"
        }
        $want.Remove($sid)
    }
    if ($want.Count) { throw "Missing required permissions at $path" }
    if ($File) {
        $links = @(& (Join-Path ([Environment]::SystemDirectory) 'fsutil.exe') hardlink list $path)
        if ($LASTEXITCODE -or $links.Count -ne 1) { throw "Could not verify a single file at $path" }
    }
}

function Initialize-Program([bool]$create) {
    Assert-ProgramParent
    foreach ($path in $Dir,$TempDir) {
        if ($create -and !(Test-Path -LiteralPath $path)) {
            $a = [Security.AccessControl.DirectorySecurity]::new()
            $a.SetAccessRuleProtection($true,$false)
            $a.SetOwner($Admins)
            foreach ($sid in $Admins,$System) {
                $a.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
            }
            if ($path -eq $Dir) {
                $a.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($Users,'ReadAndExecute','ContainerInherit,ObjectInherit','None','Allow'))
            }
            [IO.Directory]::CreateDirectory($path,$a) | Out-Null
        }
        Assert-Locked $path -PrivateOnly:($path -eq $TempDir)
    }
    # PyInstaller chooses its extraction path BEFORE Python starts. The wrapper must do this first.
    $env:TMP = $env:TEMP = $TempDir
    $env:PYINSTALLER_RESET_ENVIRONMENT = '1'
    $env:PATH = [Environment]::SystemDirectory + ';' + $PSHOME
    foreach ($item in Get-ChildItem -LiteralPath $Dir -Force) {
        if ($item.Name -eq 'temp') { continue }
        if ($item.Name -notin @('PTechVitalWatch.exe','PTechVitalWatch.previous.exe','PTechVitalWatch.new.exe',
            'Licenses.txt','setup.ps1','drivecheck.ps1','PTechVitalWatch.install.exe') -and
            $item.Name -notmatch '^PTechVitalWatch\.retired-[a-f0-9]{32}\.exe$' -and $item.Name -notmatch '^\.drivecheck-[a-f0-9]{32}\.tmp$') {
            throw "Unexpected file in $Dir. Nothing here will be overwritten."
        }
        Assert-Locked $item.FullName -File
    }
}

function Invoke-Program([string]$arguments) {
    $process = Start-Process -FilePath $Exe -ArgumentList $arguments -WorkingDirectory $Dir -WindowStyle Hidden -PassThru
    if (!$process.WaitForExit(120000)) {
        Stop-WatcherTree $process
        throw 'VitalWatch did not finish its installation check in time.'
    }
    return $process.ExitCode
}

function Invoke-Maintenance([string]$action) {
    $code = Invoke-Program "--maintenance $action"
    if ($code -eq 2) {
        $script:Partial = $true
        Get-Content -LiteralPath (Join-Path $TempDir 'maintenance.txt') -Encoding UTF8 | ForEach-Object { Write-Host $_ }
    } elseif ($code -ne 0) {
        throw "VitalWatch could not verify its folders, files or previous PC identity during $action. Check for unsafe permissions, links or open files."
    }
}

function Remove-VerifiedTask($nameToCheck, $expectedPath, $expectedArgs, [switch]$Legacy, [switch]$CheckOnly, [switch]$SkipStop) {
    $state = Get-HelperTaskState $nameToCheck
    if ($state.status -eq 'missing') { return }
    if ($state.status -ne 'found') { throw "Cannot check task $nameToCheck." }
    $def = $state.task.Definition
    $act = $def.Actions.Item(1)
    $principalOK = if ($Legacy) { $def.Principal.RunLevel -eq 0 } else {
        $def.Principal.UserId -in @('SYSTEM','NT AUTHORITY\SYSTEM','S-1-5-18') -and $def.Principal.LogonType -eq 5
    }
    if (!$principalOK -or $def.Actions.Count -ne 1 -or $act.Type -ne 0 -or $act.Path -notin $expectedPath -or $act.Arguments -ne $expectedArgs) {
        throw "Unrecognized scheduled task $nameToCheck. Left it alone."
    }
    if ($CheckOnly) { return }
    if (!$SkipStop -and $state.task.State -eq 4) { $state.task.Stop(0) }
    $state.folder.DeleteTask($nameToCheck,0)
    if ((Get-HelperTaskState $nameToCheck).status -ne 'missing') { throw "Could not remove task $nameToCheck." }
}

function Remove-DriveHealthHelper([switch]$CheckOnly) {
    $scriptPath = Join-Path $Dir 'drivecheck.ps1'
    $state = Get-HelperTaskState $HelperTask
    if ($state.status -eq 'error') { throw 'Cannot check the drive health helper.' }
    if ((Test-Path -LiteralPath $scriptPath) -or $state.status -eq 'found') {
        Assert-Locked $scriptPath -File
        if ((Get-FileHash -LiteralPath $scriptPath -Algorithm SHA256).Hash -ne $HelperHash) { throw 'Unrecognized drive health helper. Left it alone.' }
        Remove-VerifiedTask $HelperTask $Shell ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $scriptPath + '"') -CheckOnly:$CheckOnly
        if (!$CheckOnly) { [IO.File]::Delete($scriptPath) }
    }
    foreach ($item in Get-ChildItem -LiteralPath $Dir -Force) {
        if ($item.Name -match '^\.drivecheck-[a-f0-9]{32}\.tmp$') {
            Assert-Locked $item.FullName -File
            if (!$CheckOnly) { [IO.File]::Delete($item.FullName) }
        }
    }
}

function Stop-MachineProcesses([switch]$WatcherOnly) {
    for ($pass = 0; $pass -lt 5; $pass++) {
        $procs = @()
        foreach ($p in Get-Process -Name 'PTechVitalWatch*' -ErrorAction SilentlyContinue) {
            if (!$p.Path -or ($WatcherOnly -and $p.SessionId -ne 0)) { continue }
            if ([IO.Path]::GetDirectoryName($p.Path) -eq $Dir) { $procs += $p }
        }
        if (!$procs.Count) { return }
        if (!$WatcherOnly) {
            $guards = @{}
            foreach ($cim in Get-CimInstance Win32_Process -Filter "Name LIKE 'PTechVitalWatch%'" -ErrorAction SilentlyContinue) {
                if ($cim.CommandLine -like '*--icon-guard*') { $guards[[int]$cim.ProcessId] = $true }
            }
            $procs = @($procs | Sort-Object { if ($guards.ContainsKey($_.Id)) { 0 } else { 1 } })
        }
        foreach ($p in $procs) {
            try { $p.Kill(); $p.WaitForExit(5000) | Out-Null } catch { if (!$p.HasExited) { throw } }
        }
        Start-Sleep -Milliseconds 150
    }
}

function Stop-CareLink([switch]$CheckOnly,[switch]$LegacyOnly,[switch]$FromSupervisor) {
    if (!$LegacyOnly) { Remove-VerifiedTask $TaskName $Shell $WatchArgs -CheckOnly }
    $prior = @()
    foreach ($profile in Get-CimInstance Win32_UserProfile) {
        if ($profile.Special -or $profile.LocalPath -notmatch '^[A-Z]:\\Users\\[^\\]+$') { continue }
        $prior += $profile.LocalPath + '\AppData\Local\Programs\PTech VitalWatch\PTechVitalWatch.exe'
        $prior += $profile.LocalPath + '\AppData\Local\Programs\PTech Care Link\PTechCareLink.exe'
    }
    Remove-VerifiedTask $Name $prior '--background' -Legacy -CheckOnly
    if ($CheckOnly) { return }
    if (!$LegacyOnly) {
        Remove-VerifiedTask $TaskName $Shell $WatchArgs -SkipStop:$FromSupervisor
        Stop-MachineProcesses
    }
    Remove-VerifiedTask $Name $prior '--background' -Legacy
    foreach ($p in Get-Process -Name 'PTechVitalWatch','PTechCareLink','PTechVitalWatch.previous' -ErrorAction SilentlyContinue) {
        if ($p.Path -in $prior) { try { $p.Kill(); $p.WaitForExit(5000) | Out-Null } catch { if (!$p.HasExited) { throw } } }
    }
}

function Assert-WatcherTask($task) {
    $saved = $task.Definition
    $security = [Security.AccessControl.RawSecurityDescriptor]::new($task.GetSecurityDescriptor(5))
    if ($security.Owner.Value -notin @($System.Value,$Admins.Value) -or !$security.DiscretionaryAcl -or
        !$saved.Actions.Item(1).WorkingDirectory -or $saved.Actions.Item(1).WorkingDirectory -ne $Dir -or $saved.Actions.Count -ne 1 -or $saved.Actions.Item(1).Path -ne $Shell -or $saved.Actions.Item(1).Arguments -ne $WatchArgs -or
        $saved.Principal.LogonType -ne 5 -or $saved.Principal.UserId -notin @('S-1-5-18','SYSTEM','NT AUTHORITY\SYSTEM')) {
        throw 'Could not verify the startup task.'
    }
    foreach ($ace in $security.DiscretionaryAcl) {
        if ($ace.SecurityIdentifier.Value -notin @($System.Value,$Admins.Value)) { throw 'Untrusted startup task permissions.' }
    }
}

function Start-WatcherTask($Existing) {
    $svc = New-Object -ComObject Schedule.Service
    $svc.Connect()
    $folder = $svc.GetFolder('\')
    if ($Existing) {
        $task = $Existing
    } else {
        $td = $svc.NewTask(0)
        $td.Principal.UserId = 'S-1-5-18'
        $td.Principal.LogonType = 5
        $td.Principal.RunLevel = 1
        $td.Settings.ExecutionTimeLimit = 'PT0S'
        $td.Settings.DisallowStartIfOnBatteries = $false
        $td.Settings.StopIfGoingOnBatteries = $false
        $td.Settings.StartWhenAvailable = $true
        $td.Settings.MultipleInstances = 2
        $td.Settings.RestartInterval = 'PT1M'
        $td.Settings.RestartCount = 10
        $td.Triggers.Create(8).Enabled = $true
        $repeat = $td.Triggers.Create(1)
        $repeat.StartBoundary = (Get-Date).AddMinutes(5).ToString('yyyy-MM-ddTHH:mm:ss')
        $repeat.Repetition.Interval = 'PT5M'
        $act = $td.Actions.Create(0)
        $act.Path = $Shell
        $act.Arguments = $WatchArgs
        $act.WorkingDirectory = $Dir
        # TASK_CREATE only. Never overwrite or reuse another task's permissions.
        $task = $folder.RegisterTaskDefinition($TaskName,$td,2,'S-1-5-18',$null,5,$TaskAcl)
        $script:CreatedTask = $true
    }
    Assert-WatcherTask $task
    $task.Run($null) | Out-Null
    for ($i=0; $i -lt 120; $i++) {
        Start-Sleep -Milliseconds 500
        if ([IO.File]::Exists((Join-Path $TempDir 'ready.json')) -and $folder.GetTask($TaskName).State -eq 4) { return }
    }
    throw 'The watcher did not start. Check Task Scheduler and the locked folders.'
}

function Invoke-Watcher {
    if ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne $System.Value) { throw 'The watcher requires SYSTEM.' }
    Initialize-Program $false
    Invoke-Supervisor
}

function Invoke-Supervisor {
    $pending = Join-Path $TempDir 'pending.json'
    $ready = Join-Path $TempDir 'ready.json'
    $result = Join-Path $TempDir 'result.json'
    $undo = Join-Path $TempDir 'rollback.json'
    $uninstallMarker = Join-Path $TempDir 'uninstall.json'
    $old = Join-Path $Dir 'PTechVitalWatch.previous.exe'
    $next = Join-Path $Dir 'PTechVitalWatch.new.exe'
    while ($true) {
        if ([IO.File]::Exists($uninstallMarker)) {
            if ([IO.File]::GetAttributes($uninstallMarker) -band 1024) { throw 'Unsafe uninstall marker.' }
            $req = $null
            try { $req = [IO.File]::ReadAllText($uninstallMarker) | ConvertFrom-Json } catch { }
            if ($req -and $req.action -ceq 'uninstall') {
                Remove-CareLink -FromSupervisor
                break
            }
            [IO.File]::Delete($uninstallMarker)
        }
        Clear-IdleExtractions
        [IO.File]::Delete($ready)
        # Recover the gap between renames first. A marker alone is never
        # evidence that the active image was swapped.
        if (![IO.File]::Exists($Exe) -and [IO.File]::Exists($old)) { [IO.File]::Move($old,$Exe) }
        $marker = $undo
        $attempt = Read-UpdateMarker $undo
        $reverting = $null -ne $attempt
        if (!$reverting) {
            $marker = $pending
            $attempt = Read-UpdateMarker $pending
        }
        if ($attempt) {
            $backup = Join-Path $TempDir ('supervisor-' + $attempt.sha256 + '.bak')
            # A power loss may leave the new supervisor on disk before commit.
            if ($reverting -and [IO.File]::Exists($backup)) {
                Assert-Locked $backup -File
                [IO.File]::Replace($backup,$Setup,(Join-Path $TempDir 'supervisor.failed.ps1'))
            }
            [IO.File]::Copy($marker,$result,$true)
            if (Test-ImageHash $Exe $attempt.sha256) {
                if ($reverting -and [IO.File]::Exists($old)) {
                    Move-Retired $Exe
                    [IO.File]::Move($old,$Exe)
                    $attempt = $null
                }
            } elseif (!$reverting -and (Test-ImageHash $next $attempt.sha256)) {
                Move-Retired $old
                try {
                    if ([IO.File]::Exists($Exe)) { [IO.File]::Move($Exe,$old) }
                    [IO.File]::Move($next,$Exe)
                } catch {
                    if (![IO.File]::Exists($Exe)) { [IO.File]::Move($old,$Exe) }
                    $attempt = $null
                }
            } else { $attempt = $null }
        }
        if (!$attempt) { [IO.File]::Delete($pending) }
        [IO.File]::Delete($undo)
        try { Move-Retired $next } catch { Write-Verbose 'Unused image is busy.' }
        Assert-Locked $Exe -File
        $proc = $null
        try {
            $proc = Start-Process -FilePath $Exe -ArgumentList '--watcher' -WindowStyle Hidden -WorkingDirectory $Dir -PassThru
            for ($i=0; $i -lt 180 -and !$proc.HasExited; $i++) {
                if ([IO.File]::Exists($ready)) { break }
                Start-Sleep -Milliseconds 500
            }
            if ($proc.HasExited -or ![IO.File]::Exists($ready)) { throw 'Watcher did not start.' }
            $running = [IO.File]::ReadAllText($ready) | ConvertFrom-Json
            if ($attempt -and $running.version -ne $attempt.version) { throw 'Unexpected watcher version.' }
            if ($attempt) {
                Confirm-SupervisorUpdate $proc $ready $running $backup
            }
        } catch {
            if ($proc -and !$proc.HasExited) { Stop-WatcherTree $proc }
            if (!$attempt -or ![IO.File]::Exists($old) -or !(Test-ImageHash $Exe $attempt.sha256)) { throw }
            [IO.File]::Copy($pending,($undo + '.tmp'),$true)
            [IO.File]::Move(($undo + '.tmp'),$undo)
            continue
        }
        [IO.File]::Delete($pending)
        if ($attempt -and $backup) {
            try { [IO.File]::Delete($backup) } catch { Write-Verbose 'Supervisor backup is busy.' }
        }
        try { Move-Retired $old } catch { Write-Verbose 'Previous image is busy.' }
        Set-ItemProperty -LiteralPath $RegKey -Name DisplayVersion -Value $running.version -ErrorAction SilentlyContinue
        $hung = $false
        $last = [IO.File]::GetLastWriteTimeUtc($ready)
        $misses = 0
        while (!$proc.WaitForExit(10000)) {
            $beat = [IO.File]::GetLastWriteTimeUtc($ready)
            if ($beat -eq $last) { $misses++ } else { $last = $beat; $misses = 0 }
            if ($misses -ge 6) {
                Stop-WatcherTree $proc
                $hung = $true
                break
            }
        }
        if ($hung) { continue }
        if ($proc.ExitCode -eq 26) {
            $uninstallMarker = Join-Path $TempDir 'uninstall.json'
            if ([IO.File]::Exists($uninstallMarker)) {
                Remove-CareLink -FromSupervisor
                break
            }
            throw 'Unexpected watcher uninstall exit.'
        }
        if ($proc.ExitCode -ne 23) { throw 'Watcher stopped.' }
    }
}

function Confirm-SupervisorUpdate($process, $readyPath, $first, $backup) {
    # Both paths are fixed inside the protected installation. No commands or
    # paths come from Front Desk, the feed or a desktop request.
    $hash = $first.supervisor
    if ($hash -isnot [string] -or $hash -cnotmatch '^[a-f0-9]{64}\z') { throw 'Invalid supervisor digest.' }
    $alive = $false
    for ($tick=0; $tick -lt 45; $tick++) {
        if ($process.WaitForExit(1000)) { throw 'Watcher exited during startup.' }
        $beat = [IO.File]::ReadAllText($readyPath) | ConvertFrom-Json
        if ($beat.version -cne $first.version -or $beat.supervisor -cne $hash) { throw 'Watcher changed during startup.' }
        if ($beat.heartbeat -ne $first.heartbeat) { $alive = $true; break }
    }
    if (!$alive) { throw 'No second watcher heartbeat.' }
    $source = Join-Path $TempDir 'supervisor.ps1'
    $candidate = Join-Path $TempDir 'supervisor.next.ps1'
    Assert-Locked $Setup -File
    if ((Get-FileHash -LiteralPath $Setup).Hash -eq $hash) { return }
    Copy-InstalledFile $source $candidate
    if (!(Test-ImageHash $candidate $hash)) { throw 'Supervisor payload changed.' }
    $errors = $null
    $tokens = $null
    [void][Management.Automation.Language.Parser]::ParseFile($candidate,[ref]$tokens,[ref]$errors)
    if ($errors.Count -or $process.HasExited) { throw 'Supervisor validation failed.' }
    [IO.File]::Delete($backup)
    [IO.File]::Replace($candidate,$Setup,$backup)
}

function Read-UpdateMarker($path) {
    if (![IO.File]::Exists($path)) { return }
    try {
        $item = [IO.File]::ReadAllText($path) | ConvertFrom-Json
        if ($item -is [PSCustomObject] -and $item.sha256 -is [string] -and
            $item.sha256 -match '^[0-9a-f]{64}\z' -and $item.version -is [string] -and
            $item.version.Length -le 20 -and $item.version -cmatch '^[0-9]+(?:\.[0-9]+){1,2}(?:-test)?\z' -and
            $item.file -is [string] -and $item.file -ceq ("PTechVitalWatch-" + $item.version + ".exe") -and
            ($item.size -is [int] -or $item.size -is [long]) -and $item.size -gt 0 -and $item.size -le 104857600) {
            return $item
        }
    } catch { Write-Verbose 'Unreadable update marker.' }
}

function Test-ImageHash($path,$hash) {
    if (![IO.File]::Exists($path)) { return $false }
    Assert-Locked $path -File
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -eq $hash
}

function Stop-WatcherTree($proc) {
    if (!$proc.HasExited) {
        & (Join-Path ([Environment]::SystemDirectory) 'taskkill.exe') /T /F /PID $proc.Id | Out-Null
        if (!$proc.WaitForExit(10000)) { throw 'Cannot stop the unresponsive watcher.' }
    }
}

function Move-Retired($path) {
    if ([IO.File]::Exists($path)) {
        Assert-Locked $path -File
        [IO.File]::Move($path,(Join-Path $Dir ('PTechVitalWatch.retired-' + [guid]::NewGuid().ToString('N') + '.exe')))
    }
}

function Clear-IdleExtractions([switch]$DuringInstall) {
    # Setup may still be using an extraction or need its retired executable.
    if (!$DuringInstall -and [IO.File]::Exists($Dir + '.install.lock')) {
        try { [IO.File]::Open($Dir + '.install.lock','Open','Read','None').Dispose() }
        catch [IO.FileNotFoundException] { }
        catch { return }
    }
    # Interactive icons use their own TEMP. A privileged onefile parent/child or
    # an installer self-test could still be using the protected extraction root.
    foreach ($copy in Get-Process -Name 'PTechVitalWatch*' -ErrorAction SilentlyContinue) {
        if (!$copy.Path -or (($copy.SessionId -eq 0 -or $copy.ProcessName -in @('PTechVitalWatch.install','PTechVitalWatch.new')) -and
            [IO.Path]::GetDirectoryName($copy.Path) -eq $Dir)) { return }
    }
    foreach ($entry in Get-ChildItem -LiteralPath $TempDir -Force) {
        if ($entry.PSIsContainer -and $entry.Name -match '^_MEI[a-zA-Z0-9_-]+$' -and !($entry.Attributes -band 1024)) {
            try { Remove-Extraction $entry.FullName } catch { Write-Verbose 'Extraction folder still in use.' }
        }
    }
    foreach ($item in Get-ChildItem -LiteralPath $Dir -Filter 'PTechVitalWatch.retired-*.exe') {
        if ($item.Name -match '^PTechVitalWatch\.retired-[a-f0-9]{32}\.exe$') {
            Assert-Locked $item.FullName -File
            try { [IO.File]::Delete($item.FullName) } catch { Write-Verbose 'An older icon is still running.' }
        }
    }
}

function Copy-InstalledFile($source, $destination) {
    # Called only inside the verified program directory after checking existing files.
    $acl = [Security.AccessControl.FileSecurity]::new()
    $acl.SetAccessRuleProtection($true,$false)
    $acl.SetOwner($Admins)
    foreach ($sid in $Admins,$System) {
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','Allow'))
    }
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($Users,'ReadAndExecute','Allow'))
    $reader = [IO.File]::OpenRead($source)
    try {
        [IO.File]::Delete($destination)
        $writer = [IO.FileStream]::new($destination,'CreateNew',[Security.AccessControl.FileSystemRights]::Write,'None',65536,'None',$acl)
        try { $reader.CopyTo($writer) } finally { $writer.Dispose() }
    } finally { $reader.Dispose() }
    Assert-Locked $destination -File
}

function Set-StartShortcut([switch]$Remove) {
    $programs = [Environment]::GetFolderPath('CommonPrograms')
    $folder = [Environment]::GetFolderPath('CommonApplicationData')
    if ($programs -ne (Join-Path $folder 'Microsoft\Windows\Start Menu\Programs')) { throw 'Unexpected Start menu location.' }
    foreach ($part in 'Microsoft','Windows','Start Menu','Programs') {
        $folder = Join-Path $folder $part
        if ([IO.File]::GetAttributes($folder) -band 1024) { throw 'Start menu link refused.' }
        $a = Get-Acl -LiteralPath $folder
        if ($a.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin @($Admins.Value,$System.Value)) { throw 'Untrusted Start menu.' }
        foreach ($r in $a.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
            if ($r.IdentityReference.Value -in @($Admins.Value,$System.Value) -or ($r.PropagationFlags -band 2)) { continue }
            if ($r.AccessControlType -eq 'Allow' -and ([int]$r.FileSystemRights -band 0x500c0006)) { throw 'Writable Start menu.' }
        }
    }
    $target = Join-Path $programs "$Name.lnk"
    if ([IO.File]::Exists($target)) {
        Assert-Locked $target -File
        if ($Remove) { [IO.File]::Delete($target) }
        return
    }
    if ($Remove) { return }
    # Construct under the protected root, then move without overwriting anything.
    $source = Join-Path $TempDir ([guid]::NewGuid().ToString('N') + '.lnk')
    $stage = $source + '.ready'
    try {
        $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($source)
        $shortcut.TargetPath = $Exe
        $shortcut.Arguments = '--icon'
        $shortcut.WorkingDirectory = $Dir
        $shortcut.Save()
        Copy-InstalledFile $source $stage
        [IO.File]::Move($stage,$target)
    } finally {
        [IO.File]::Delete($source)
        [IO.File]::Delete($stage)
    }
}

function Set-Registration {
    if (!(Test-Path -LiteralPath $RegKey)) { New-Item -Path $RegKey | Out-Null }
    $values = @{
        DisplayName = "$Name (test version)"; DisplayVersion = $Version; Publisher = 'Perrone Technologies'
        InstallLocation = $Dir; DisplayIcon = $Exe
        UninstallString = '"' + $Shell + '" -NoProfile -ExecutionPolicy Bypass -File "' + $Setup + '" -Remove -Elevate -Wait'
    }
    foreach ($key in $values.Keys) { Set-ItemProperty -LiteralPath $RegKey -Name $key -Value $values[$key] }
    foreach ($key in 'NoModify','NoRepair') { Set-ItemProperty -LiteralPath $RegKey -Name $key -Value 1 -Type DWord }
    Set-ItemProperty -LiteralPath $RunKey -Name $Name -Value ('"' + $Exe + '" --icon-guard')
}

function Suspend-WatcherTask($task) {
    # A disabled task can report Disabled even while an existing instance exits.
    $task.Enabled = $false
    if ($task.GetInstances(0).Count) { $task.Stop(0) }
    for ($i=0; $i -lt 100; $i++) {
        if (!$task.GetInstances(0).Count) { return }
        Start-Sleep -Milliseconds 100
    }
    throw 'The previous watcher task did not stop.'
}

function New-TestedImage($source) {
    if ([IO.File]::GetAttributes($source) -band 1024) { throw 'Unsafe kit executable.' }
    $next = Join-Path $Dir 'PTechVitalWatch.install.exe'
    Copy-InstalledFile $source $next
    $test = Start-Process -FilePath $next -ArgumentList "--selftest --expect-version $Version" -WorkingDirectory $Dir -WindowStyle Hidden -PassThru
    if (!$test.WaitForExit(120000)) {
        Stop-WatcherTree $test
        throw 'The startup check timed out.'
    }
    if ($test.ExitCode -ne 0) { throw 'The program did not pass its startup or version check.' }
    return $next
}

function Install-CareLink {
    $from = Join-Path $PSScriptRoot 'program'
    foreach ($file in 'PTechVitalWatch.exe','Licenses.txt') {
        $path = Join-Path $from $file
        if (![IO.File]::Exists($path) -or ([IO.File]::GetAttributes($path) -band 1024)) { throw 'Unzip the complete VitalWatch kit before installing.' }
    }
    Initialize-Program $true
    if ($PSScriptRoot -eq $Dir) { throw 'Run the installer from the unzipped kit.' }
    $next = New-TestedImage (Join-Path $from 'PTechVitalWatch.exe')
    Stop-CareLink -CheckOnly
    Remove-DriveHealthHelper -CheckOnly
    $prior = Get-HelperTaskState $TaskName
    if ($prior.status -eq 'error') { throw 'Cannot check existing watcher.' }
    $existing = $prior.status -eq 'found'
    if ($existing) { Assert-WatcherTask $prior.task }
    $license = Join-Path $Dir 'Licenses.txt'
    $backups = @{}
    $installed = @()
    $migrating = $false
    $registered = $false
    $wasRegistered = Test-Path -LiteralPath $RegKey
    $oldRun = (Get-ItemProperty -LiteralPath $RunKey -Name $Name -ErrorAction SilentlyContinue).$Name
    $oldVersion = (Get-ItemProperty -LiteralPath $RegKey -Name DisplayVersion -ErrorAction SilentlyContinue).DisplayVersion
    $script:CreatedTask = $false
    try {
        if ($existing) {
            Suspend-WatcherTask $prior.task
        }
        Stop-MachineProcesses -WatcherOnly
        Clear-IdleExtractions -DuringInstall
        # The trusted kit supersedes interrupted updates, including corrupt markers.
        foreach ($file in 'pending.json','rollback.json','result.json','ready.json','migration.receipt') {
            [IO.File]::Delete((Join-Path $TempDir $file))
        }
        $previous = Join-Path $Dir 'PTechVitalWatch.previous.exe'
        if (![IO.File]::Exists($Exe) -and [IO.File]::Exists($previous)) {
            [IO.File]::Move($previous,$Exe)
        }
        foreach ($path in $Exe,$Setup,$license) {
            if ([IO.File]::Exists($path)) {
                $id = [guid]::NewGuid().ToString('N')
                $saved = if ($path -eq $Exe) { Join-Path $Dir "PTechVitalWatch.retired-$id.exe" }
                         else { Join-Path $TempDir "$id.backup" }
                [IO.File]::Move($path,$saved)
                $backups[$path] = $saved
            }
            $installed += $path
        }
        [IO.File]::Move($next,$Exe)
        Copy-InstalledFile $PSCommandPath $Setup
        Copy-InstalledFile (Join-Path $from 'Licenses.txt') $license
        Assert-Locked $Exe -File
        $registered = $true
        Set-Registration
        $migrating = $true
        Invoke-Maintenance 'migrate'
        if ($existing) {
            $prior.task.Enabled = $true
            Start-WatcherTask -Existing $prior.task
        } else { Start-WatcherTask }
    } catch {
        $failure = $_.Exception.Message
        $errors = @()
        try {
            if ($existing) {
                Suspend-WatcherTask $prior.task
            } elseif ($script:CreatedTask) { Remove-VerifiedTask $TaskName $Shell $WatchArgs }
            Stop-MachineProcesses -WatcherOnly
        } catch { $errors += $_.Exception.Message }
        if ($migrating) {
            try { Invoke-Maintenance 'rollback' } catch { $errors += $_.Exception.Message }
        }
        foreach ($path in $installed) {
            try {
                if ($path -eq $Exe) { Move-Retired $path } else { [IO.File]::Delete($path) }
                if ($backups.ContainsKey($path)) { [IO.File]::Move($backups[$path],$path) }
            } catch { $errors += $_.Exception.Message }
        }
        if ($registered) {
            try {
                if ($oldRun) { Set-ItemProperty -LiteralPath $RunKey -Name $Name -Value $oldRun }
                else { Remove-ItemProperty -LiteralPath $RunKey -Name $Name -ErrorAction SilentlyContinue }
                if (!$wasRegistered) { Remove-Item -LiteralPath $RegKey -Force -ErrorAction SilentlyContinue }
                elseif ($oldVersion) { Set-ItemProperty -LiteralPath $RegKey -Name DisplayVersion -Value $oldVersion }
            } catch { $errors += $_.Exception.Message }
        }
        if ($existing) {
            try { $prior.task.Enabled = $true; $prior.task.Run($null) | Out-Null } catch { $errors += $_.Exception.Message }
        }
        if ($errors.Count) { throw "$failure Recovery incomplete. $($errors -join ' / ')" }
        throw "$failure Previous installation retained."
    }
    # Commit point. The previous user task and program stayed in place until the
    # new watcher reported ready. Cleanup failures are partial success, never a failed swap.
    foreach ($saved in $backups.Values) {
        try { [IO.File]::Delete($saved) } catch { Write-Verbose 'Older icon still running.' }
    }
    foreach ($step in @({ Stop-CareLink -LegacyOnly }, { Remove-DriveHealthHelper }, { Invoke-Maintenance 'clean' },
                         { Save-ConnectFile }, { Set-StartShortcut })) {
        try { & $step } catch { $script:Partial = $true; Write-Host $_.Exception.Message }
    }
    Write-Host 'VitalWatch is running for the whole PC. The icon starts at sign-in.'
    Write-Host 'Old Run and Apps entries are cleaned up by each account at sign-in. Offline accounts may still show old entries.'
}

function Remove-CareLink([switch]$FromSupervisor) {
    $kit = Join-Path $PSScriptRoot 'program\PTechVitalWatch.exe'
    $fromKit = $PSScriptRoot -ne $Dir -and [IO.File]::Exists($kit)
    Initialize-Program $fromKit
    Remove-DriveHealthHelper -CheckOnly
    if ($fromKit) {
        $next = New-TestedImage $kit
    } elseif (!$FromSupervisor -and (![IO.File]::Exists($Exe) -or (Invoke-Program '--selftest') -ne 0)) {
        throw 'Use the complete installer kit to repair or remove this copy.'
    }
    Stop-CareLink -FromSupervisor:$FromSupervisor
    if ($fromKit) {
        Move-Retired $Exe
        [IO.File]::Move($next,$Exe)
    }
    Invoke-Maintenance 'migrate'
    Remove-DriveHealthHelper
    Invoke-Maintenance 'remove'
    try { Set-StartShortcut -Remove } catch { $script:Partial = $true; Write-Host $_.Exception.Message }
    Remove-ItemProperty -LiteralPath $RunKey -Name $Name -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $RegKey) { Remove-Item -LiteralPath $RegKey -Force }
    Set-Location -LiteralPath ([Environment]::SystemDirectory)
    [Environment]::CurrentDirectory = [Environment]::SystemDirectory
    foreach ($item in Get-ChildItem -LiteralPath $Dir -Force) {
        if ($item.Name -eq 'temp') { continue }
        Assert-Locked $item.FullName -File
        [IO.File]::Delete($item.FullName)
    }
    # Only the private extraction directory is recursive. Refuse any reparse point.
    for ($try = 0; $try -lt 10; $try++) {
        try {
            if (Test-Path -LiteralPath $TempDir) { Remove-Extraction $TempDir }
            [IO.Directory]::Delete($Dir,$false)
            break
        } catch {
            if ($_.Exception.Message -eq 'Found a link in the extraction folder. Left it alone.') { throw }
            if ($try -eq 9) {
                $script:Partial = $true
                Write-Host 'Some temporary files could not be removed yet.'
                break
            }
            Start-Sleep -Milliseconds 300
        }
    }
    Write-Host 'The machine installation has been removed. Offline accounts may retain old Run and Apps entries.'
}

function Grant-AdminExtractionAccess([string]$path) {
    $root = [IO.Path]::GetFullPath($TempDir).TrimEnd('\')
    $full = [IO.Path]::GetFullPath($path).TrimEnd('\')
    if ($full -ne $root -and !$full.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Refused to modify permissions outside the extraction folder.'
    }
    if ([IO.File]::GetAttributes($full) -band 1024) {
        throw 'Found a link in the extraction folder. Left it alone.'
    }
    $takeown = Join-Path ([Environment]::SystemDirectory) 'takeown.exe'
    $icacls = Join-Path ([Environment]::SystemDirectory) 'icacls.exe'
    # Single-item only (no /R or /T): every child is checked for links before recursion.
    & $takeown /F $full /A | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not reclaim ownership of $full" }
    & $icacls $full /grant '*S-1-5-32-544:F' /Q | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not grant administrator access to $full" }
}

function Test-AccessDeniedError($err) {
    $ex = $err.Exception
    while ($null -ne $ex) {
        if ($ex -is [UnauthorizedAccessException]) { return $true }
        $ex = $ex.InnerException
    }
    return $false
}

function Remove-Extraction($folder) {
    if ([IO.File]::GetAttributes($folder) -band 1024) { throw 'Found a link in the extraction folder. Left it alone.' }
    try {
        $items = @(Get-ChildItem -LiteralPath $folder -Force)
    } catch {
        if (!(Test-AccessDeniedError $_)) { throw }
        Grant-AdminExtractionAccess $folder
        $items = @(Get-ChildItem -LiteralPath $folder -Force)
    }
    foreach ($item in $items) {
        if ($item.Attributes -band 1024) { throw 'Found a link in the extraction folder. Left it alone.' }
        if ($item.PSIsContainer) { Remove-Extraction $item.FullName }
        else {
            try {
                if ($item.Attributes -band [IO.FileAttributes]::ReadOnly) {
                    [IO.File]::SetAttributes($item.FullName, ($item.Attributes -band (-bnot [IO.FileAttributes]::ReadOnly)))
                }
                [IO.File]::Delete($item.FullName)
            } catch {
                if (!(Test-AccessDeniedError $_)) { throw }
                Grant-AdminExtractionAccess $item.FullName
                $attrs = [IO.File]::GetAttributes($item.FullName)
                if ($attrs -band [IO.FileAttributes]::ReadOnly) {
                    [IO.File]::SetAttributes($item.FullName, ($attrs -band (-bnot [IO.FileAttributes]::ReadOnly)))
                }
                [IO.File]::Delete($item.FullName)
            }
        }
    }
    try {
        [IO.Directory]::Delete($folder,$false)
    } catch {
        if (!(Test-AccessDeniedError $_)) { throw }
        Grant-AdminExtractionAccess $folder
        [IO.Directory]::Delete($folder,$false)
    }
}

$code = 0
try {
    if (!(Test-IsAdmin)) {
        if (!$Elevate -or $Watch) { Write-Host 'VitalWatch setup needs administrator rights.'; exit 5 }
        $argsForSetup = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '"'
        if ($Remove) { $argsForSetup += ' -Remove' }
        try {
            $child = Start-Process -FilePath $Shell -Verb RunAs -ArgumentList $argsForSetup -WindowStyle Hidden -PassThru
            $child.WaitForExit()
            $code = $child.ExitCode
        } catch { Write-Host 'Administrator approval was cancelled or unavailable.'; exit 5 }
        if ($code -in @(0,2) -and !$Remove) {
            Start-Process -FilePath $Exe -ArgumentList '--icon-guard' -WindowStyle Hidden
            Write-Host 'VitalWatch is running for all users.'
        }
        if ($code -eq 0 -and $Remove) { Write-Host 'VitalWatch was removed.' }
        if ($code -eq 2) { Write-Host 'Setup finished with a warning. Some cleanup or Start menu work may remain.' }
        if ($code -eq 4) { Write-Host 'Uninstall cancelled: incorrect or missing uninstall PIN.' }
        if ($code -eq 1) { Write-Host 'Setup could not safely finish. Run setup as administrator to see the reason.' }
        exit $code
    }
    if (![Environment]::Is64BitProcess) { throw 'Run setup in 64-bit Windows PowerShell.' }
    if ($Watch) { Invoke-Watcher }
    else {
        # One elevated maintenance operation at a time, across all sessions.
        Assert-ProgramParent
        $guard = [IO.FileStream]::new(($Dir + '.install.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::DeleteOnClose)
        try {
            if ($Remove) {
                Assert-UninstallPin
                Remove-CareLink
            } else { Install-CareLink }
        } finally { $guard.Dispose() }
    }
    if ($script:Partial) { $code = 2 }
} catch {
    $msg = $_.Exception.Message
    Write-Host $msg
    if ((Test-IsAdmin) -and !$Watch) {
        try {
            if ((Test-Path -LiteralPath $TempDir) -and !([IO.File]::GetAttributes($TempDir) -band 1024)) {
                Assert-Locked $TempDir -PrivateOnly
                [IO.File]::WriteAllText((Join-Path $TempDir 'setup-error.txt'), $msg, [System.Text.Encoding]::UTF8)
            }
        } catch { Write-Verbose 'Could not write setup error log.' }
    }
    $code = if ($msg -eq 'Incorrect or cancelled uninstall PIN.') { 4 } else { 1 }
}
if ($Wait -and !$Watch) { Read-Host 'Press Enter to close' | Out-Null }
exit $code
