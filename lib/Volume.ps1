# Ventoy volume discovery and layout (PowerShell)

function Get-VswDetectRoots {
    $roots = [System.Collections.Generic.List[string]]::new()
    $driveRoots = @()
    if (Test-VswWindows) {
        if (Get-Command Get-PSDrive -ErrorAction SilentlyContinue) {
            $driveRoots += @(Get-PSDrive -PSProvider FileSystem | ForEach-Object { $_.Root } | Where-Object { $_ })
        }
        if ($driveRoots.Count -eq 0) {
            $driveRoots += @(Get-ChildItem -Path 'C:\' -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
        }
    } else {
        if (Test-Path -LiteralPath '/proc/mounts') {
            $driveRoots += @(Get-Content -LiteralPath '/proc/mounts' | ForEach-Object {
                ($_ -split '\s')[1] -replace '\\040', ' '
            })
        }
        foreach ($base in @('/media','/mnt','/run/media')) {
            if (Test-Path -LiteralPath $base) {
                $driveRoots += @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
                foreach ($sub in @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue)) {
                    $driveRoots += @(Get-ChildItem -LiteralPath $sub.FullName -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
                }
            }
        }
    }
    foreach ($r in $driveRoots) {
        $cand = Join-Path $r 'ventoy/ventoy.json'
        if (Test-Path -LiteralPath $cand) { $roots.Add((([System.IO.Path]::GetFullPath($r)).TrimEnd('\', '/'))) }
    }
    return $roots.ToArray()
}

function Resolve-VswRoot {
    if ($script:VSW_ROOT) {
        $p = [System.IO.Path]::GetFullPath($script:VSW_ROOT).TrimEnd('\', '/')
        if (-not (Test-Path -LiteralPath $p)) { Stop-Vsw ('volume root does not exist: {0}' -f $p) }
        return $p
    }
    $cfg = Get-VswConfig
    if ($cfg.root) {
        $p = [System.IO.Path]::GetFullPath($cfg.root).TrimEnd('\', '/')
        if (-not (Test-Path -LiteralPath $p)) { Stop-Vsw ('configured root does not exist: {0}' -f $p) }
        return $p
    }
    $found = Get-VswDetectRoots
    if ($found.Count -eq 0) { Stop-Vsw 'no Ventoy volume found; pass -Root DIR or install Ventoy first' }
    if ($found.Count -gt 1) { Stop-Vsw ('multiple Ventoy volumes found: {0}; pass -Root DIR' -f ($found -join ', ')) }
    return $found[0]
}

function Get-VswVentoyJsonPath {
    $root = Resolve-VswRoot
    return Join-Path $root 'ventoy/ventoy.json'
}

function Initialize-VswVolume {
    $root = Resolve-VswRoot
    $dirs = @('ventoy','ventoy/plugins','ventoy/theme','ventoy/persistence','ventoy/script','ventoy/icons')
    foreach ($d in $dirs) {
        $full = Join-Path $root $d
        if (-not (Test-Path -LiteralPath $full)) { New-Item -ItemType Directory -Path $full -Force | Out-Null }
    }
    $json = Join-Path $root 'ventoy/ventoy.json'
    if (-not (Test-Path -LiteralPath $json)) {
        Copy-Item -LiteralPath (Get-VswHomePath 'data/ventoy.json') -Destination $json
        Write-VswOk ('created {0}' -f $json)
    }
    return $root
}

function Get-VswImages {
    $root = Resolve-VswRoot
    $ventoyDir = [System.IO.Path]::GetFullPath((Join-Path $root 'ventoy'))
    $exts = @('.iso','.wim','.img','.vhd','.vhdx','.efi','.vtoy')
    $files = Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object {
            $exts -contains $_.Extension.ToLowerInvariant() -and
            -not $_.FullName.StartsWith($ventoyDir, [System.StringComparison]::OrdinalIgnoreCase)
        } | Sort-Object FullName
    return @($files)
}

function Get-VswRelPath {
    param([string]$Path, [string]$Root)
    if (-not $Root) { $Root = Resolve-VswRoot }
    $full = [System.IO.Path]::GetFullPath($Path)
    $base = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    if ($full.StartsWith($base, [System.StringComparison]::OrdinalIgnoreCase)) {
        return ('/' + $full.Substring($base.Length).Replace('\', '/'))
    }
    return ('/' + $full.Replace('\', '/').TrimStart('/'))
}
