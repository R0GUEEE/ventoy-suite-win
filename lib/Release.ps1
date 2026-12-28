# Ventoy release discovery, download and SHA-256 verification (PowerShell, Windows + Linux)

function Resolve-VswVersion {
    if ($script:VSW_RELEASE -and $script:VSW_RELEASE -ne 'auto') {
        return $script:VSW_RELEASE.TrimStart('v')
    }
    $latest = Get-VswReleaseLatest
    if (-not $latest) { Stop-Vsw 'cannot resolve latest Ventoy release; pass -Release' }
    return $latest
}

function Get-VswAssetName {
    param([string]$Version)
    $v = $Version.TrimStart('v')
    if (Test-VswWindows) { return ('ventoy-{0}-windows.zip' -f $v) }
    return ('ventoy-{0}-linux.tar.gz' -f $v)
}

function Get-VswReleaseRequiredFiles {
    if (Test-VswWindows) {
        return @('Ventoy2Disk.exe','VentoyPlugson.exe','VentoyVlnk.exe','boot/boot.img','ventoy/version')
    }
    return @('Ventoy2Disk.sh','VentoyPlugson.sh','VentoyVlnk.sh','tool/VentoyWorker.sh','boot/boot.img','ventoy/version')
}

function Get-VswReleaseIndex {
    $cfg = Get-VswConfig
    $idxPath = Join-Path (Get-VswCache) 'releases.json'
    $fetch = $true
    if (Test-Path -LiteralPath $idxPath) {
        $age = ((Get-Date) - (Get-Item -LiteralPath $idxPath).LastWriteTime).TotalHours
        if ($age -lt 6) { $fetch = $false }
    }
    if ($fetch) {
        try {
            $url = ('{0}/repos/ventoy/Ventoy/releases?per_page=30' -f $cfg.github_api.TrimEnd('/'))
            if ($url -like 'file://*') {
                $data = Get-Content -LiteralPath ([System.Uri]::UnescapeDataString(($url -split '\?')[0].Substring(7))) -Raw | ConvertFrom-Json
            } else {
                $data = Invoke-RestMethod -Uri $url -Headers @{ 'Accept' = 'application/vnd.github+json' } -TimeoutSec 45
            }
            $list = @($data | ForEach-Object {
                [PSCustomObject]@{
                    tag = $_.tag_name.TrimStart('v')
                    date = if ($_.published_at) { $_.published_at } else { '' }
                    assets = @($_.assets | ForEach-Object { $_.name })
                }
            })
            $cacheDir = Get-VswCache
            if (-not (Test-Path -LiteralPath $cacheDir)) { New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null }
            $list | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $idxPath -Encoding UTF8
            return $list
        } catch {
            Write-VswWarn ('GitHub API unavailable: {0}' -f $_.Exception.Message)
            if (-not (Test-Path -LiteralPath $idxPath)) { return @() }
        }
    }
    return @(Get-Content -LiteralPath $idxPath -Raw | ConvertFrom-Json)
}

function Get-VswReleaseLatest {
    $idx = Get-VswReleaseIndex
    if ($idx.Count -eq 0) { return '' }
    return $idx[0].tag
}

function Get-VswReleaseUrl {
    param([string]$Version)
    $cfg = Get-VswConfig
    $v = $Version.TrimStart('v')
    $asset = Get-VswAssetName $v
    return ('{0}/ventoy/Ventoy/releases/download/v{1}/{2}' -f $cfg.github_download.TrimEnd('/'), $v, $asset)
}

function Get-VswReleaseShaUrl {
    param([string]$Version)
    $cfg = Get-VswConfig
    $v = $Version.TrimStart('v')
    return ('{0}/ventoy/Ventoy/releases/download/v{1}/sha256.txt' -f $cfg.github_download.TrimEnd('/'), $v)
}

function Get-VswReleaseFetch {
    param([string]$Version, [switch]$Force)
    $v = $Version.TrimStart('v')
    if (-not $v) { Stop-Vsw 'no Ventoy version specified' }
    $cache = Get-VswReleaseDir
    if (-not (Test-Path -LiteralPath $cache)) { New-Item -ItemType Directory -Path $cache -Force | Out-Null }
    $name = Get-VswAssetName $v
    $archive = Join-Path $cache $name
    $sha = Join-Path $cache ($name + '.sha256')
    $dir = Join-Path $cache $v
    $marker = if (Test-VswWindows) { 'Ventoy2Disk.exe' } else { 'Ventoy2Disk.sh' }

    if (-not (Test-Path -LiteralPath $archive) -or $Force) {
        $url = Get-VswReleaseUrl $v
        Write-VswInfo ('downloading {0}' -f $url)
        Save-VswDownload $url $archive 600
    }
    if (-not (Test-Path -LiteralPath $sha) -or $Force) {
        Save-VswDownload (Get-VswReleaseShaUrl $v) $sha 30
    }
    $want = ''
    foreach ($line in (Get-Content -LiteralPath $sha)) {
        $parts = $line -split '\s+', 2
        if ($parts.Count -ge 2 -and $parts[1].Trim() -eq $name) { $want = $parts[0].ToLowerInvariant(); break }
    }
    if (-not $want) { Stop-Vsw ('no checksum entry for {0}' -f $name) }
    $got = Get-VswSha256 $archive
    if ($got -ne $want) { Stop-Vsw ('checksum mismatch for {0}: got {1} want {2}' -f $v, $got, $want) }
    Write-VswOk ('verified Ventoy {0} ({1})' -f $v, $got)

    if (-not (Test-Path -LiteralPath (Join-Path $dir $marker)) -or $Force) {
        $ext = Join-Path $cache ('extract-{0}' -f [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $ext -Force | Out-Null
        try {
            if ($name.EndsWith('.zip')) {
                Expand-Archive -LiteralPath $archive -DestinationPath $ext -Force
            } else {
                & tar -xzf $archive -C $ext
                if ($LASTEXITCODE -ne 0) { Stop-Vsw ('tar extraction failed for {0}' -f $archive) }
            }
            $inner = $ext
            $nested = Get-ChildItem -LiteralPath $ext -Directory -Filter ('ventoy-{0}' -f $v) -ErrorAction SilentlyContinue
            if ($nested) { $inner = $nested[0].FullName }
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            Copy-Item -Path (Join-Path $inner '*') -Destination $dir -Recurse -Force
        } finally {
            Remove-Item -LiteralPath $ext -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    foreach ($f in (Get-VswReleaseRequiredFiles)) {
        if (-not (Test-Path -LiteralPath (Join-Path $dir $f))) {
            Stop-Vsw ('incomplete Ventoy release {0}: missing {1}' -f $v, $f)
        }
    }
    if (Test-VswLinux) {
        foreach ($s in @('Ventoy2Disk.sh','VentoyPlugson.sh','VentoyVlnk.sh')) {
            $p = Join-Path $dir $s
            if (-not (Test-Path -LiteralPath $p)) { continue }
            & chmod +x $p 2>$null
        }
    }
    return $dir
}

function Get-VswCachedReleases {
    $cache = Get-VswReleaseDir
    if (-not (Test-Path -LiteralPath $cache)) { return @() }
    return @(Get-ChildItem -LiteralPath $cache -Directory | Where-Object { $_.Name -match '^\d+\.\d+' } |
        Select-Object -ExpandProperty Name | Sort-Object)
}
