# ventoy-suite-win common helpers (PowerShell 5.1+)

$script:VSW_VERSION = '1.0.0'
$script:VSW_HOME = Split-Path -Parent $PSScriptRoot
$script:VSW_USERPROFILE = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
$script:VSW_PLATFORM = if (Get-Variable IsWindows -ErrorAction SilentlyContinue -Scope Global) {
    if ($IsWindows) { 'windows' } elseif ($IsLinux) { 'linux' } elseif ($IsMacOS) { 'macos' } else { 'other' }
} else { 'windows' }

function Get-VswPlatform { return $script:VSW_PLATFORM }
function Test-VswWindows { return ($script:VSW_PLATFORM -eq 'windows') }
function Test-VswLinux   { return ($script:VSW_PLATFORM -eq 'linux') }

$script:VSW_CONF = Join-Path $script:VSW_USERPROFILE '.config/ventoy-suite/config.json'
$script:VSW_CACHE = Join-Path $script:VSW_USERPROFILE '.cache/ventoy-suite'
$script:VSW_ROOT = ''
$script:VSW_RELEASE = 'auto'
$script:VSW_DRYRUN = $false
$script:VSW_YES = $false
$script:VSW_FORCE = $false
$script:VSW_VERBOSE = $false
$script:VSW_JSON = $false
$script:VSW_GITHUB_API = 'https://api.github.com'
$script:VSW_GITHUB_DOWNLOAD = 'https://github.com'

function Write-VswLog {
    param([string]$Level, [string]$Message)
    $line = 'vsw: {0}: {1}' -f $Level, $Message
    if ($Level -eq 'ERR') { Write-Host $line -ForegroundColor Red }
    elseif ($Level -eq 'OK') { Write-Host $line -ForegroundColor Green }
    elseif ($Level -eq 'WARN') { Write-Host $line -ForegroundColor Yellow }
    elseif ($Level -eq 'INFO') { Write-Host $line -ForegroundColor Cyan }
    else { Write-Host $line }
}

function Write-VswInfo  { param([string]$M) Write-VswLog INFO $M }
function Write-VswOk    { param([string]$M) Write-VswLog OK $M }
function Write-VswWarn  { param([string]$M) Write-VswLog WARN $M }
function Write-VswError { param([string]$M) Write-VswLog ERR $M }

function Stop-Vsw {
    param([string]$M)
    Write-VswError $M
    throw $M
}

function Invoke-VswExternal {
    param([string]$Description, [string]$Exe, [string[]]$Arguments)
    if ($script:VSW_DRYRUN) {
        $parts = @($Exe) + @($Arguments)
        Write-VswWarn ('dry-run: {0}' -f ($parts -join ' '))
        return 0
    }
    Write-VswInfo ('{0}: {1} {2}' -f $Description, $Exe, ($Arguments -join ' '))
    & $Exe @Arguments
    $rc = $LASTEXITCODE
    if ($null -ne $rc -and $rc -ne 0) {
        Stop-Vsw ('{0} failed (exit {1})' -f $Description, $rc)
    }
    return 0
}

function Confirm-Vsw {
    param([string]$Message)
    if ($script:VSW_YES) { return $true }
    if (-not [Console]::IsInputRedirected) {
        $ans = Read-Host ('confirm: {0} [y/N]' -f $Message)
        return ($ans -match '^(y|yes)$')
    }
    Stop-Vsw ('no console for confirmation; pass -Yes: {0}' -f $Message)
}

function Get-VswConfig {
    $defaults = [ordered]@{
        root = ''
        cache = ''
        release = 'auto'
        backup_count = 10
        github_api = 'https://api.github.com'
        github_download = 'https://github.com'
        theme_dir = '/ventoy/theme'
        persistence_dir = '/ventoy/persistence'
        auto_backup = $true
    }
    if (Test-Path -LiteralPath $script:VSW_CONF) {
        $saved = Get-Content -LiteralPath $script:VSW_CONF -Raw | ConvertFrom-Json
        foreach ($p in $saved.PSObject.Properties) {
            if ($defaults.Contains($p.Name)) { $defaults[$p.Name] = $p.Value }
        }
    }
    if ($env:VSW_CACHE) { $defaults.cache = $env:VSW_CACHE }
    if ($env:VSW_ROOT) { $defaults.root = $env:VSW_ROOT }
    if ($env:VSW_RELEASE) { $defaults.release = $env:VSW_RELEASE }
    if ($script:VSW_GITHUB_API) { $defaults.github_api = $script:VSW_GITHUB_API }
    if ($script:VSW_GITHUB_DOWNLOAD) { $defaults.github_download = $script:VSW_GITHUB_DOWNLOAD }
    return $defaults
}

function Set-VswConfigValue {
    param([string]$Key, [string]$Value)
    $cfg = Get-VswConfig
    if (-not $cfg.Contains($Key)) { Stop-Vsw ('unknown config key: {0}' -f $Key) }
    $cfg[$Key] = $Value
    $dir = Split-Path -Parent $script:VSW_CONF
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $cfg | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $script:VSW_CONF -Encoding UTF8
    Write-VswOk ('config: {0}={1}' -f $Key, $Value)
}

function Get-VswCache {
    if ($script:VSW_CACHE) { return $script:VSW_CACHE }
    $cfg = Get-VswConfig
    if ($cfg.cache) { return $cfg.cache }
    return Join-Path $script:VSW_USERPROFILE '.cache/ventoy-suite'
}

function Get-VswReleaseDir {
    return Join-Path (Get-VswCache) 'releases'
}

function Get-VswHomePath {
    param([string]$Sub)
    return [System.IO.Path]::Combine($script:VSW_HOME, $Sub)
}

function Get-VswHumanSize {
    param([long]$Bytes)
    if ($Bytes -lt 1KB) { return ('{0} B' -f $Bytes) }
    if ($Bytes -lt 1MB) { return ('{0:N1} KiB' -f ($Bytes / 1KB)) }
    if ($Bytes -lt 1GB) { return ('{0:N1} MiB' -f ($Bytes / 1MB)) }
    return ('{0:N2} GiB' -f ($Bytes / 1GB))
}

function Get-VswSha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Get-VswJsonObject {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return [ordered]@{} }
    $rawBytes = [System.IO.File]::ReadAllBytes($Path)
    if ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF) {
        Stop-Vsw 'UTF-8 BOM not supported by Ventoy'
    }
    $raw = [System.Text.Encoding]::UTF8.GetString($rawBytes)
    try {
        $obj = $raw | ConvertFrom-Json
    } catch {
        Stop-Vsw ('invalid JSON in {0}: {1}' -f $Path, $_.Exception.Message)
    }
    if ($obj -isnot [PSCustomObject]) { Stop-Vsw 'top-level JSON must be an object' }
    return $obj
}

function ConvertTo-VswHashtable {
    param($Object)
    if ($null -eq $Object) { return [ordered]@{} }
    if ($Object -is [System.Collections.IDictionary]) {
        $h = [ordered]@{}
        foreach ($k in $Object.Keys) {
            if ($Object[$k] -is [System.Array]) { $h[[string]$k] = @(ConvertTo-VswHashtable $Object[$k]) }
            else { $h[[string]$k] = ConvertTo-VswHashtable $Object[$k] }
        }
        return $h
    }
    if ($Object -is [PSCustomObject]) {
        $h = [ordered]@{}
        foreach ($p in $Object.PSObject.Properties) {
            if ($p.Value -is [System.Array]) { $h[$p.Name] = @(ConvertTo-VswHashtable $p.Value) }
            else { $h[$p.Name] = ConvertTo-VswHashtable $p.Value }
        }
        return $h
    }
    if ($Object -is [System.Array]) {
        $list = [System.Collections.Generic.List[object]]::new()
        foreach ($item in $Object) { $list.Add((ConvertTo-VswHashtable $item)) }
        return $list.ToArray()
    }
    return $Object
}

function ConvertTo-VswJsonText {
    param($Object)
    $ht = ConvertTo-VswHashtable $Object
    return ($ht | ConvertTo-Json -Depth 32)
}

function Get-VswTempFile {
    $path = Join-Path ([System.IO.Path]::GetTempPath()) ('vsw-{0}.tmp' -f [guid]::NewGuid().ToString('N'))
    return $path
}

function Save-VswDownload {
    param([string]$Url, [string]$OutFile, [int]$TimeoutSec = 600)
    if ($Url -like 'file://*') {
        $src = [System.Uri]::UnescapeDataString($Url.Substring(7))
        Copy-Item -LiteralPath $src -Destination $OutFile -Force
        return
    }
    Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing -TimeoutSec $TimeoutSec
}
