# Status, diagnostics and inventory (PowerShell)

function Get-VswStatusObject {
    $root = Resolve-VswRoot
    $json = Get-VswVentoyJsonPath
    $data = ConvertTo-VswHashtable (Get-VswJsonObject $json)
    $bin = Join-Path (Get-VswHomePath 'bin') 'ventoy-suite.ps1'
    [ordered]@{
        suite_version = $script:VSW_VERSION
        platform = (Get-VswPlatform)
        root = $root
        installed = (Test-Path -LiteralPath $bin)
        ventoy_json_valid = ((Test-VswJson $data) -eq 0)
        iso_count = @(Get-VswImages).Count
        persistence_entries = @($data['persistence']).Count
        cached_releases = @(Get-VswCachedReleases)
        plugins = @($data.Keys | Sort-Object)
        secure_boot_host = (Get-VswSecureBootStatus)
    }
}

function Show-VswStatus {
    $s = Get-VswStatusObject
    if ($script:VSW_JSON) { Write-Host (ConvertTo-VswJsonText $s); return }
    Write-Host ('ventoy-suite-win {0}' -f $s.suite_version)
    Write-Host ('  volume root       : {0}' -f $s.root)
    Write-Host ('  ventoy.json valid : {0}' -f $s.ventoy_json_valid)
    Write-Host ('  images            : {0}' -f $s.iso_count)
    Write-Host ('  persistence       : {0}' -f $s.persistence_entries)
    Write-Host ('  cached releases   : {0}' -f $(if ($s.cached_releases) { $s.cached_releases -join ' ' } else { 'none' }))
    Write-Host ('  active plugins    : {0}' -f $(if ($s.plugins) { $s.plugins -join ' ' } else { 'none' }))
}

function Show-VswDiag {
    $d = [ordered]@{
        suite_version = $script:VSW_VERSION
        platform = (Get-VswPlatform)
        home = $script:VSW_HOME
        config = $script:VSW_CONF
        cache = Get-VswCache
        os = [System.Environment]::OSVersion.VersionString
        powershell = $PSVersionTable.PSVersion.ToString()
        cached_releases = @(Get-VswCachedReleases)
        secure_boot = (Get-VswSecureBootStatus)
        dism = (Get-VswDismPath)
        images = @(Get-VswImages).Count
    }
    if ($script:VSW_JSON) { Write-Host (ConvertTo-VswJsonText $d) }
    else { $d.GetEnumerator() | Format-Table Key, Value -AutoSize | Out-String | Write-Host }
}

function Show-VswInventory {
    param([string]$Format = 'csv')
    $root = Resolve-VswRoot
    $rows = @()
    foreach ($f in (Get-VswImages)) {
        $r = Get-VswIsoInfo $f.FullName
        $r.path = Get-VswRelPath $f.FullName $root
        $r.sha256 = Get-VswSidecarHash $f.FullName
        $rows += $r
    }
    if ($Format -eq 'json' -or $script:VSW_JSON) { Write-Host (ConvertTo-VswJsonText $rows) }
    elseif ($Format -eq 'md') {
        Write-Host '| path | family | arch | size | volume_id |'
        Write-Host '|---|---|---|---|---|'
        foreach ($r in $rows) {
            Write-Host ('| {0} | {1} | {2} | {3} | {4} |' -f $r.path, $r.family, $r.arch, $r.size, $r.volume_id)
        }
    } else {
        $rows | Select-Object path, family, arch, size, volume_id, sha256 | Format-Table -AutoSize | Out-String | Write-Host
    }
}
