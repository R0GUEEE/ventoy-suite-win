# Functional tests for ventoy-suite-win (PowerShell 5.1+)
$ErrorActionPreference = 'Stop'
$vswHome = Split-Path -Parent $PSScriptRoot
foreach ($lib in @('Common','Json','Volume','Release','Disk','Iso','Plugins','Pack','WinPe','Qemu','Report','GuiController')) {
    . (Join-Path $vswHome ('lib\{0}.ps1' -f $lib))
}
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('vsw-test-{0}' -f [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$script:VSW_CONF = Join-Path $tmp 'config.json'
$script:VSW_CACHE = Join-Path $tmp 'cache'
$script:VSW_ROOT = Join-Path $tmp 'volume'
$script:VSW_YES = $true
$script:VSW_JSON = $false
$PASS = 0; $FAIL = 0

function Assert-True {
    param([string]$Name, [bool]$Condition)
    if ($Condition) { $script:PASS++; Write-Host ('ok   - {0}' -f $Name) }
    else { $script:FAIL++; Write-Host ('FAIL - {0}' -f $Name) }
}
function Assert-Eq {
    param([string]$Name, $Expected, $Actual)
    if ("$Expected" -eq "$Actual") { $script:PASS++; Write-Host ('ok   - {0}' -f $Name) }
    else { $script:FAIL++; Write-Host ('FAIL - {0} (got {1} want {2})' -f $Name, $Actual, $Expected) }
}
function Assert-Throws {
    param([string]$Name, [scriptblock]$Block)
    try { & $Block | Out-Null; Assert-True $Name $false }
    catch { Assert-True $Name $true }
}
function New-FakeIso {
    param([string]$Path, [string]$VolumeId, [bool]$Bootable = $true)
    $buf = New-Object byte[] 40960
    $pvd = [System.Text.Encoding]::ASCII.GetBytes('CD001')
    $buf[32768] = 1
    [Array]::Copy($pvd, 0, $buf, 32769, 5)
    $vid = [System.Text.Encoding]::ASCII.GetBytes($VolumeId.PadRight(32))
    [Array]::Copy($vid, 0, $buf, 32808, 32)
    if ($Bootable) {
        $buf[34952] = 0
        [Array]::Copy($pvd, 0, $buf, 34953, 5)
        $el = [System.Text.Encoding]::ASCII.GetBytes('EL TORITO SPECIFICATION')
        [Array]::Copy($el, 0, $buf, 34959, $el.Length)
    }
    [System.IO.File]::WriteAllBytes($Path, $buf)
}

try {
    # Fixture volume
    New-Item -ItemType Directory -Path $script:VSW_ROOT -Force | Out-Null
    Initialize-VswVolume | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $script:VSW_ROOT 'ISO') -Force | Out-Null
    New-FakeIso (Join-Path $script:VSW_ROOT 'ISO/ubuntu-24.04.1-desktop-amd64.iso') 'UBUNTU 24.04'
    New-FakeIso (Join-Path $script:VSW_ROOT 'ISO/archlinux-2026.12.01-x86_64.iso') 'ARCH_202612'
    New-FakeIso (Join-Path $script:VSW_ROOT 'ISO/alpine-3.21.0-aarch64.iso') 'ALPINE' $false
    [System.IO.File]::WriteAllText((Join-Path $script:VSW_ROOT 'ISO/dup-a.iso'), 'duplicate content')
    [System.IO.File]::WriteAllText((Join-Path $script:VSW_ROOT 'ISO/dup-b.iso'), 'duplicate content')

    # --- Config ---
    Assert-Eq 'config default release' 'auto' (Get-VswConfig).release
    Set-VswConfigValue 'release' '1.1.19'
    Assert-Eq 'config set release' '1.1.19' (Get-VswConfig).release
    Assert-Throws 'config rejects unknown key' { Set-VswConfigValue 'NOPE' 'x' }
    $script:VSW_RELEASE = '1.1.19'

    # --- JSON validation + identity-aware merge ---
    $j = Join-Path $tmp 'test.json'
    [System.IO.File]::WriteAllText($j, '{"menu_alias":[{"image":"/a.iso","alias":"A"},{"image":"/b.iso","alias":"B"}],"control":[{"VTOY_MENU_TIMEOUT":"10"}]}')
    Assert-Eq 'json valid' 0 (Test-VswJson (Get-VswJsonObject $j))
    [System.IO.File]::WriteAllText($j, '{ bad json')
    Assert-Throws 'json rejects bad syntax' { Get-VswJsonObject $j }
    [System.IO.File]::WriteAllText($j, ([char]0xFEFF) + '{"control":[]}')
    Assert-Throws 'json rejects BOM' { Get-VswJsonObject $j }
    $base = [ordered]@{ menu_alias = @([ordered]@{ image = '/a.iso'; alias = 'A' }, [ordered]@{ image = '/b.iso'; alias = 'B' }); control = @([ordered]@{ VTOY_MENU_TIMEOUT = '10' }) }
    $patch = [ordered]@{ menu_alias = @([ordered]@{ image = '/b.iso'; alias = 'B2' }); control = @([ordered]@{ VTOY_MENU_TIMEOUT = '15' }) }
    $merged = Merge-VswJson $base $patch
    Assert-Eq 'merge keeps 2 aliases' 2 @($merged.menu_alias).Count
    Assert-Eq 'merge updates identity' 'B2' @($merged.menu_alias | Where-Object { $_.image -eq '/b.iso' })[0].alias
    Assert-Eq 'merge updates control key' '15' @($merged.control)[0].VTOY_MENU_TIMEOUT
    Assert-Eq 'merge rejects unknown key' 1 (Test-VswJson (Merge-VswJson $base ([ordered]@{ future_key = 1 })) -Strict)

    # --- Volume + ISO probe ---
    Assert-Eq 'volume root' $script:VSW_ROOT (Resolve-VswRoot)
    Assert-Eq 'image count' 5 @(Get-VswImages).Count
    Assert-Eq 'relpath' '/ISO/ubuntu-24.04.1-desktop-amd64.iso' (Get-VswRelPath (Join-Path $script:VSW_ROOT 'ISO/ubuntu-24.04.1-desktop-amd64.iso'))
    $probe = Get-VswIsoInfo (Join-Path $script:VSW_ROOT 'ISO/ubuntu-24.04.1-desktop-amd64.iso')
    Assert-Eq 'iso volume id' 'UBUNTU 24.04' $probe.volume_id
    Assert-Eq 'iso family' 'ubuntu' $probe.family
    Assert-Eq 'iso arch x86_64' 'x86_64' $probe.arch
    Assert-Eq 'iso bootable' 'True' $probe.bootable
    Assert-Eq 'iso non-bootable' 'False' (Get-VswIsoInfo (Join-Path $script:VSW_ROOT 'ISO/alpine-3.21.0-aarch64.iso')).bootable
    Assert-Eq 'iso arch aarch64' 'aarch64' (Get-VswIsoInfo (Join-Path $script:VSW_ROOT 'ISO/alpine-3.21.0-aarch64.iso')).arch

    Invoke-VswIsoHash | Out-Null
    Assert-True 'sidecar created' (Test-Path -LiteralPath (Join-Path $script:VSW_ROOT 'ISO/ubuntu-24.04.1-desktop-amd64.iso.sha256'))
    Assert-Eq 'verify all ok' 0 (Test-VswIsoHashes)
    $dup = Join-Path $script:VSW_ROOT 'ISO/dup-a.iso'
    ('0' * 64 + '  dup-a.iso') | Set-Content -LiteralPath ($dup + '.sha256') -Encoding ASCII
    Assert-Eq 'verify detects mismatch' 1 (Test-VswIsoHashes $dup)
    Invoke-VswIsoHash $dup | Out-Null
    Assert-Eq 'verify explicit expect ok' 0 (Test-VswIsoHashes $dup (Get-VswSha256 $dup))
    Invoke-VswIsoDedupe -Delete | Out-Null
    Assert-Eq 'dedupe removes copy' 1 @(Get-ChildItem -LiteralPath (Join-Path $script:VSW_ROOT 'ISO') -Filter 'dup-*.iso').Count
    New-VswIsoCatalog -Apply
    $vjson = Get-VswJsonObject (Get-VswVentoyJsonPath)
    Assert-Eq 'catalog aliases' 4 @($vjson.menu_alias).Count

    # --- Control, plugins, themes, persistence ---
    Assert-Eq 'control default' '0' (Get-VswControlValue 'VTOY_DEFAULT_MENU_MODE')
    Set-VswControlValue 'VTOY_MENU_TIMEOUT' '15'
    Assert-Eq 'control set' '15' (Get-VswControlValue 'VTOY_MENU_TIMEOUT')
    Assert-Throws 'control rejects bogus key' { Set-VswControlValue 'BOGUS' '1' }
    Set-VswPluginToggle 'grub_menu' $true
    Assert-True 'grub menu enabled' (Test-Path -LiteralPath (Join-Path $script:VSW_ROOT 'ventoy/ventoy_grub.cfg'))
    Set-VswPluginToggle 'grub_menu' $false
    Assert-True 'grub menu disabled' (-not (Test-Path -LiteralPath (Join-Path $script:VSW_ROOT 'ventoy/ventoy_grub.cfg')))
    New-Item -ItemType Directory -Path (Join-Path $script:VSW_ROOT 'ventoy/theme\mytheme') -Force | Out-Null
    'title: "TEST"' | Set-Content -LiteralPath (Join-Path $script:VSW_ROOT 'ventoy/theme\mytheme\theme.txt')
    Set-VswTheme 'mytheme'
    $vjson = Get-VswJsonObject (Get-VswVentoyJsonPath)
    Assert-Eq 'theme active' '/ventoy/theme/mytheme/theme.txt' $vjson.theme.file
    Add-VswPersistence '/ISO/ubuntu-24.04.1-desktop-amd64.iso' 16
    $dat = Join-Path $script:VSW_ROOT 'ventoy/persistence\ubuntu-24.04.1-desktop-amd64.dat'
    Assert-Eq 'persistence backend 16M' 16 ([int]((Get-Item -LiteralPath $dat).Length / 1MB))
    Extend-VswPersistence '/ISO/ubuntu-24.04.1-desktop-amd64.iso' 4
    Assert-Eq 'persistence extended 20M' 20 ([int]((Get-Item -LiteralPath $dat).Length / 1MB))
    Remove-VswPersistence '/ISO/ubuntu-24.04.1-desktop-amd64.iso' -DeleteFile
    Assert-True 'persistence backend removed' (-not (Test-Path -LiteralPath $dat))

    # --- Boot pack installer ---
    Install-VswBootPack -WithExamples -Force
    $vjson = Get-VswJsonObject (Get-VswVentoyJsonPath)
    Assert-Eq 'pack theme' '/ventoy/theme/noctis/theme.txt' $vjson.theme.file
    Assert-Eq 'pack preserves custom control' '15' @($vjson.control | Where-Object { $_.PSObject.Properties.Name -contains 'VTOY_MENU_TIMEOUT' })[0].VTOY_MENU_TIMEOUT
    Assert-True 'pack examples merged' ($null -ne $vjson.auto_install)
    Assert-True 'pack theme assets' (Test-Path -LiteralPath (Join-Path $script:VSW_ROOT 'ventoy/theme\noctis\background.png'))
    Assert-True 'pack backups' (@(Get-ChildItem -LiteralPath (Join-Path $script:VSW_ROOT 'ventoy') -Filter 'ventoy.json.pack-bak.*').Count -ge 1)

    # --- Report ---
    $status = Get-VswStatusObject
    Assert-Eq 'status iso count' 4 $status.iso_count
    Assert-Eq 'status valid json' 'True' $status.ventoy_json_valid

    # --- Release fetch via file:// mirror (both Windows zip and Linux tar.gz) ---
    $fake = Join-Path $tmp 'fake-github'
    $rel = Join-Path $fake 'ventoy/Ventoy/releases/download/v1.1.19'
    $src = Join-Path $tmp 'rel-src'
    New-Item -ItemType Directory -Path $rel -Force | Out-Null
    foreach ($d in @('boot','ventoy','tool')) { New-Item -ItemType Directory -Path (Join-Path $src $d) -Force | Out-Null }
    foreach ($f in @('Ventoy2Disk.exe','VentoyPlugson.exe','VentoyVlnk.exe','Ventoy2Disk.sh','VentoyPlugson.sh','VentoyVlnk.sh','tool/VentoyWorker.sh')) {
        'fake' | Set-Content -LiteralPath (Join-Path $src $f)
    }
    'boot' | Set-Content -LiteralPath (Join-Path $src 'boot/boot.img')
    '1.1.19' | Set-Content -LiteralPath (Join-Path $src 'ventoy/version')
    $zip = Join-Path $rel 'ventoy-1.1.19-windows.zip'
    $targz = Join-Path $rel 'ventoy-1.1.19-linux.tar.gz'
    Compress-Archive -Path (Join-Path $src '*') -DestinationPath $zip -Force
    & tar -czf $targz -C $src .
    if ($LASTEXITCODE -ne 0) { throw 'tar failed to build fixture' }
    $shaLines = @()
    foreach ($pair in @(@($zip,'ventoy-1.1.19-windows.zip'), @($targz,'ventoy-1.1.19-linux.tar.gz'))) {
        $shaLines += ('{0}  {1}' -f (Get-VswSha256 $pair[0]), $pair[1])
    }
    $shaLines | Set-Content -LiteralPath (Join-Path $rel 'sha256.txt') -Encoding ASCII
    $api = Join-Path $fake 'api/repos/ventoy/Ventoy'
    New-Item -ItemType Directory -Path $api -Force | Out-Null
    (@([ordered]@{ tag_name = 'v1.1.19'; published_at = '2026-12-04';
        assets = @([ordered]@{ name = 'ventoy-1.1.19-windows.zip' }, [ordered]@{ name = 'ventoy-1.1.19-linux.tar.gz' }) }) |
        ConvertTo-Json -Depth 6) | Set-Content -LiteralPath (Join-Path $api 'releases') -Encoding UTF8
    $script:VSW_GITHUB_API = 'file://' + (Join-Path $fake 'api')
    $script:VSW_GITHUB_DOWNLOAD = 'file://' + $fake
    $asset = Get-VswAssetName '1.1.19'
    Assert-Eq 'platform release asset' $(if (Test-VswWindows) { 'ventoy-1.1.19-windows.zip' } else { 'ventoy-1.1.19-linux.tar.gz' }) $asset
    Assert-Eq 'release latest' '1.1.19' (Get-VswReleaseLatest)
    $rdir = Get-VswReleaseFetch '1.1.19'
    $marker = if (Test-VswWindows) { 'Ventoy2Disk.exe' } else { 'Ventoy2Disk.sh' }
    Assert-True 'release extracted' (Test-Path -LiteralPath (Join-Path $rdir $marker))
    Assert-Eq 'cached release' '1.1.19' (@(Get-VswCachedReleases)[0])
    Set-Content -LiteralPath (Join-Path (Get-VswReleaseDir) $asset) 'corrupt'
    Assert-Throws 'release rejects corrupt archive' { Get-VswReleaseFetch '1.1.19' }
    Copy-Item -LiteralPath $(if ($asset -like '*.zip') { $zip } else { $targz }) `
        -Destination (Join-Path (Get-VswReleaseDir) $asset) -Force

    # --- Disk target guards + dry run (platform-aware) ---
    if (Test-VswWindows) {
        Assert-Eq 'disk target drive' '/Drive:E:' (ConvertTo-VswDiskTarget 'e:')
        Assert-Eq 'disk target phy' '/PhyDrive:2' (ConvertTo-VswDiskTarget '/PhyDrive:2')
        $devTarget = 'E:'; $badTarget = 'not-a-disk'
    } else {
        Assert-Eq 'disk target linux' '/dev/sdb' (ConvertTo-VswDiskTarget 'sdb')
        Assert-Eq 'disk target nvme' '/dev/nvme0n1' (ConvertTo-VswDiskTarget '/dev/nvme0n1')
        $devTarget = '/dev/sdb'; $badTarget = '../etc/passwd'
    }
    Assert-Throws 'disk rejects bogus' { ConvertTo-VswDiskTarget $badTarget }
    $script:VSW_DRYRUN = $true
    Assert-Eq 'disk op dry-run' 0 (Invoke-VswDiskOp '/I' $devTarget '1.1.19' -Gpt)
    $script:VSW_DRYRUN = $false

    # --- Windows extras: Vlnk, autounattend, Secure Boot ---
    Assert-True 'vlnk suffix valid' (Test-VswVlnkName 'ubuntu.vlnk.iso')
    Assert-True 'vlnk suffix rejects uppercase' (-not (Test-VswVlnkName 'ubuntu.VLNK.iso'))
    $vlnk = Join-Path $tmp 'test.vlnk.iso'
    $payload = [System.Text.Encoding]::Unicode.GetBytes('E:\Downloads\ubuntu.iso')
    [System.IO.File]::WriteAllBytes($vlnk, $payload)
    Assert-Eq 'vlnk parse target' 'E:\Downloads\ubuntu.iso' (Get-VswVlnkInfo $vlnk).target
    $xmlPath = Join-Path $tmp 'autounattend.xml'
    New-VswAutounattend $xmlPath -UserName 'dillin & team' -BypassWin11Checks
    [xml]$doc = Get-Content -LiteralPath $xmlPath -Raw
    Assert-Eq 'autounattend valid XML' 'dillin & team' $doc.unattend.settings[2].component.UserAccounts.LocalAccounts.LocalAccount.Name
    Assert-True 'autounattend Win11 bypass' ($doc.OuterXml.Contains('BypassTPMCheck'))
    Set-VswSecureBootPolicy '1'
    Assert-Eq 'secure boot policy' '1' (Get-VswControlValue 'VTOY_SECURE_BOOT_POLICY')

    # --- QEMU harness mock ---
    Assert-Eq 'qemu profile count' 6 @(Get-VswProfiles).Count
    $qout = Join-Path $tmp 'qemu-results'
    Assert-True 'qemu mock all' (Invoke-VswQemuAll -OutDir $qout -Mock)
    Assert-True 'qemu junit generated' (Test-Path -LiteralPath (Join-Path $qout 'junit.xml'))
    $junit = Get-Content -LiteralPath (Join-Path $qout 'junit.xml') -Raw
    Assert-True 'qemu junit failures=0' ($junit.Contains('failures="0"'))
    # Negative profile
    $bad = Join-Path $vswHome 'profiles/zz-fail-test.conf'
    "name=zz-fail-test`npartition_style=mbr`nexpect=IMPOSSIBLE`nmock_serial=Ventoy ok" | Set-Content -LiteralPath $bad
    Assert-True 'qemu negative profile fails' (-not (Invoke-VswQemuProfile 'zz-fail-test' (Join-Path $tmp 'qemu-bad') -Mock))
    Remove-Item -LiteralPath $bad -Force

    # --- Platform and console TUI ---
    Assert-Eq 'platform detected' $(if ($IsWindows) { 'windows' } else { 'linux' }) (Get-VswPlatform)
    Assert-Eq 'status includes platform' (Get-VswPlatform) $status.platform
    Assert-True 'disks listed' (@(Get-VswDisks) -is [System.Array])
    if (Test-VswLinux) {
        Assert-Throws 'DISM requires Windows' { Get-VswWimInfo '/tmp/nonexistent.wim' }
        Invoke-VswTuiMenu -InputLines @('status','q') | Out-Null
        Assert-True 'console TUI runs on Linux' $true
    }

    # --- CLI dispatch smoke ---
    $cliQemu = & pwsh -NoProfile -File (Join-Path $vswHome 'ventoy-suite.ps1') qemu list
    Assert-Eq 'cli qemu list' 6 @($cliQemu).Count
    $cliCfg = & pwsh -NoProfile -File (Join-Path $vswHome 'ventoy-suite.ps1') -Config $script:VSW_CONF config get release
    Assert-Eq 'cli config get' '1.1.19' $cliCfg

    Write-Host ("`n{0} passed, {1} failed" -f $PASS, $FAIL)
    if ($FAIL -gt 0) { exit 1 }
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
