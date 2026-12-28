# Headless controller for the ventoy-suite-win WinForms GUI (PowerShell 5.1+)

function Get-VswGuiActions {
    return @(
        [ordered]@{ id = 'status';     label = 'Refresh status' }
        [ordered]@{ id = 'install';    label = 'Install Ventoy to USB' }
        [ordered]@{ id = 'update';     label = 'Update Ventoy on USB' }
        [ordered]@{ id = 'iso_hash';   label = 'Write ISO checksums' }
        [ordered]@{ id = 'iso_verify'; label = 'Verify ISO checksums' }
        [ordered]@{ id = 'iso_catalog';label = 'Generate menu catalog' }
        [ordered]@{ id = 'pack';       label = 'Install NOCTIS boot pack' }
        [ordered]@{ id = 'vlnk';       label = 'Create Vlnk' }
        [ordered]@{ id = 'autounattend'; label = 'Generate autounattend.xml' }
        [ordered]@{ id = 'qemu';       label = 'Run QEMU mock tests' }
        [ordered]@{ id = 'plugson';    label = 'Launch VentoyPlugson' }
    )
}

function Get-VswGuiInstallPlan {
    param(
        [string]$Device,
        [ValidateSet('mbr','gpt')][string]$Style = 'gpt',
        [bool]$SecureBoot = $true,
        [int]$ReserveMb = 0,
        [string]$FileSystem = 'EXFAT',
        [ValidateSet('/I','/U')][string]$Command = '/I'
    )
    if (-not $Device) { Stop-Vsw 'no device selected' }
    if (Test-VswWindows) {
        $opts = @()
        if ($Style -eq 'gpt') { $opts += '/GPT' }
        if (-not $SecureBoot) { $opts += '/NOSB' }
        if ($script:VSW_FORCE) { $opts += '/NOUSBCheck' }
        if ($ReserveMb -gt 0) { $opts += ('/R:{0}' -f $ReserveMb) }
        if ($FileSystem) { $opts += ('/FS:{0}' -f $FileSystem) }
        $target = ConvertTo-VswDiskTarget $Device
        $preview = ('Ventoy2Disk.exe VTOYCLI {0} {1} {2}' -f $Command, $target, ($opts -join ' ')).Trim()
    } else {
        $opts = @()
        $opts += if ($Command -eq '/I') { if ($script:VSW_FORCE) { '-I' } else { '-i' } } else { '-u' }
        if ($Style -eq 'gpt') { $opts += '-g' }
        $opts += if ($SecureBoot) { '-s' } else { '-S' }
        if ($ReserveMb -gt 0) { $opts += @('-r', [string]$ReserveMb) }
        $target = ConvertTo-VswDiskTarget $Device
        $preview = ('Ventoy2Disk.sh {0} {1}' -f ($opts -join ' '), $target).Trim()
    }
    return [ordered]@{
        command = $Command
        target = $target
        style = $Style
        secure_boot = $SecureBoot
        reserve_mb = $ReserveMb
        filesystem = $FileSystem
        preview = $preview
        options = $opts
    }
}

function Get-VswGuiDiskChoices {
    return @(Get-VswDisks | ForEach-Object {
        [ordered]@{
            label = ('[{0}] {1}  {2}  {3}' -f $_.Number, $_.FriendlyName, $_.SizeText, $_.BusType)
            device = ('/PhyDrive:{0}' -f $_.Number)
            is_system = $_.IsSystem
        }
    })
}

function Get-VswGuiVolumeChoices {
    $roots = @(Get-VswDetectRoots)
    $extra = @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | ForEach-Object { $_.Root } | Where-Object { $_ })
    $seen = @{}
    $out = @()
    foreach ($r in ($roots + $extra)) {
        $p = ([System.IO.Path]::GetFullPath($r)).TrimEnd('\', '/')
        if (-not $seen.ContainsKey($p)) { $seen[$p] = $true; $out += $p }
    }
    return $out
}

function Get-VswGuiStatusText {
    $s = Get-VswStatusObject
    return ('ventoy-suite-win {0} | root: {1} | images: {2} | persistence: {3} | releases: {4}' -f
        $s.suite_version, $s.root, $s.iso_count, $s.persistence_entries,
        $(if ($s.cached_releases) { $s.cached_releases -join ', ' } else { 'none' }))
}

function Invoke-VswGuiAction {
    param(
        [Parameter(Mandatory=$true)][string]$Action,
        [hashtable]$Params = @{}
    )
    $detail = ''
    try {
        switch ($Action) {
            'status' {
                $detail = Get-VswGuiStatusText
            }
            'install' {
                $plan = Get-VswGuiInstallPlan -Device $Params.device -Style $Params.style `
                    -SecureBoot ([bool]$Params.secure_boot) -ReserveMb ([int]$Params.reserve_mb) `
                    -FileSystem $Params.filesystem -Command '/I'
                $detail = $plan.preview
                if (-not $script:VSW_DRYRUN) {
                    Invoke-VswDiskOp '/I' $Params.device (Resolve-VswVersion) `
                        -Gpt:($plan.style -eq 'gpt') -NoSecureBoot:(-not $plan.secure_boot) `
                        -ReserveMb $plan.reserve_mb -FileSystem $plan.filesystem | Out-Null
                    $detail = 'Ventoy installed on ' + $plan.target
                }
            }
            'update' {
                $detail = 'Ventoy updated on ' + (ConvertTo-VswDiskTarget $Params.device)
                if (-not $script:VSW_DRYRUN) {
                    Invoke-VswDiskOp '/U' $Params.device (Resolve-VswVersion) | Out-Null
                }
            }
            'iso_hash' { Invoke-VswIsoHash | Out-Null; $detail = 'checksum sidecars written' }
            'iso_verify' {
                $rc = Test-VswIsoHashes
                $detail = if ($rc -eq 0) { 'all checksums OK' } else { 'checksum mismatch or missing sidecar' }
                if ($rc -ne 0) { throw $detail }
            }
            'iso_catalog' { New-VswIsoCatalog -Apply; $detail = 'menu_alias/menu_class/menu_tip updated' }
            'pack' { Install-VswBootPack -WithExamples:([bool]$Params.with_examples) -Force:([bool]$Params.force); $detail = 'NOCTIS boot pack installed' }
            'vlnk' {
                New-VswVlnk $Params.input $Params.output
                $detail = 'vlnk created: ' + $Params.output
            }
            'autounattend' {
                New-VswAutounattend $Params.output -BypassWin11Checks:([bool]$Params.bypass_win11) -NoPassword:([bool]$Params.no_password)
                $detail = 'autounattend.xml: ' + $Params.output
            }
            'qemu' {
                $ok = Invoke-VswQemuAll -Mock
                $detail = 'QEMU mock test suite: ' + $(if ($ok) { 'PASS' } else { 'FAIL' })
                if (-not $ok) { throw $detail }
            }
            'plugson' { Start-VswPlugson ($Params.device -as [string]); $detail = 'VentoyPlugson launched' }
            default { throw ('unknown GUI action: {0}' -f $Action) }
        }
        return [ordered]@{ action = $Action; status = 'OK'; message = $detail }
    } catch {
        return [ordered]@{ action = $Action; status = 'ERROR'; message = $_.Exception.Message }
    }
}

# Linux/headless console fallback for ventoy-gui.ps1
function Invoke-VswTuiMenu {
    param([string[]]$InputLines = @())
    $idx = 0
    $queue = [System.Collections.Generic.Queue[string]]::new()
    foreach ($l in $InputLines) { $queue.Enqueue($l) }
    $read = {
        if ($queue.Count -gt 0) { return $queue.Dequeue() }
        return [Console]::ReadLine()
    }
    $state = @{ device = ''; style = 'gpt'; secure_boot = $true; reserve_mb = 0; filesystem = 'EXFAT'; root = '' }
    while ($true) {
        Write-Host ''
        Write-Host 'NOCTIS — Ventoy Suite (console mode)' -ForegroundColor Cyan
        Write-Host ('platform: {0} | root: {1}' -f (Get-VswPlatform), $(if ($state.root) { $state.root } else { '(auto-detect)' }))
        $actions = @(Get-VswGuiActions)
        for ($i = 0; $i -lt $actions.Count; $i++) {
            Write-Host ('  {0,2}) {1}' -f ($i + 1), $actions[$i].label)
        }
        Write-Host '  d) select disk   r) set root   q) quit'
        $choice = (& $read)
        if ($null -eq $choice) { break }
        $choice = $choice.Trim()
        if ($choice -eq 'q' -or $choice -eq 'quit') { break }
        if ($choice -eq 'r') {
            Write-Host 'Volume root path: '
            $state.root = (& $read)
            if ($state.root) { $script:VSW_ROOT = $state.root }
            continue
        }
        if ($choice -eq 'd') {
            $disks = @(Get-VswGuiDiskChoices)
            for ($i = 0; $i -lt $disks.Count; $i++) {
                Write-Host ('  {0}) {1} {2}' -f ($i + 1), $disks[$i].device, $disks[$i].label)
            }
            Write-Host 'Disk number or /dev/... : '
            $sel = (& $read)
            if ($sel -match '^\d+$' -and [int]$sel -le $disks.Count) { $state.device = $disks[[int]$sel - 1].device }
            elseif ($sel) { $state.device = $sel }
            continue
        }
        $n = 0
        if (-not [int]::TryParse($choice, [ref]$n) -or $n -lt 1 -or $n -gt $actions.Count) { continue }
        $action = $actions[$n - 1].id
        $params = @{}
        if ($action -in @('install','update')) {
            if (-not $state.device) {
                Write-Host 'Target device (e.g. /dev/sdb): '
                $state.device = (& $read)
            }
            $params['device'] = $state.device
            $params['style'] = $state.style
            $params['secure_boot'] = $state.secure_boot
            $params['reserve_mb'] = $state.reserve_mb
            $params['filesystem'] = $state.filesystem
            if ($action -eq 'install') {
                Write-Host ('Preview: ' + (Get-VswGuiInstallPlan -Device $state.device -Style $state.style -SecureBoot $state.secure_boot -ReserveMb $state.reserve_mb -FileSystem $state.filesystem).preview)
                Write-Host 'Proceed? [y/N]: '
                if ((& $read) -notmatch '^(y|yes)$') { continue }
            }
        } elseif ($action -eq 'vlnk') {
            Write-Host 'Source image path: '
            $params['input'] = (& $read)
            Write-Host 'Output .vlnk.<ext> path (blank = auto): '
            $params['output'] = (& $read)
        } elseif ($action -eq 'autounattend') {
            Write-Host 'Output autounattend.xml path: '
            $params['output'] = (& $read)
            $params['bypass_win11'] = $true
        }
        $res = Invoke-VswGuiAction $action $params
        Write-Host ('{0}: {1} — {2}' -f $res.action, $res.status, $res.message) -ForegroundColor $(if ($res.status -eq 'OK') { 'Green' } else { 'Red' })
    }
}
