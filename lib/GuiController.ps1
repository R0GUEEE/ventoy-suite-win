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
    $opts = @()
    if ($Style -eq 'gpt') { $opts += '/GPT' }
    if (-not $SecureBoot) { $opts += '/NOSB' }
    if ($script:VSW_FORCE) { $opts += '/NOUSBCheck' }
    if ($ReserveMb -gt 0) { $opts += ('/R:{0}' -f $ReserveMb) }
    if ($FileSystem) { $opts += ('/FS:{0}' -f $FileSystem) }
    $target = ConvertTo-VswDiskTarget $Device
    return [ordered]@{
        command = $Command
        target = $target
        style = $Style
        secure_boot = $SecureBoot
        reserve_mb = $ReserveMb
        filesystem = $FileSystem
        preview = (('Ventoy2Disk.exe VTOYCLI {0} {1} {2}' -f $Command, $target, ($opts -join ' '))).Trim()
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
