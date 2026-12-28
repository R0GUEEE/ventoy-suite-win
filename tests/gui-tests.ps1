# Headless tests for the WinForms GUI controller and form structure (PowerShell 5.1+)
$ErrorActionPreference = 'Stop'
$vswHome = Split-Path -Parent $PSScriptRoot
foreach ($lib in @('Common','Json','Volume','Release','Disk','Iso','Plugins','Pack','WinPe','Qemu','Report','GuiController')) {
    . (Join-Path $vswHome ('lib\{0}.ps1' -f $lib))
}
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('vsw-gui-{0}' -f [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$script:VSW_CONF = Join-Path $tmp 'config.json'
$script:VSW_CACHE = Join-Path $tmp 'cache'
$script:VSW_ROOT = Join-Path $tmp 'volume'
$script:VSW_YES = $true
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

try {
    # Syntax/AST checks for every PowerShell file
    $parseFiles = @(Get-ChildItem -LiteralPath $vswHome -Recurse -Filter '*.ps1')
    $bad = @()
    foreach ($f in $parseFiles) {
        $tokens = $null; $errs = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errs)
        if ($errs.Count -gt 0) { $bad += $f.Name }
    }
    Assert-True ('all {0} PowerShell files parse clean' -f $parseFiles.Count) ($bad.Count -eq 0)

    $actions = @(Get-VswGuiActions)
    Assert-Eq 'action catalogue size' 11 $actions.Count
    Assert-Eq 'unique action ids' 11 (@($actions.id | Select-Object -Unique).Count)

    $plan = Get-VswGuiInstallPlan -Device 'E:' -Style 'gpt' -SecureBoot $true -ReserveMb 1024 -FileSystem 'EXFAT'
    Assert-True 'install plan GPT flags' ($plan.preview.Contains('/Drive:E: /GPT /R:1024 /FS:EXFAT'))
    Assert-True 'install plan secure default' (-not $plan.preview.Contains('/NOSB'))
    $mbr = Get-VswGuiInstallPlan -Device '/PhyDrive:2' -Style 'mbr' -SecureBoot $false -Command '/U'
    Assert-True 'install plan MBR no-secure update' ($mbr.preview.Contains('VTOYCLI /U /PhyDrive:2 /NOSB'))
    try { Get-VswGuiInstallPlan -Device '' | Out-Null; Assert-True 'install plan rejects empty device' $false }
    catch { Assert-True 'install plan rejects empty device' $true }

    Assert-True 'disk choices returns array' (@(Get-VswGuiDiskChoices) -is [System.Array])
    Assert-True 'volume choices returns array' (@(Get-VswGuiVolumeChoices) -is [System.Array])

    # Fixture volume for action dispatch
    New-Item -ItemType Directory -Path (Join-Path $script:VSW_ROOT 'ventoy') -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $vswHome 'data/ventoy.json') -Destination (Join-Path $script:VSW_ROOT 'ventoy/ventoy.json')
    $status = Invoke-VswGuiAction 'status'
    Assert-Eq 'status action OK' 'OK' $status.status
    Assert-True 'status text contains version' ($status.message.Contains('ventoy-suite-win 1.0.0'))

    $script:VSW_DRYRUN = $true
    $script:VSW_RELEASE = '1.1.19'
    $install = Invoke-VswGuiAction 'install' @{ device = 'E:'; style = 'gpt'; secure_boot = $true; reserve_mb = 0; filesystem = 'EXFAT' }
    Assert-Eq 'dry-run install OK' 'OK' $install.status
    Assert-True 'dry-run install preview' ($install.message.Contains('VTOYCLI /I /Drive:E: /GPT'))
    $unknown = Invoke-VswGuiAction 'bogus'
    Assert-Eq 'unknown action ERROR' 'ERROR' $unknown.status
    $script:VSW_DRYRUN = $false

    $self = & pwsh -NoProfile -File (Join-Path $vswHome 'ventoy-gui.ps1') -SelfTest
    Assert-True 'GUI SelfTest runs' (($self -join "`n").Contains('actions: 11'))

    $guiSrc = Get-Content -LiteralPath (Join-Path $vswHome 'ventoy-gui.ps1') -Raw
    Assert-True 'form loads WinForms' ($guiSrc.Contains('Add-Type -AssemblyName System.Windows.Forms'))
    Assert-True 'install confirmation dialog' ($guiSrc.Contains('MessageBox]::Show') -and $guiSrc.Contains('Confirm install'))
    Assert-True 'install and update buttons wired' ($guiSrc.Contains('$btnInstall.Add_Click') -and $guiSrc.Contains('$btnUpdate.Add_Click'))
    Assert-True 'ISO/pack/QEMU buttons wired' ($guiSrc.Contains('$btnCatalog.Add_Click') -and $guiSrc.Contains('$btnPack.Add_Click') -and $guiSrc.Contains('$btnQemu.Add_Click'))
    $cmdSrc = Get-Content -LiteralPath (Join-Path $vswHome 'ventoy-gui.cmd') -Raw
    Assert-True 'cmd launcher uses STA' ($cmdSrc.Contains('-STA'))

    Write-Host ("`n{0} passed, {1} failed" -f $PASS, $FAIL)
    if ($FAIL -gt 0) { exit 1 }
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
