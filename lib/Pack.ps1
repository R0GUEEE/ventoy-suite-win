# NOCTIS Ventoy boot plugin pack installer (PowerShell)

function Install-VswBootPack {
    param([switch]$WithExamples, [switch]$Force)
    $root = Initialize-VswVolume
    $src = Get-VswHomePath 'data/pack/ventoy'
    $json = Join-Path $root 'ventoy/ventoy.json'
    $grub = Join-Path $root 'ventoy/ventoy_grub.cfg'
    $ts = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    if (Test-Path -LiteralPath $json) { Copy-Item -LiteralPath $json -Destination ('{0}.pack-bak.{1}' -f $json, $ts) -Force }
    if (Test-Path -LiteralPath $grub) { Copy-Item -LiteralPath $grub -Destination ('{0}.pack-bak.{1}' -f $grub, $ts) -Force }

    foreach ($d in @('theme','script','plugin','icons')) {
        $sd = Join-Path $src $d
        $dd = Join-Path $root ('ventoy/{0}' -f $d)
        if (Test-Path -LiteralPath $sd) {
            if (-not (Test-Path -LiteralPath $dd)) { New-Item -ItemType Directory -Path $dd -Force | Out-Null }
            Copy-Item -Path (Join-Path $sd '*') -Destination $dd -Recurse -Force
        }
    }
    if ($Force -or -not (Test-Path -LiteralPath $grub)) {
        Copy-Item -LiteralPath (Join-Path $src 'ventoy_grub.cfg') -Destination $grub -Force
    } else {
        Write-VswWarn 'keeping existing ventoy_grub.cfg (use -Force to replace)'
    }

    $base = Get-VswJsonObject (Join-Path $src 'ventoy.json')
    if ($WithExamples) {
        $ex = Get-VswJsonObject (Get-VswHomePath 'data/pack/optional/ventoy.json.examples')
        $base = Merge-VswJson $base $ex
    }
    $current = Get-VswJsonObject $json
    $merged = Merge-VswJson $base $current
    $mh = ConvertTo-VswHashtable $merged
    $t = if ($mh.Contains('theme')) { ConvertTo-VswHashtable $mh['theme'] } else { [ordered]@{} }
    $t['file'] = '/ventoy/theme/noctis/theme.txt'
    $mh['theme'] = $t
    Save-VswJson $json $mh
    Write-VswOk ('installed NOCTIS boot pack into {0}' -f $root)
}
