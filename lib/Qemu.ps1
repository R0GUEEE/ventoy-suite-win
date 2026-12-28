# QEMU boot-test harness (PowerShell) — mock mode parity + optional real QEMU invocation

$script:VSW_MARKER = [System.Text.Encoding]::ASCII.GetBytes('XXXXXXXXXXXXXXXXVT')

function Get-VswProfiles {
    return @(Get-ChildItem -LiteralPath (Get-VswHomePath 'profiles') -Filter '*.conf' -File |
        Sort-Object Name | ForEach-Object { $_.BaseName })
}

function Read-VswProfile {
    param([string]$Name)
    $path = Join-Path (Get-VswHomePath 'profiles') ($Name + '.conf')
    if (-not (Test-Path -LiteralPath $path)) { Stop-Vsw ('profile not found: {0}' -f $Name) }
    $p = [ordered]@{ name = $Name; expect = @(); reject = @(); mock_serial = '' }
    foreach ($line in (Get-Content -LiteralPath $path)) {
        if (-not $line -or $line.StartsWith('#') -or $line -notmatch '=') { continue }
        $k = $line.Substring(0, $line.IndexOf('=')).Trim()
        $v = $line.Substring($line.IndexOf('=') + 1).Trim()
        if ($k -eq 'expect' -or $k -eq 'reject') { $p[$k] = @($p[$k]) + @($v) }
        else { $p[$k] = $v }
    }
    return $p
}

function Set-VswUint32 {
    param([byte[]]$Buffer, [int]$Offset, [uint32]$Value)
    [Array]::Copy([BitConverter]::GetBytes($Value), 0, $Buffer, $Offset, 4)
}
function Set-VswUint64 {
    param([byte[]]$Buffer, [int]$Offset, [uint64]$Value)
    [Array]::Copy([BitConverter]::GetBytes($Value), 0, $Buffer, $Offset, 8)
}

function New-VswSyntheticImage {
    param([string]$Path, [string]$Style = 'mbr', [int]$SizeMb = 16)
    $sector = 512
    $size = [long]$SizeMb * 1MB
    $dataStart = 2048
    $efiStart = 4096
    $efiSectors = 2048
    $dataSectors = [int]($size / $sector) - $dataStart - $efiSectors - 128
    $fs = [System.IO.File]::Create($Path)
    try {
        $fs.SetLength($size)
        $boot = New-Object byte[] 512
        $boot[0] = 0xEB; $boot[1] = 0x63; $boot[2] = 0x90
        [Array]::Copy($script:VSW_MARKER, 0, $boot, 384, $script:VSW_MARKER.Length)
        if ($Style -eq 'gpt') {
            $boot[450] = 0xEE
            Set-VswUint32 $boot 458 ([uint32]([int]($size / $sector) - 1))
        } else {
            $boot[450] = 0x0C
            Set-VswUint32 $boot 454 ([uint32]$dataStart)
            Set-VswUint32 $boot 458 ([uint32]$dataSectors)
            $boot[462] = 0x80
            $boot[466] = 0x07
            Set-VswUint32 $boot 470 ([uint32]$efiStart)
            Set-VswUint32 $boot 474 ([uint32]$efiSectors)
        }
        $boot[510] = 0x55; $boot[511] = 0xAA
        $fs.Seek(0, [System.IO.SeekOrigin]::Begin) | Out-Null
        $fs.Write($boot, 0, 512)

        if ($Style -eq 'gpt') {
            $hdr = New-Object byte[] 92
            [Array]::Copy([System.Text.Encoding]::ASCII.GetBytes('EFI PART'), 0, $hdr, 0, 8)
            Set-VswUint32 $hdr 8 ([uint32]0x00010000)
            Set-VswUint32 $hdr 12 ([uint32]92)
            Set-VswUint64 $hdr 24 ([uint64]1)
            Set-VswUint64 $hdr 32 ([uint64]($size / $sector - 1))
            Set-VswUint64 $hdr 40 ([uint64]34)
            Set-VswUint64 $hdr 48 ([uint64]($size / $sector - 34))
            Set-VswUint64 $hdr 72 ([uint64]2)
            Set-VswUint32 $hdr 80 ([uint32]128)
            Set-VswUint32 $hdr 84 ([uint32]128)
            $fs.Seek(512, [System.IO.SeekOrigin]::Begin) | Out-Null
            $fs.Write($hdr, 0, 92)
            $entries = New-Object byte[] (128 * 128)
            $guids = @(
                [byte[]](0xc1,0x2a,0x73,0x28,0xf8,0x1f,0x11,0xd2,0xba,0x4b,0x00,0xa0,0xc9,0x3e,0xc9,0x3b),
                [byte[]](0x0f,0xc6,0x3d,0xaf,0x84,0x83,0x47,0x72,0x8e,0x79,0x3d,0x69,0xd8,0x47,0x7d,0xe4)
            )
            $starts = @($efiStart, $dataStart)
            $counts = @($efiSectors, $dataSectors)
            $names = @('VTOYEFI', 'Ventoy')
            for ($i = 0; $i -lt 2; $i++) {
                $off = $i * 128
                [Array]::Copy($guids[$i], 0, $entries, $off, 16)
                Set-VswUint64 $entries ($off + 32) ([uint64]$starts[$i])
                Set-VswUint64 $entries ($off + 40) ([uint64]($starts[$i] + $counts[$i] - 1))
                [Array]::Copy([System.Text.Encoding]::Unicode.GetBytes($names[$i]), 0, $entries, ($off + 56), ($names[$i].Length * 2))
            }
            $fs.Seek(1024, [System.IO.SeekOrigin]::Begin) | Out-Null
            $fs.Write($entries, 0, $entries.Length)
        }
        $fs.Seek(2048 * $sector + 384, [System.IO.SeekOrigin]::Begin) | Out-Null
        $fs.Write($script:VSW_MARKER, 0, $script:VSW_MARKER.Length)
    } finally { $fs.Dispose() }
}

function Test-VswSyntheticImage {
    param([string]$Path, [string]$ExpectedStyle)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $mbrOk = $bytes.Length -ge 512 -and $bytes[510] -eq 0x55 -and $bytes[511] -eq 0xAA
    $gpt = $bytes.Length -ge 520 -and [System.Text.Encoding]::ASCII.GetString($bytes, 512, 8) -eq 'EFI PART'
    $style = if ($gpt) { 'gpt' } elseif ($mbrOk) { 'mbr' } else { 'unknown' }
    $marker = $false
    $limit = [Math]::Min($bytes.Length, 8MB)
    $text = [System.Text.Encoding]::ASCII.GetString($bytes, 0, $limit)
    $marker = $text.Contains('XXXXXXXXXXXXXXXXVT')
    if (-not $mbrOk -or -not $marker -or $style -ne $ExpectedStyle) {
        Stop-Vsw ('image probe failed: style={0} mbr={1} ventoy={2}' -f $style, $mbrOk, $marker)
    }
    return $true
}

function Invoke-VswQemuProfile {
    param([string]$Name, [string]$OutDir, [switch]$Mock, [string]$QemuBin = '')
    $p = Read-VswProfile $Name
    $dir = Join-Path $OutDir $Name
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $img = Join-Path $dir 'disk.img'
    New-VswSyntheticImage $img ([string]$p.partition_style) 16 | Out-Null
    Test-VswSyntheticImage $img ([string]$p.partition_style) | Out-Null
    $log = Join-Path $dir 'serial.log'
    $rc = 0
    if ($Mock -or -not $QemuBin) {
        ([string]$p.mock_serial + "`nmock-qemu: booted synthetic image") | Set-Content -LiteralPath $log -Encoding UTF8
    } else {
        $qargs = @('-m', [string]$p.memory_mb, '-smp', '2', '-display', 'none', '-nographic',
                   '-serial', 'stdio', '-monitor', 'none', '-drive', ('file={0},format=raw' -f $img))
        & $QemuBin @qargs 2>&1 | Out-File -LiteralPath $log -Encoding utf8
        $rc = $LASTEXITCODE
    }
    $text = Get-Content -LiteralPath $log -Raw
    $failures = 0
    foreach ($pat in @($p.expect)) {
        if ($pat -and -not $text.Contains($pat)) {
            Write-VswWarn ('expect missing: {0}' -f $pat); $failures++
        }
    }
    foreach ($pat in @($p.reject)) {
        if ($pat -and $text.Contains($pat)) {
            Write-VswWarn ('forbidden string: {0}' -f $pat); $failures++
        }
    }
    $status = if ($failures -eq 0 -and ($rc -eq 0 -or $rc -eq 124)) { 'PASS' } else { 'FAIL' }
    [ordered]@{ profile = $Name; status = $status; qemu_rc = $rc; failures = $failures; serial_log = $log } |
        ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $dir 'result.json') -Encoding UTF8
    Write-VswOk ('{0} {1}' -f $status, $Name)
    return ($status -eq 'PASS')
}

function Invoke-VswQemuAll {
    param([string]$OutDir = '', [switch]$Mock, [string]$QemuBin = '')
    if (-not $OutDir) { $OutDir = Join-Path (Get-VswCache) 'qemu-results' }
    $allOk = $true
    foreach ($name in (Get-VswProfiles)) {
        if (-not (Invoke-VswQemuProfile $name $OutDir -Mock:$Mock -QemuBin $QemuBin)) { $allOk = $false }
    }
    $results = @()
    foreach ($file in (Get-ChildItem -LiteralPath $OutDir -Recurse -Filter 'result.json')) {
        $results += (Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json)
    }
    $passed = @($results | Where-Object { $_.status -eq 'PASS' }).Count
    $failed = $results.Count - $passed
    Write-Host ("{0} passed, {1} failed" -f $passed, $failed)
    $xml = [System.Text.StringBuilder]::new()
    [void]$xml.AppendLine('<?xml version="1.0" encoding="utf-8"?>')
    [void]$xml.AppendLine(('<testsuite name="ventoy-qemu-win" tests="{0}" failures="{1}">' -f $results.Count, $failed))
    foreach ($r in $results) {
        [void]$xml.AppendLine(('  <testcase name="{0}" />' -f $r.profile))
    }
    [void]$xml.AppendLine('</testsuite>')
    $xml.ToString() | Set-Content -LiteralPath (Join-Path $OutDir 'junit.xml') -Encoding UTF8
    return $allOk
}
