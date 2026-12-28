# ventoy.json plugins: control, theme, persistence (PowerShell)

$script:VSW_CONTROL_KEYS = @(
    'VTOY_MENU_LANGUAGE','VTOY_DEFAULT_MENU_MODE','VTOY_TREE_VIEW_MENU_STYLE',
    'VTOY_FILT_DOT_UNDERSCORE_FILE','VTOY_SORT_CASE_SENSITIVE','VTOY_MAX_SEARCH_LEVEL',
    'VTOY_DEFAULT_SEARCH_ROOT','VTOY_MENU_TIMEOUT','VTOY_DEFAULT_IMAGE',
    'VTOY_FILE_FLT_EFI','VTOY_DEFAULT_KBD_LAYOUT','VTOY_WIN11_BYPASS_CHECK',
    'VTOY_WIN11_BYPASS_NRO','VTOY_HELP_TXT_LANGUAGE','VTOY_SECONDARY_BOOT_MENU',
    'VTOY_SECONDARY_TIMEOUT','VTOY_WIN_UEFI_RES_LOCK','VTOY_SECURE_BOOT_POLICY'
)

function Get-VswControlList {
    $json = Get-VswVentoyJsonPath
    $data = Get-VswJsonObject $json
    $ctrl = ConvertTo-VswHashtable $data
    foreach ($item in @($ctrl['control'])) {
        $h = ConvertTo-VswHashtable $item
        foreach ($k in $h.Keys) { Write-Host ('{0,-34} {1}' -f $k, $h[$k]) }
    }
}

function Get-VswControlValue {
    param([string]$Key)
    $json = Get-VswVentoyJsonPath
    $data = ConvertTo-VswHashtable (Get-VswJsonObject $json)
    foreach ($item in @($data['control'])) {
        $h = ConvertTo-VswHashtable $item
        if ($h.Contains($Key)) { return $h[$Key] }
    }
    return $null
}

function Set-VswControlValue {
    param([string]$Key, [string]$Value)
    if ($script:VSW_CONTROL_KEYS -notcontains $Key) { Stop-Vsw ('unknown control key: {0}' -f $Key) }
    $json = Get-VswVentoyJsonPath
    Backup-VswJson $json
    $data = ConvertTo-VswHashtable (Get-VswJsonObject $json)
    $ctrl = if ($data.Contains('control')) { @($data['control']) } else { @() }
    $found = $false
    for ($i = 0; $i -lt $ctrl.Count; $i++) {
        $h = ConvertTo-VswHashtable $ctrl[$i]
        if ($h.Contains($Key)) { $h[$Key] = $Value; $ctrl[$i] = $h; $found = $true; break }
    }
    if (-not $found) { $ctrl += @([ordered]@{ $Key = $Value }) }
    $data['control'] = $ctrl
    Save-VswJson $json $data
    Write-VswOk ('control: {0}={1}' -f $Key, $Value)
}

function Get-VswPluginList {
    $json = Get-VswVentoyJsonPath
    $data = ConvertTo-VswHashtable (Get-VswJsonObject $json)
    Write-Host ('{0,-22} {1,-8} {2}' -f 'PLUGIN', 'STATE', 'LOCATION')
    foreach ($k in @('control','theme','menu_alias','menu_class','menu_tip','auto_install','persistence','injection','password','exclusion')) {
        Write-Host ('{0,-22} {1,-8} {2}' -f $k, $(if ($data.Contains($k)) { 'on' } else { 'off' }), '/ventoy/ventoy.json')
    }
    $grub = Join-Path (Resolve-VswRoot) 'ventoy/ventoy_grub.cfg'
    Write-Host ('{0,-22} {1,-8} {2}' -f 'grub_menu', $(if (Test-Path -LiteralPath $grub) { 'on' } else { 'off' }), '/ventoy/ventoy_grub.cfg')
}

function Set-VswPluginToggle {
    param([string]$Name, [bool]$Enable)
    $root = Resolve-VswRoot
    $json = Get-VswVentoyJsonPath
    if ($Name -eq 'grub_menu') {
        $cfg = Join-Path $root 'ventoy/ventoy_grub.cfg'
        if ($Enable) {
            if (-not (Test-Path -LiteralPath $cfg)) { Copy-Item -LiteralPath (Get-VswHomePath 'data/ventoy_grub.cfg') -Destination $cfg }
            Write-VswOk 'enabled grub_menu'
        } else {
            if (Test-Path -LiteralPath $cfg) { Remove-Item -LiteralPath $cfg -Force }
            Write-VswOk 'disabled grub_menu'
        }
        return
    }
    Backup-VswJson $json
    $data = ConvertTo-VswHashtable (Get-VswJsonObject $json)
    if ($Enable) {
        if ($Name -notin @('theme','menu_tip','password')) { $data[$Name] = @() }
        else { $data[$Name] = [ordered]@{} }
        Write-VswOk ('enabled {0}' -f $Name)
    } else {
        $data.Remove($Name)
        Write-VswOk ('disabled {0}' -f $Name)
    }
    Save-VswJson $json $data
}

function Get-VswThemeList {
    $root = Resolve-VswRoot
    $json = Get-VswVentoyJsonPath
    $data = ConvertTo-VswHashtable (Get-VswJsonObject $json)
    $active = ''
    if ($data.Contains('theme')) {
        $t = ConvertTo-VswHashtable $data.theme
        if ($t.Contains('file')) {
            if ($t.file -is [System.Array]) { $active = [string]@($t.file)[0] } else { $active = [string]$t.file }
        }
    }
    $themeDir = Join-Path $root 'ventoy/theme'
    Write-Host ('{0,-24} {1,-8} {2}' -f 'THEME', 'ACTIVE', 'PATH')
    if (Test-Path -LiteralPath $themeDir) {
        foreach ($f in (Get-ChildItem -LiteralPath $themeDir -Recurse -Filter 'theme.txt' -File)) {
            $rel = Get-VswRelPath $f.FullName $root
            Write-Host ('{0,-24} {1,-8} {2}' -f $f.Directory.Name, $(if ($rel -eq $active) { 'yes' } else { 'no' }), $rel)
        }
    }
}

function Set-VswTheme {
    param([string]$Name, [string]$GfxMode = '', [string]$DisplayMode = '')
    $root = Resolve-VswRoot
    $themeTxt = Join-Path $root ('ventoy/theme/{0}/theme.txt' -f $Name)
    if (-not (Test-Path -LiteralPath $themeTxt)) { Stop-Vsw ('theme not found: {0}' -f $Name) }
    $json = Get-VswVentoyJsonPath
    Backup-VswJson $json
    $data = ConvertTo-VswHashtable (Get-VswJsonObject $json)
    $t = if ($data.Contains('theme')) { ConvertTo-VswHashtable $data.theme } else { [ordered]@{} }
    $t['file'] = '/ventoy/theme/{0}/theme.txt' -f $Name
    if ($GfxMode) { $t['gfxmode'] = $GfxMode }
    if ($DisplayMode) { $t['display_mode'] = $DisplayMode }
    $data['theme'] = $t
    Save-VswJson $json $data
    Write-VswOk ('theme -> {0}' -f $Name)
}

function Get-VswPersistenceLabel {
    param([string]$Family)
    switch ($Family) {
        'arch' { 'vtoycow' }
        'fedora' { 'vtoycow' }
        'rhel' { 'vtoycow' }
        'mx' { 'MX-Persist' }
        'kali' { 'persistence' }
        default { 'casper-rw' }
    }
}

function Show-VswPersistenceList {
    $json = Get-VswVentoyJsonPath
    $data = ConvertTo-VswHashtable (Get-VswJsonObject $json)
    Write-Host ('{0,-42} {1,-46} {2}' -f 'IMAGE', 'BACKEND', 'STATE')
    foreach ($item in @($data['persistence'])) {
        $h = ConvertTo-VswHashtable $item
        $back = $h['backend']
        $backs = if ($back -is [System.Array]) { @($back) } else { @($back) }
        $states = @()
        foreach ($b in $backs) {
            $p = Join-Path (Resolve-VswRoot) ([string]$b).TrimStart('/', '\')
            $states += $(if (Test-Path -LiteralPath $p) { ('{0:N0}M' -f ((Get-Item -LiteralPath $p).Length / 1MB)) } else { 'MISSING' })
        }
        Write-Host ('{0,-42} {1,-46} {2}' -f $h['image'], ($backs -join ', '), ($states -join ', '))
    }
}

function Add-VswPersistence {
    param([string]$Image, [int]$SizeMb, [string]$Label = '')
    if ($SizeMb -lt 16) { Stop-Vsw 'persistence size must be >= 16 MiB' }
    $root = Initialize-VswVolume
    $rel = '/' + $Image.TrimStart('/', '\')
    $name = [System.IO.Path]::GetFileNameWithoutExtension($rel) -replace '[^A-Za-z0-9._-]', '_'
    $backendRel = '/ventoy/persistence/{0}.dat' -f $name
    $backend = Join-Path $root ('ventoy/persistence/{0}.dat' -f $name)
    if (-not $Label) {
        $probePath = Join-Path $root $rel.TrimStart('/', '\')
        $fam = if (Test-Path -LiteralPath $probePath) { (Get-VswIsoInfo $probePath).family } else { 'other' }
        $Label = Get-VswPersistenceLabel $fam
    }
    if (-not (Test-Path -LiteralPath $backend) -or $script:VSW_FORCE) {
        if ($script:VSW_DRYRUN) {
            Write-VswWarn ('dry-run: create {0} ({1} MiB, label {2})' -f $backend, $SizeMb, $Label)
        } else {
            $fs = [System.IO.File]::Create($backend)
            try { $fs.SetLength([long]$SizeMb * 1MB) } finally { $fs.Dispose() }
            Write-VswOk ('backend {0} ({1} MiB, label {2})' -f $backendRel, $SizeMb, $Label)
        }
    } else {
        Write-VswWarn ('backend exists: {0}' -f $backendRel)
    }
    $json = Get-VswVentoyJsonPath
    Backup-VswJson $json
    $data = ConvertTo-VswHashtable (Get-VswJsonObject $json)
    $existing = if ($data.Contains('persistence') -and $data['persistence']) { @($data['persistence']) } else { @() }
    $items = @($existing | Where-Object { (ConvertTo-VswHashtable $_)['image'] -ne $rel })
    $items += @([ordered]@{ image = $rel; backend = $backendRel })
    $data['persistence'] = $items
    Save-VswJson $json $data
    Write-VswOk ('persistence: {0} -> {1}' -f $rel, $backendRel)
}

function Remove-VswPersistence {
    param([string]$Image, [switch]$DeleteFile)
    $rel = '/' + $Image.TrimStart('/', '\')
    $json = Get-VswVentoyJsonPath
    Backup-VswJson $json
    $data = ConvertTo-VswHashtable (Get-VswJsonObject $json)
    $data['persistence'] = @($data['persistence'] | Where-Object { (ConvertTo-VswHashtable $_)['image'] -ne $rel })
    Save-VswJson $json $data
    if ($DeleteFile) {
        $name = [System.IO.Path]::GetFileNameWithoutExtension($rel) -replace '[^A-Za-z0-9._-]', '_'
        $p = Join-Path (Resolve-VswRoot) ('ventoy/persistence/{0}.dat' -f $name)
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
    }
    Write-VswOk ('removed persistence for {0}' -f $rel)
}

function Extend-VswPersistence {
    param([string]$Image, [int]$ExtraMb)
    $rel = '/' + $Image.TrimStart('/', '\')
    $json = Get-VswVentoyJsonPath
    $data = ConvertTo-VswHashtable (Get-VswJsonObject $json)
    $backend = ''
    foreach ($item in @($data['persistence'])) {
        $h = ConvertTo-VswHashtable $item
        if ($h['image'] -eq $rel) {
            $b = $h['backend']; $backend = if ($b -is [System.Array]) { [string]@($b)[0] } else { [string]$b }
            break
        }
    }
    if (-not $backend) { Stop-Vsw ('no persistence entry for {0}' -f $rel) }
    $p = Join-Path (Resolve-VswRoot) $backend.TrimStart('/', '\')
    if (-not (Test-Path -LiteralPath $p)) { Stop-Vsw ('backend missing: {0}' -f $backend) }
    $fs = [System.IO.File]::Open($p, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write)
    try { $fs.SetLength($fs.Length + ([long]$ExtraMb * 1MB)) } finally { $fs.Dispose() }
    Write-VswOk ('extended {0} by {1} MiB' -f $backend, $ExtraMb)
}
