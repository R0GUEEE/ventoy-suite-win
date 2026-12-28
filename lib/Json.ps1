# ventoy.json validation and identity-aware merge (PowerShell)

$script:VSW_KNOWN_KEYS = @(
    'control','theme','menu_alias','menu_class','menu_label','menu_tip',
    'menu_priority','menu_hide','menu_show','default_menu_entry','timeout',
    'display_mode','power_mode','keyboard_layout','locale','auto_install',
    'persistence','plugin','image_chain','conf_replace','dvd','injection',
    'password','exclusion','boot_log','last_chance','skeleton','VentoyPlugson',
    'menu_prefix_image','menu_image'
)
$script:VSW_ARRAY_KEYS = @(
    'control','menu_alias','menu_class','menu_label','menu_priority',
    'menu_hide','menu_show','auto_install','persistence','image_chain',
    'conf_replace','dvd','injection','exclusion','boot_log','skeleton',
    'menu_prefix_image','menu_image'
)
$script:VSW_OBJECT_KEYS = @('theme','menu_tip','password','plugin','last_chance','VentoyPlugson')

function Test-VswJson {
    param($Data, [switch]$Strict)
    $errors = [System.Collections.Generic.List[string]]::new()
    if ($Data -isnot [PSCustomObject] -and $Data -isnot [System.Collections.IDictionary]) {
        $errors.Add('top-level JSON must be an object')
        return $errors.Count
    }
    $ht = ConvertTo-VswHashtable $Data
    foreach ($k in $ht.Keys) {
        if ($script:VSW_KNOWN_KEYS -notcontains $k) {
            if ($Strict) { $errors.Add('unknown key: {0}' -f $k) }
            else { Write-VswWarn ('unknown key: {0}' -f $k) }
        }
        $v = $ht[$k]
        if ($script:VSW_ARRAY_KEYS -contains $k -and -not ($v -is [System.Array] -or $v -is [System.Collections.Generic.List[object]])) {
            $errors.Add('{0}: expected array' -f $k)
        }
        if ($script:VSW_OBJECT_KEYS -contains $k -and -not ($v -is [PSCustomObject] -or $v -is [System.Collections.IDictionary])) {
            $errors.Add('{0}: expected object' -f $k)
        }
        if ($k -eq 'control' -and ($v -is [System.Array])) {
            foreach ($item in $v) {
                $ih = ConvertTo-VswHashtable $item
                if ($ih.Count -ne 1) { $errors.Add('control item: expected single-key object') }
            }
        }
        if ($k -eq 'menu_alias' -and ($v -is [System.Array])) {
            foreach ($item in $v) {
                $ih = ConvertTo-VswHashtable $item
                if (-not ($ih.Contains('image') -or $ih.Contains('dir')) -or -not $ih.Contains('alias')) {
                    $errors.Add('menu_alias item: needs alias and image or dir')
                }
            }
        }
        if ($k -eq 'persistence' -and ($v -is [System.Array])) {
            foreach ($item in $v) {
                $ih = ConvertTo-VswHashtable $item
                if (-not $ih.Contains('image') -or -not $ih.Contains('backend')) {
                    $errors.Add('persistence item: needs image and backend')
                }
            }
        }
        if ($k -eq 'theme' -and ($v -is [PSCustomObject] -or $v -is [System.Collections.IDictionary])) {
            $th = ConvertTo-VswHashtable $v
            if ($th.Contains('file') -and -not ($th.file -is [string] -or $th.file -is [System.Array])) {
                $errors.Add('theme.file: expected string or array')
            }
        }
    }
    return $errors.Count
}

function Get-VswItemIdentity {
    param($Item)
    if ($Item -isnot [PSCustomObject] -and $Item -isnot [System.Collections.IDictionary]) { return $null }
    $h = ConvertTo-VswHashtable $Item
    foreach ($f in @('image','dir','key','parent')) {
        if ($h.Contains($f)) { return ('{0}={1}' -f $f, $h[$f]) }
    }
    if ($h.Count -eq 1) {
        $only = @($h.Keys)[0]
        if ($only -like 'VTOY_*') { return ('single={0}' -f $only) }
    }
    return $null
}

function Merge-VswArrays {
    param([object[]]$Base, [object[]]$Patch)
    $index = [ordered]@{}
    $order = [System.Collections.Generic.List[string]]::new()
    foreach ($item in $Base) {
        $id = Get-VswItemIdentity $item
        if ($null -eq $id -or $index.Contains($id)) { return @($Patch) }
        $index[$id] = $item
        $order.Add($id)
    }
    for ($i = 0; $i -lt $Patch.Count; $i++) {
        $item = $Patch[$i]
        $id = Get-VswItemIdentity $item
        if ($null -eq $id -or -not $index.Contains($id)) {
            $id = if ($null -ne $id) { $id } else { ('index={0}' -f $i) }
            if ($index.Contains($id)) { return @($Patch) }
            $order.Add($id)
        }
        $index[$id] = $item
    }
    $out = [System.Collections.Generic.List[object]]::new()
    foreach ($id in $order) { $out.Add($index[$id]) }
    return $out.ToArray()
}

function Merge-VswJson {
    param($Base, $Patch)
    $b = ConvertTo-VswHashtable $Base
    $p = ConvertTo-VswHashtable $Patch
    foreach ($k in $p.Keys) {
        if ($b.Contains($k) -and ($b[$k] -is [PSCustomObject] -or $b[$k] -is [System.Collections.IDictionary]) -and
            ($p[$k] -is [PSCustomObject] -or $p[$k] -is [System.Collections.IDictionary])) {
            $b[$k] = Merge-VswJson $b[$k] $p[$k]
        } elseif ($b.Contains($k) -and ($b[$k] -is [System.Array]) -and ($p[$k] -is [System.Array])) {
            $b[$k] = @(Merge-VswArrays @($b[$k]) @($p[$k]))
        } else {
            $b[$k] = $p[$k]
        }
    }
    return $b
}

function Save-VswJson {
    param([string]$Path, $Data)
    $errCount = Test-VswJson $Data
    if ($errCount -gt 0) { Stop-Vsw ("ventoy.json validation failed: {0} error(s)" -f $errCount) }
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $tmp = Get-VswTempFile
    [System.IO.File]::WriteAllText($tmp, (ConvertTo-VswJsonText $Data) + "`n", (New-Object System.Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

function Backup-VswJson {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $cfg = Get-VswConfig
    if (-not [bool]$cfg.auto_backup) { return }
    $ts = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    Copy-Item -LiteralPath $Path -Destination ('{0}.bak.{1}' -f $Path, $ts) -Force
    $keep = [int]$cfg.backup_count
    $old = Get-ChildItem -LiteralPath (Split-Path -Parent $Path) -Filter ((Split-Path -Leaf $Path) + '.bak.*') |
        Sort-Object Name -Descending | Select-Object -Skip $keep
    foreach ($f in $old) { Remove-Item -LiteralPath $f.FullName -Force }
}
