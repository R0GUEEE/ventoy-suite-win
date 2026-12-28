<#
.SYNOPSIS
ventoy-suite-win — native PowerShell toolkit for Ventoy on Windows.
#>
[CmdletBinding(PositionalBinding=$false)]
param(
    [string]$Root = '',
    [string]$Config = '',
    [string]$Cache = '',
    [string]$Release = 'auto',
    [switch]$Json,
    [switch]$DryRun,
    [switch]$Yes,
    [switch]$Force,
    [switch]$Mock,
    [string]$OutDir = '',
    [string]$QemuBin = '',
    [switch]$Version,
    [Parameter(ValueFromRemainingArguments=$true)][string[]]$Rest
)

$ErrorActionPreference = 'Stop'
foreach ($lib in @('Common','Json','Volume','Release','Disk','Iso','Plugins','Pack','WinPe','Qemu','Report')) {
    . (Join-Path $PSScriptRoot ('lib\{0}.ps1' -f $lib))
}
if ($Root) { $script:VSW_ROOT = $Root }
if ($Config) { $script:VSW_CONF = $Config }
if ($Cache) { $script:VSW_CACHE = $Cache }
if ($Release) { $script:VSW_RELEASE = $Release }
if ($Json) { $script:VSW_JSON = $true }
if ($DryRun) { $script:VSW_DRYRUN = $true }
if ($Yes) { $script:VSW_YES = $true }
if ($Force) { $script:VSW_FORCE = $true }
if ($Version) { Write-Host ('ventoy-suite-win {0}' -f $script:VSW_VERSION); exit 0 }

function Show-VswUsage {
    @'
ventoy-suite-win 1.0.0 — native PowerShell toolkit for Ventoy

Usage: .\ventoy-suite.ps1 [OPTIONS] COMMAND [ARGS]

Options:
  -Root DIR       Ventoy volume root (drive letter or directory)
  -Config FILE    Config JSON path
  -Cache DIR      Release cache
  -Release VER    Ventoy version (auto or 1.1.19)
  -Json -DryRun -Yes -Force -Mock -OutDir DIR -QemuBin PATH -Version

Commands:
  status | diag | config list|get|set
  list                              List physical disks and Ventoy volumes
  release list|latest|fetch|cached
  install DISK [-Gpt] [-NoSecureBoot] [-ReserveMb N] [-Fs NTFS|EXFAT|FAT32]
  update DISK [-Gpt] [-NoSecureBoot]
  plugson [DISK]
  iso table|scan|hash|verify|dedupe|download|catalog|info
  control list|keys|get|set
  plugin list|enable|disable
  theme list|set
  persistence list|add|remove|extend
  pack install [-WithExamples] [-Force]
  vlnk create|info                   Windows Vlnk tooling
  wim info|mount|unmount|driver      WinPE/WIM DISM tooling
  winpe iso|autounattend             WinPE ISO and autounattend.xml generator
  secureboot status|policy           Secure Boot status and Ventoy policy
  qemu list|all                      QEMU boot-test harness (mock by default)
  gui [-Root DIR] [-DryRun]          Launch WinForms GUI (Windows only)
  inventory [-Format csv|json|md]
  help [COMMAND]
'@ | Write-Host
}

$cmd = if ($Rest.Count -gt 0) { $Rest[0] } else { 'help' }
$argsRest = @(if ($Rest.Count -gt 1) { $Rest[1..($Rest.Count - 1)] })

switch ($cmd) {
    'help' { Show-VswUsage }
    'status' { Show-VswStatus }
    'diag' { Show-VswDiag }
    'config' {
        $sub = if ($argsRest.Count -gt 0) { $argsRest[0] } else { 'list' }
        $cfg = Get-VswConfig
        if ($sub -eq 'list') { $cfg.GetEnumerator() | Format-Table Key, Value -AutoSize | Out-String | Write-Host }
        elseif ($sub -eq 'get') { Write-Host $cfg[$argsRest[1]] }
        elseif ($sub -eq 'set') { Set-VswConfigValue $argsRest[1] $argsRest[2] }
        else { Stop-Vsw ('unknown config subcommand: {0}' -f $sub) }
    }
    'list' {
        Write-Host 'PHYSICAL DISKS'
        Get-VswDisks | Format-Table Number, FriendlyName, SizeText, BusType, PartitionStyle, IsSystem -AutoSize | Out-String | Write-Host
        Write-Host 'DETECTED VENTOY VOLUMES'
        $roots = Get-VswDetectRoots
        if ($roots.Count -eq 0) { Write-Host '  (none)' } else { $roots | ForEach-Object { Write-Host ('  {0}' -f $_) } }
    }
    'release' {
        $sub = if ($argsRest.Count -gt 0) { $argsRest[0] } else { 'list' }
        if ($sub -eq 'latest') { Write-Host (Get-VswReleaseLatest) }
        elseif ($sub -eq 'fetch') { Get-VswReleaseFetch $argsRest[1] | Write-Host }
        elseif ($sub -eq 'cached') { Get-VswCachedReleases | Write-Host }
        elseif ($sub -eq 'list') {
            Get-VswReleaseIndex | Select-Object -First 15 | Format-Table tag, date -AutoSize | Out-String | Write-Host
        } else { Stop-Vsw ('unknown release subcommand: {0}' -f $sub) }
    }
    'install' {
        if ($argsRest.Count -lt 1) { Stop-Vsw 'usage: install DISK [options]' }
        $target = $argsRest[0]
        Confirm-Vsw ('install Ventoy to {0} (ALL DATA WILL BE LOST)' -f $target) | Out-Null
        $gpt = $argsRest -contains '-Gpt'
        $nosb = $argsRest -contains '-NoSecureBoot'
        $reserve = 0; $fs = ''
        for ($i = 1; $i -lt $argsRest.Count; $i++) {
            if ($argsRest[$i] -eq '-ReserveMb') { $reserve = [int]$argsRest[$i + 1]; $i++ }
            if ($argsRest[$i] -eq '-Fs') { $fs = $argsRest[$i + 1]; $i++ }
        }
        Invoke-VswDiskOp '/I' $target (Resolve-VswVersion) -Gpt:$gpt -NoSecureBoot:$nosb -ReserveMb $reserve -FileSystem $fs
    }
    'update' {
        if ($argsRest.Count -lt 1) { Stop-Vsw 'usage: update DISK' }
        Confirm-Vsw ('update Ventoy on {0}' -f $argsRest[0]) | Out-Null
        Invoke-VswDiskOp '/U' $argsRest[0] (Resolve-VswVersion) -Gpt:($argsRest -contains '-Gpt') -NoSecureBoot:($argsRest -contains '-NoSecureBoot')
    }
    'plugson' { Start-VswPlugson ($argsRest[0] -as [string]) }
    'iso' {
        $sub = if ($argsRest.Count -gt 0) { $argsRest[0] } else { 'table' }
        $tail = if ($argsRest.Count -gt 1) { $argsRest[1..($argsRest.Count - 1)] } else { @() }
        switch ($sub) {
            'table' { Show-VswIsoTable }
            'scan' { Show-VswIsoTable -Json -Hash:($tail -contains '-Hash') }
            'hash' { Invoke-VswIsoHash ($tail | Where-Object { $_ -notlike '-*' }) }
            'verify' {
                $expect = ''
                for ($i = 0; $i -lt $tail.Count; $i++) { if ($tail[$i] -eq '-Expect') { $expect = $tail[$i + 1] } }
                $files = @($tail | Where-Object { $_ -notlike '-*' -and $_ -ne $expect })
                $rc = Test-VswIsoHashes $files $expect
                if ($rc -ne 0) { exit 1 }
            }
            'dedupe' {
                $del = $tail -contains '-Delete'
                if ($del) { Confirm-Vsw 'delete duplicate ISOs (keeping shortest path)' | Out-Null }
                Invoke-VswIsoDedupe -Delete:$del
            }
            'download' {
                if ($tail.Count -lt 1) { Stop-Vsw 'usage: iso download URL [SHA256] [DEST]' }
                Invoke-VswIsoDownload $tail[0] $tail[1] $tail[2]
            }
            'catalog' { New-VswIsoCatalog -Apply:($tail -contains '-Apply') }
            'info' {
                foreach ($f in ($tail | Where-Object { $_ -notlike '-*' })) {
                    Write-Host (ConvertTo-VswJsonText (Get-VswIsoInfo $f -Hash:($tail -contains '-Hash')))
                }
            }
            default { Stop-Vsw ('unknown iso subcommand: {0}' -f $sub) }
        }
    }
    'control' {
        $sub = if ($argsRest.Count -gt 0) { $argsRest[0] } else { 'list' }
        if ($sub -eq 'list') { Get-VswControlList }
        elseif ($sub -eq 'keys') { $script:VSW_CONTROL_KEYS | Sort-Object | Write-Host }
        elseif ($sub -eq 'get') { Write-Host (Get-VswControlValue $argsRest[1]) }
        elseif ($sub -eq 'set') { Set-VswControlValue $argsRest[1] $argsRest[2] }
        else { Stop-Vsw ('unknown control subcommand: {0}' -f $sub) }
    }
    'plugin' {
        $sub = if ($argsRest.Count -gt 0) { $argsRest[0] } else { 'list' }
        if ($sub -eq 'list') { Get-VswPluginList }
        elseif ($sub -eq 'enable') { Set-VswPluginToggle $argsRest[1] $true }
        elseif ($sub -eq 'disable') { Set-VswPluginToggle $argsRest[1] $false }
        else { Stop-Vsw ('unknown plugin subcommand: {0}' -f $sub) }
    }
    'theme' {
        $sub = if ($argsRest.Count -gt 0) { $argsRest[0] } else { 'list' }
        if ($sub -eq 'list') { Get-VswThemeList }
        elseif ($sub -eq 'set') { Set-VswTheme $argsRest[1] }
        else { Stop-Vsw ('unknown theme subcommand: {0}' -f $sub) }
    }
    'persistence' {
        $sub = if ($argsRest.Count -gt 0) { $argsRest[0] } else { 'list' }
        if ($sub -eq 'list') { Show-VswPersistenceList }
        elseif ($sub -eq 'add') { Add-VswPersistence $argsRest[1] ([int]$argsRest[2]) $argsRest[3] }
        elseif ($sub -eq 'remove') { Remove-VswPersistence $argsRest[1] -DeleteFile:($argsRest -contains '-DeleteFile') }
        elseif ($sub -eq 'extend') { Extend-VswPersistence $argsRest[1] ([int]$argsRest[2]) }
        else { Stop-Vsw ('unknown persistence subcommand: {0}' -f $sub) }
    }
    'pack' {
        $sub = if ($argsRest.Count -gt 0) { $argsRest[0] } else { 'install' }
        if ($sub -eq 'install') {
            Install-VswBootPack -WithExamples:($argsRest -contains '-WithExamples') -Force:($argsRest -contains '-Force' -or $script:VSW_FORCE)
        } else { Stop-Vsw ('unknown pack subcommand: {0}' -f $sub) }
    }
    'vlnk' {
        $sub = if ($argsRest.Count -gt 0) { $argsRest[0] } else { 'create' }
        if ($sub -eq 'create') {
            $inp = ''; $outp = ''
            for ($i = 1; $i -lt $argsRest.Count; $i++) {
                if ($argsRest[$i] -eq '-Input') { $inp = $argsRest[$i + 1]; $i++ }
                if ($argsRest[$i] -eq '-Output') { $outp = $argsRest[$i + 1]; $i++ }
            }
            if (-not $inp) { $inp = $argsRest[1] }
            New-VswVlnk $inp $outp -CopyToVolume:($argsRest -contains '-CopyToVolume')
        } elseif ($sub -eq 'info') {
            Write-Host (ConvertTo-VswJsonText (Get-VswVlnkInfo $argsRest[1]))
        } else { Stop-Vsw ('unknown vlnk subcommand: {0}' -f $sub) }
    }
    'wim' {
        $sub = if ($argsRest.Count -gt 0) { $argsRest[0] } else { 'info' }
        if ($sub -eq 'info') { Get-VswWimInfo $argsRest[1] }
        elseif ($sub -eq 'mount') { Mount-VswWim $argsRest[1] ([int]$argsRest[2]) $argsRest[3] }
        elseif ($sub -eq 'unmount') { Dismount-VswWim $argsRest[1] -Discard:($argsRest -contains '-Discard') }
        elseif ($sub -eq 'driver') { Add-VswWimDriver $argsRest[1] $argsRest[2] -Recurse:($argsRest -contains '-Recurse') }
        else { Stop-Vsw ('unknown wim subcommand: {0}' -f $sub) }
    }
    'winpe' {
        $sub = if ($argsRest.Count -gt 0) { $argsRest[0] } else { 'help' }
        if ($sub -eq 'iso') { New-VswWinPeIso $argsRest[1] $argsRest[2] }
        elseif ($sub -eq 'autounattend') {
            New-VswAutounattend $argsRest[1] -BypassWin11Checks:($argsRest -contains '-BypassWin11Checks') -NoPassword:($argsRest -contains '-NoPassword')
        } else { Stop-Vsw 'usage: winpe iso WORKDIR OUT.iso | winpe autounattend OUT.xml' }
    }
    'secureboot' {
        $sub = if ($argsRest.Count -gt 0) { $argsRest[0] } else { 'status' }
        if ($sub -eq 'status') { Write-Host ('Secure Boot active: {0}' -f (Get-VswSecureBootStatus)) }
        elseif ($sub -eq 'policy') { Set-VswSecureBootPolicy $argsRest[1] }
        else { Stop-Vsw 'usage: secureboot status|policy 0|1|2' }
    }
    'qemu' {
        $sub = if ($argsRest.Count -gt 0) { $argsRest[0] } else { 'all' }
        if ($sub -eq 'list') { Get-VswProfiles | Write-Host }
        elseif ($sub -eq 'all') {
            if (-not (Invoke-VswQemuAll -OutDir $OutDir -Mock:$Mock -QemuBin $QemuBin)) { exit 1 }
        } else { Stop-Vsw 'usage: qemu list|all' }
    }
    'inventory' {
        $fmt = 'csv'
        for ($i = 0; $i -lt $argsRest.Count; $i++) { if ($argsRest[$i] -eq '-Format') { $fmt = $argsRest[$i + 1] } }
        Show-VswInventory $fmt
    }
    'gui' {
        $gui = Join-Path $PSScriptRoot 'ventoy-gui.ps1'
        $gargs = @('-File', $gui)
        if ($script:VSW_ROOT) { $gargs += @('-Root', $script:VSW_ROOT) }
        if ($Release -ne 'auto') { $gargs += @('-Release', $Release) }
        if ($script:VSW_CACHE) { $gargs += @('-Cache', $script:VSW_CACHE) }
        if ($script:VSW_DRYRUN) { $gargs += '-DryRun' }
        $isWin = if (Get-Variable IsWindows -ErrorAction SilentlyContinue) { [bool]$IsWindows } else { $true }
        if ($isWin) { & powershell.exe -STA -NoProfile -ExecutionPolicy Bypass @gargs }
        else { Stop-Vsw 'GUI requires Windows; use ventoy-suite.ps1 CLI' }
    }
    default { Show-VswUsage; Stop-Vsw ('unknown command: {0}' -f $cmd) }
}
