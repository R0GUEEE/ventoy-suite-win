# ISO library management: probe, hash, verify, dedupe, download, catalog (PowerShell)

$script:VSW_FAMILIES = @(
    @('ubuntu','ubuntu|kubuntu|xubuntu|lubuntu'),
    @('mint','linuxmint|linux-mint|mint'),
    @('kali','kali'),
    @('debian','debian'),
    @('arch','archlinux|arch-|arch_|manjaro|endeavouros'),
    @('fedora','fedora'),
    @('rhel','rhel|redhat|centos|rocky|almalinux'),
    @('opensuse','opensuse|suse|sles'),
    @('alpine','alpine'),
    @('windows','windows|winpe|wimboot|en_windows|cn_windows'),
    @('vmware','esxi|vmware'),
    @('proxmox','proxmox|pve'),
    @('truenas','truenas|freenas'),
    @('rescue','rescue|clonezilla|systemrescue|gparted|grml'),
    @('linux','linux|lnx')
)
$script:VSW_ARCHES = @(
    @('aarch64','aarch64|arm64'),
    @('armhf','armhf|armv7'),
    @('x86_64','x86_64|amd64|x64'),
    @('i686','i386|i686|32bit')
)

function Read-VswIsoDescriptor {
    param([string]$Path)
    $info = [ordered]@{ iso9660 = $false; volume_id = ''; bootable = $false }
    if (-not (Test-Path -LiteralPath $Path)) { return $info }
    $fs = [System.IO.File]::OpenRead($Path)
    try {
        if ($fs.Length -ge 34816) {
            $fs.Seek(32768, [System.IO.SeekOrigin]::Begin) | Out-Null
            $pvd = New-Object byte[] 2048
            $fs.Read($pvd, 0, 2048) | Out-Null
            if ($pvd[0] -eq 1 -and [System.Text.Encoding]::ASCII.GetString($pvd, 1, 5) -eq 'CD001') {
                $info.iso9660 = $true
                $info.volume_id = [System.Text.Encoding]::ASCII.GetString($pvd, 40, 32).Trim()
            }
        }
        if ($fs.Length -ge 37000) {
            $fs.Seek(34952, [System.IO.SeekOrigin]::Begin) | Out-Null
            $br = New-Object byte[] 2048
            $fs.Read($br, 0, 2048) | Out-Null
            if ($br[0] -eq 0 -and [System.Text.Encoding]::ASCII.GetString($br, 1, 5) -eq 'CD001') {
                $info.bootable = [System.Text.Encoding]::ASCII.GetString($br, 7, 64).Contains('EL TORITO SPECIFICATION')
            }
        }
    } finally { $fs.Dispose() }
    return $info
}

function Get-VswIsoInfo {
    param([string]$Path, [switch]$Hash)
    $f = Get-Item -LiteralPath $Path
    $desc = Read-VswIsoDescriptor $Path
    $text = ('{0} {1}' -f $f.Name, $desc.volume_id).ToLowerInvariant()
    $family = 'other'
    foreach ($row in $script:VSW_FAMILIES) {
        if ($text -match $row[1]) { $family = $row[0]; break }
    }
    $arch = 'unknown'
    foreach ($row in $script:VSW_ARCHES) {
        if ($text -match $row[1]) { $arch = $row[0]; break }
    }
    $rec = [ordered]@{
        name = $f.Name
        size = [long]$f.Length
        family = $family
        arch = $arch
        volume_id = $desc.volume_id
        iso9660 = $desc.iso9660
        bootable = $desc.bootable
        sha256 = if ($Hash) { Get-VswSha256 $Path } else { '' }
    }
    return $rec
}

function Get-VswSidecarHash {
    param([string]$Path)
    $side = ('{0}.sha256' -f $Path)
    if (-not (Test-Path -LiteralPath $side)) { return '' }
    $name = Split-Path -Leaf $Path
    foreach ($line in (Get-Content -LiteralPath $side)) {
        $parts = $line -split '\s+', 2
        if ($parts.Count -ge 2 -and $parts[1].TrimStart('.', '/', '\') -eq $name) {
            return $parts[0].ToLowerInvariant()
        }
    }
    return ''
}

function Show-VswIsoTable {
    param([switch]$Json, [switch]$Hash)
    $root = Resolve-VswRoot
    $rows = @()
    foreach ($f in (Get-VswImages)) {
        $r = Get-VswIsoInfo $f.FullName -Hash:$Hash
        $r.path = Get-VswRelPath $f.FullName $root
        $r.sidecar = (Test-Path -LiteralPath ('{0}.sha256' -f $f.FullName))
        if (-not $r.sha256) { $r.sha256 = Get-VswSidecarHash $f.FullName }
        $rows += $r
    }
    if ($Json -or $script:VSW_JSON -or $Hash) {
        return (ConvertTo-VswJsonText $rows)
    }
    $rows | Format-Table path, family, arch, size, sidecar -AutoSize | Out-String | Write-Host
}

function Invoke-VswIsoHash {
    param([string[]]$Files = @())
    if ($Files.Count -eq 0) { $Files = @(Get-VswImages | ForEach-Object { $_.FullName }) }
    foreach ($f in $Files) {
        if (-not (Test-Path -LiteralPath $f)) { Write-VswWarn ('skip missing: {0}' -f $f); continue }
        $h = Get-VswSha256 $f
        ('{0}  {1}' -f $h, (Split-Path -Leaf $f)) | Set-Content -LiteralPath ('{0}.sha256' -f $f) -Encoding ASCII
        Write-Host ('{0}  {1}' -f $h, (Get-VswRelPath $f))
    }
}

function Test-VswIsoHashes {
    param([string[]]$Files = @(), [string]$Expect = '')
    $rc = 0
    if ($Files.Count -eq 0) { $Files = @(Get-VswImages | ForEach-Object { $_.FullName }) }
    foreach ($f in $Files) {
        $got = Get-VswSha256 $f
        $want = if ($Expect) { $Expect.ToLowerInvariant() } else { Get-VswSidecarHash $f }
        if (-not $want) { Write-Host ('NOSID {0}' -f (Get-VswRelPath $f)); $rc = 1; continue }
        if ($got -eq $want) { Write-Host ('OK    {0}' -f (Get-VswRelPath $f)) }
        else { Write-Host ('FAIL  {0} (expected {1} got {2})' -f (Get-VswRelPath $f), $want, $got); $rc = 1 }
    }
    return $rc
}

function Invoke-VswIsoDedupe {
    param([switch]$Delete)
    $root = Resolve-VswRoot
    $groups = @{}
    foreach ($f in (Get-VswImages)) {
        $h = Get-VswSidecarHash $f.FullName
        if (-not $h) { $h = Get-VswSha256 $f.FullName }
        if (-not $groups.ContainsKey($h)) { $groups[$h] = [System.Collections.Generic.List[object]]::new() }
        $groups[$h].Add($f)
    }
    $found = 0
    foreach ($k in $groups.Keys) {
        $list = @($groups[$k] | Sort-Object { $_.FullName.Length }, FullName)
        if ($list.Count -lt 2) { continue }
        $found++
        Write-Host ('DUPLICATE {0}' -f $k.Substring(0, [Math]::Min(16, $k.Length)))
        foreach ($f in $list) { Write-Host ('  {0}' -f (Get-VswRelPath $f.FullName $root)) }
        if ($Delete) {
            $keep = $list[0]
            foreach ($f in $list | Select-Object -Skip 1) {
                if (-not $script:VSW_DRYRUN) {
                    Remove-Item -LiteralPath $f.FullName -Force
                    Remove-Item -LiteralPath ('{0}.sha256' -f $f.FullName) -Force -ErrorAction SilentlyContinue
                }
                Write-VswOk ('removed {0}' -f (Get-VswRelPath $f.FullName $root))
            }
        }
    }
    if ($found -eq 0) { Write-Host 'no duplicates' }
}

function Invoke-VswIsoDownload {
    param([string]$Url, [string]$Expect = '', [string]$Dest = '')
    $root = Resolve-VswRoot
    if (-not $Dest) { $Dest = [System.IO.Path]::GetFileName(($Url -split '\?')[0]) }
    $isoDir = Join-Path $root 'ISO'
    if (-not (Test-Path -LiteralPath $isoDir)) { New-Item -ItemType Directory -Path $isoDir -Force | Out-Null }
    $destPath = if ([System.IO.Path]::IsPathRooted($Dest)) { $Dest } else { Join-Path $isoDir $Dest }
    $tmp = Get-VswTempFile
    Write-VswInfo ('downloading {0}' -f $Url)
    Save-VswDownload $Url $tmp 1800
    $h = Get-VswSha256 $tmp
    if ($Expect -and $h -ne $Expect.ToLowerInvariant()) {
        Remove-Item -LiteralPath $tmp -Force
        Stop-Vsw ('checksum mismatch: got {0} expected {1}' -f $h, $Expect)
    }
    if (-not $script:VSW_DRYRUN) { Move-Item -LiteralPath $tmp -Destination $destPath -Force }
    ('{0}  {1}' -f $h, (Split-Path -Leaf $destPath)) | Set-Content -LiteralPath ('{0}.sha256' -f $destPath) -Encoding ASCII
    Write-VswOk ('saved {0} ({1})' -f (Get-VswRelPath $destPath $root), $h)
}

function New-VswIsoCatalog {
    param([switch]$Apply)
    $root = Resolve-VswRoot
    $aliases = [System.Collections.Generic.List[object]]::new()
    $classes = [System.Collections.Generic.List[object]]::new()
    $tips = [System.Collections.Generic.List[object]]::new()
    foreach ($f in (Get-VswImages)) {
        $rel = Get-VswRelPath $f.FullName $root
        $r = Get-VswIsoInfo $f.FullName
        $base = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
        $alias = ($base -replace '[_\-]+', ' ' -replace '\s+', ' ').Trim()
        $aliases.Add([ordered]@{ image = $rel; alias = $alias })
        $classes.Add([ordered]@{ key = $f.Name; class = $r.family })
        $tips.Add([ordered]@{ image = $rel; tip = ('{0} | {1}' -f $r.family.ToUpperInvariant(), $r.arch) })
    }
    $patch = [ordered]@{
        menu_alias = $aliases.ToArray()
        menu_class = $classes.ToArray()
        menu_tip = [ordered]@{ tips = $tips.ToArray() }
    }
    $text = ConvertTo-VswJsonText $patch
    if ($Apply) {
        $json = Get-VswVentoyJsonPath
        Backup-VswJson $json
        $cur = Get-VswJsonObject $json
        $merged = Merge-VswJson $cur $patch
        Save-VswJson $json $merged
        Write-VswOk ('catalog applied to {0}' -f $json)
    } else {
        Write-Host $text
    }
}
