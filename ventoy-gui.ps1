<#
.SYNOPSIS
NOCTIS — WinForms GUI wrapper for ventoy-suite-win.
Run with: powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File ventoy-gui.ps1
#>
[CmdletBinding(PositionalBinding=$false)]
param(
    [string]$Root = '',
    [string]$Release = 'auto',
    [string]$Cache = '',
    [switch]$DryRun,
    [switch]$SelfTest
)

$ErrorActionPreference = 'Stop'
$vswHome = $PSScriptRoot
foreach ($lib in @('Common','Json','Volume','Release','Disk','Iso','Plugins','Pack','WinPe','Qemu','Report','GuiController')) {
    . (Join-Path $vswHome ('lib\{0}.ps1' -f $lib))
}
if ($Root) { $script:VSW_ROOT = $Root }
if ($Release) { $script:VSW_RELEASE = $Release }
if ($Cache) { $script:VSW_CACHE = $Cache }
if ($DryRun) { $script:VSW_DRYRUN = $true }

if ($SelfTest) {
    Write-Host ('ventoy-suite-win {0}' -f $script:VSW_VERSION)
    Write-Host ('actions: {0}' -f @(Get-VswGuiActions).Count)
    exit 0
}

$isWin = if (Get-Variable IsWindows -ErrorAction SilentlyContinue) { [bool]$IsWindows } else { $true }
if (-not $isWin) {
    Write-Host 'ventoy-gui.ps1 requires Windows with .NET WinForms.' -ForegroundColor Red
    Write-Host 'Use ventoy-suite.ps1 on this platform, or tests/gui-tests.ps1 for headless checks.'
    exit 1
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$dark = [System.Drawing.Color]::FromArgb(11, 13, 18)
$panel = [System.Drawing.Color]::FromArgb(18, 22, 30)
$fg = [System.Drawing.Color]::FromArgb(210, 220, 232)
$accent = [System.Drawing.Color]::FromArgb(126, 224, 210)

function Write-GuiLog {
    param([string]$Text)
    $line = ('[{0}] {1}' -f (Get-Date).ToString('HH:mm:ss'), $Text)
    $script:txtLog.AppendText($line + [Environment]::NewLine)
    $script:txtLog.ScrollToCaret()
}

function Invoke-Gui {
    param([string]$Title, [scriptblock]$Work)
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    $bar.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
    $statusLabel.Text = $Title
    [System.Windows.Forms.Application]::DoEvents()
    try {
        $res = & $Work
        if ($res -and $res.status) {
            Write-GuiLog ('{0}: {1} — {2}' -f $res.action, $res.status, $res.message)
            $statusLabel.Text = $res.message
        } else {
            Write-GuiLog ('{0}: done' -f $Title)
            $statusLabel.Text = $Title + ': done'
        }
    } catch {
        Write-GuiLog ('ERROR {0}: {1}' -f $Title, $_.Exception.Message)
        $statusLabel.Text = 'ERROR: ' + $_.Exception.Message
    } finally {
        $bar.Style = [System.Windows.Forms.ProgressBarStyle]::Continuous
        $bar.Value = 0
        $form.Cursor = [System.Windows.Forms.Cursors]::Default
    }
}

function Update-InstallPreview {
    try {
        $plan = Get-VswGuiInstallPlan -Device ([string]$cmbDisk.SelectedItem) `
            -Style ([string]$cmbStyle.SelectedItem) -SecureBoot ($chkSecure.Checked) `
            -ReserveMb ([int]$numReserve.Value) -FileSystem ([string]$cmbFs.SelectedItem)
        $lblPreview.Text = $plan.preview
    } catch {
        $lblPreview.Text = 'select a device to preview'
    }
}

function Refresh-GuiDisks {
    $cmbDisk.Items.Clear()
    foreach ($d in (Get-VswGuiDiskChoices)) {
        $cmbDisk.Items.Add($d.device + '  ' + $d.label)
    }
    if ($cmbDisk.Items.Count -gt 0) { $cmbDisk.SelectedIndex = 0 }
    Update-InstallPreview
}

function Refresh-GuiRoots {
    $cur = [string]$cmbRoot.SelectedItem
    $cmbRoot.Items.Clear()
    foreach ($r in (Get-VswGuiVolumeChoices)) { [void]$cmbRoot.Items.Add($r) }
    if ($cur -and $cmbRoot.Items.Contains($cur)) { $cmbRoot.SelectedItem = $cur }
    elseif ($cmbRoot.Items.Count -gt 0) { $cmbRoot.SelectedIndex = 0 }
}

function Refresh-GuiIsoList {
    $lvIso.Items.Clear()
    $root = [string]$cmbRoot.SelectedItem
    if ($root) { $script:VSW_ROOT = $root }
    if (-not (Test-Path -LiteralPath (Join-Path (Resolve-VswRoot) 'ventoy'))) { return }
    foreach ($f in (Get-VswImages)) {
        $r = Get-VswIsoInfo $f.FullName
        $item = New-Object System.Windows.Forms.ListViewItem((Get-VswRelPath $f.FullName))
        [void]$item.SubItems.Add($r.family)
        [void]$item.SubItems.Add($r.arch)
        [void]$item.SubItems.Add((Get-VswHumanSize ([long]$r.size)))
        [void]$lvIso.Items.Add($item)
    }
}

function Refresh-GuiAll {
    Refresh-GuiRoots
    Refresh-GuiDisks
    Refresh-GuiIsoList
    $statusLabel.Text = Get-VswGuiStatusText
    Write-GuiLog 'status refreshed'
}

$form = New-Object System.Windows.Forms.Form
$form.Text = 'NOCTIS — Ventoy Suite'
$form.Size = New-Object System.Drawing.Size(1020, 760)
$form.MinimumSize = New-Object System.Drawing.Size(900, 640)
$form.StartPosition = 'CenterScreen'
$form.BackColor = $dark
$form.ForeColor = $fg
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)

$menu = New-Object System.Windows.Forms.MenuStrip
$menu.BackColor = $panel
$menu.ForeColor = $fg
$fileMenu = New-Object System.Windows.Forms.ToolStripMenuItem('&File')
$exitItem = New-Object System.Windows.Forms.ToolStripMenuItem('E&xit')
$fileMenu.DropDownItems.Add($exitItem) | Out-Null
$toolsMenu = New-Object System.Windows.Forms.ToolStripMenuItem('&Tools')
$qemuItem = New-Object System.Windows.Forms.ToolStripMenuItem('Run QEMU &mock tests')
$plugsonItem = New-Object System.Windows.Forms.ToolStripMenuItem('Launch &VentoyPlugson')
$toolsMenu.DropDownItems.Add($qemuItem) | Out-Null
$toolsMenu.DropDownItems.Add($plugsonItem) | Out-Null
$helpMenu = New-Object System.Windows.Forms.ToolStripMenuItem('&Help')
$aboutItem = New-Object System.Windows.Forms.ToolStripMenuItem('&About')
$helpMenu.DropDownItems.Add($aboutItem) | Out-Null
[void]$menu.Items.Add($fileMenu)
[void]$menu.Items.Add($toolsMenu)
[void]$menu.Items.Add($helpMenu)
$form.MainMenuStrip = $menu
$form.Controls.Add($menu)

$root = New-Object System.Windows.Forms.TableLayoutPanel
$root.Dock = 'Fill'
$root.Padding = New-Object System.Windows.Forms.Padding(10, 32, 10, 10)
[void]$root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
[void]$root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
[void]$root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 42)))
[void]$root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
[void]$root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 25)))
[void]$root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
$form.Controls.Add($root)

function New-VswGroup {
    param([string]$Text)
    $gb = New-Object System.Windows.Forms.GroupBox
    $gb.Text = $Text
    $gb.ForeColor = $accent
    $gb.Dock = 'Fill'
    $gb.Padding = New-Object System.Windows.Forms.Padding(8)
    return $gb
}
function New-VswButton {
    param([string]$Text, [int]$Width = 115)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Width = $Width
    $b.Height = 28
    $b.FlatStyle = 'Flat'
    $b.BackColor = $panel
    $b.ForeColor = $fg
    $b.FlatAppearance.BorderColor = $accent
    return $b
}
function New-VswLabel {
    param([string]$Text, [int]$Width = 0)
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text
    $l.AutoSize = ($Width -eq 0)
    if ($Width -gt 0) { $l.Width = $Width }
    return $l
}

$gbTop = New-VswGroup 'Ventoy volume'
$flowTop = New-Object System.Windows.Forms.FlowLayoutPanel
$flowTop.Dock = 'Fill'
$flowTop.FlowDirection = 'LeftToRight'
$flowTop.AutoScroll = $true
[void]$flowTop.Controls.Add((New-VswLabel 'Root:'))
$cmbRoot = New-Object System.Windows.Forms.ComboBox
$cmbRoot.Width = 340
$cmbRoot.DropDownStyle = 'DropDown'
[void]$flowTop.Controls.Add($cmbRoot)
$btnBrowse = New-VswButton 'Browse...' 90
[void]$flowTop.Controls.Add($btnBrowse)
[void]$flowTop.Controls.Add((New-VswLabel 'Release:'))
$txtRelease = New-Object System.Windows.Forms.TextBox
$txtRelease.Width = 85
$txtRelease.Text = $script:VSW_RELEASE
[void]$flowTop.Controls.Add($txtRelease)
$btnRefresh = New-VswButton 'Refresh status' 120
[void]$flowTop.Controls.Add($btnRefresh)
$gbTop.Controls.Add($flowTop)
[void]$root.Controls.Add($gbTop, 0, 0)

$gbDev = New-VswGroup 'USB device (destructive operations require confirmation)'
$flowDev = New-Object System.Windows.Forms.FlowLayoutPanel
$flowDev.Dock = 'Fill'
$flowDev.FlowDirection = 'LeftToRight'
$flowDev.WrapContents = $true
$flowDev.AutoScroll = $true
[void]$flowDev.Controls.Add((New-VswLabel 'Disk:'))
$cmbDisk = New-Object System.Windows.Forms.ComboBox
$cmbDisk.Width = 210
$cmbDisk.DropDownStyle = 'DropDownList'
[void]$flowDev.Controls.Add($cmbDisk)
$btnDisks = New-VswButton 'Rescan' 80
[void]$flowDev.Controls.Add($btnDisks)
[void]$flowDev.Controls.Add((New-VswLabel 'Style:'))
$cmbStyle = New-Object System.Windows.Forms.ComboBox
$cmbStyle.Width = 70
$cmbStyle.Items.AddRange(@('mbr','gpt'))
$cmbStyle.SelectedItem = 'gpt'
$cmbStyle.DropDownStyle = 'DropDownList'
[void]$flowDev.Controls.Add($cmbStyle)
$chkSecure = New-Object System.Windows.Forms.CheckBox
$chkSecure.Text = 'Secure Boot'
$chkSecure.Checked = $true
$chkSecure.AutoSize = $true
[void]$flowDev.Controls.Add($chkSecure)
[void]$flowDev.Controls.Add((New-VswLabel 'Reserve MiB:'))
$numReserve = New-Object System.Windows.Forms.NumericUpDown
$numReserve.Width = 70
$numReserve.Maximum = 65536
$numReserve.Increment = 256
[void]$flowDev.Controls.Add($numReserve)
[void]$flowDev.Controls.Add((New-VswLabel 'FS:'))
$cmbFs = New-Object System.Windows.Forms.ComboBox
$cmbFs.Width = 85
$cmbFs.Items.AddRange(@('EXFAT','NTFS','FAT32'))
$cmbFs.SelectedItem = 'EXFAT'
$cmbFs.DropDownStyle = 'DropDownList'
[void]$flowDev.Controls.Add($cmbFs)
$btnInstall = New-VswButton 'Install Ventoy' 120
$btnUpdate = New-VswButton 'Update Ventoy' 120
[void]$flowDev.Controls.Add($btnInstall)
[void]$flowDev.Controls.Add($btnUpdate)
$lblPreview = New-VswLabel '' 900
[void]$flowDev.Controls.Add($lblPreview)
$gbDev.Controls.Add($flowDev)
[void]$root.Controls.Add($gbDev, 0, 1)

# Row 2: ISO library
$gbIso = New-VswGroup 'ISO library & plugins'
$flowIso = New-Object System.Windows.Forms.FlowLayoutPanel
$flowIso.Dock = 'Fill'
$flowIso.FlowDirection = 'TopDown'
$flowIso.AutoScroll = $true
$btnRow = New-Object System.Windows.Forms.FlowLayoutPanel
$btnRow.FlowDirection = 'LeftToRight'
$btnRow.AutoSize = $true
$btnScan = New-VswButton 'Scan' 80
$btnHash = New-VswButton 'Hash' 80
$btnVerify = New-VswButton 'Verify' 80
$btnDedupe = New-VswButton 'Dedupe' 85
$btnCatalog = New-VswButton 'Menu catalog' 110
$btnPack = New-VswButton 'Install boot pack' 135
foreach ($b in @($btnScan,$btnHash,$btnVerify,$btnDedupe,$btnCatalog,$btnPack)) { [void]$btnRow.Controls.Add($b) }
[void]$flowIso.Controls.Add($btnRow)
$lvIso = New-Object System.Windows.Forms.ListView
$lvIso.Dock = 'Fill'
$lvIso.View = 'Details'
$lvIso.FullRowSelect = $true
$lvIso.BackColor = $panel
$lvIso.ForeColor = $fg
$lvIso.Columns.Add('Image', 440) | Out-Null
$lvIso.Columns.Add('Family', 110) | Out-Null
$lvIso.Columns.Add('Arch', 100) | Out-Null
$lvIso.Columns.Add('Size', 100) | Out-Null
[void]$flowIso.Controls.Add($lvIso)
$gbIso.Controls.Add($flowIso)
[void]$root.Controls.Add($gbIso, 0, 2)

# Row 3: Windows tools
$gbTools = New-VswGroup 'Windows tools (Vlnk / WinPE / Secure Boot)'
$flowTools = New-Object System.Windows.Forms.FlowLayoutPanel
$flowTools.Dock = 'Fill'
$flowTools.FlowDirection = 'LeftToRight'
$flowTools.WrapContents = $true
$flowTools.AutoScroll = $true
[void]$flowTools.Controls.Add((New-VswLabel 'Vlnk input:'))
$txtVlnkIn = New-Object System.Windows.Forms.TextBox
$txtVlnkIn.Width = 230
[void]$flowTools.Controls.Add($txtVlnkIn)
$btnVlnk = New-VswButton 'Create Vlnk' 105
[void]$flowTools.Controls.Add($btnVlnk)
[void]$flowTools.Controls.Add((New-VswLabel 'autounattend.xml:'))
$txtUnattend = New-Object System.Windows.Forms.TextBox
$txtUnattend.Width = 200
[void]$flowTools.Controls.Add($txtUnattend)
$chkWin11 = New-Object System.Windows.Forms.CheckBox
$chkWin11.Text = 'Win11 bypass'
$chkWin11.AutoSize = $true
[void]$flowTools.Controls.Add($chkWin11)
$btnUnattend = New-VswButton 'Generate' 90
[void]$flowTools.Controls.Add($btnUnattend)
$btnQemu = New-VswButton 'QEMU mock' 100
$btnPlugson = New-VswButton 'Plugson' 90
[void]$flowTools.Controls.Add($btnQemu)
[void]$flowTools.Controls.Add($btnPlugson)
[void]$flowTools.Controls.Add((New-VswLabel 'SB policy:'))
$cmbPolicy = New-Object System.Windows.Forms.ComboBox
$cmbPolicy.Width = 55
$cmbPolicy.Items.AddRange(@('0','1','2'))
$cmbPolicy.SelectedItem = '1'
$cmbPolicy.DropDownStyle = 'DropDownList'
[void]$flowTools.Controls.Add($cmbPolicy)
$btnPolicy = New-VswButton 'Set policy' 90
[void]$flowTools.Controls.Add($btnPolicy)
$gbTools.Controls.Add($flowTools)
[void]$root.Controls.Add($gbTools, 0, 3)

# Row 4: log
$gbLog = New-VswGroup 'Activity log'
$txtLog = New-Object System.Windows.Forms.RichTextBox
$txtLog.Dock = 'Fill'
$txtLog.ReadOnly = $true
$txtLog.BackColor = [System.Drawing.Color]::FromArgb(8, 10, 14)
$txtLog.ForeColor = $fg
$txtLog.ScrollBars = 'Vertical'
$gbLog.Controls.Add($txtLog)
[void]$root.Controls.Add($gbLog, 0, 4)

# Row 5: status + progress
$bottom = New-Object System.Windows.Forms.FlowLayoutPanel
$bottom.Dock = 'Fill'
$bottom.FlowDirection = 'LeftToRight'
$statusLabel = New-VswLabel 'ready' 740
$bar = New-Object System.Windows.Forms.ProgressBar
$bar.Width = 180
$bar.Height = 18
[void]$bottom.Controls.Add($statusLabel)
[void]$bottom.Controls.Add($bar)
[void]$root.Controls.Add($bottom, 0, 5)

# Event handlers
$exitItem.Add_Click({ $form.Close() })
$aboutItem.Add_Click({
    [System.Windows.Forms.MessageBox]::Show(
        'NOCTIS Ventoy Suite GUI ' + $script:VSW_VERSION + "`nVentoy2Disk VTOYCLI + WinPE/Vlnk tooling",
        'About', 'OK', 'Information')
})
$btnRefresh.Add_Click({ Invoke-Gui 'Refresh' { Refresh-GuiAll } })
$btnBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Select mounted Ventoy data partition'
    if ($dlg.ShowDialog() -eq 'OK') {
        $script:VSW_ROOT = $dlg.SelectedPath
        if (-not $cmbRoot.Items.Contains($dlg.SelectedPath)) { [void]$cmbRoot.Items.Add($dlg.SelectedPath) }
        $cmbRoot.SelectedItem = $dlg.SelectedPath
        Invoke-Gui 'Refresh' { Refresh-GuiIsoList; $statusLabel.Text = Get-VswGuiStatusText }
    }
})
$cmbRoot.Add_SelectedIndexChanged({ if ($cmbRoot.SelectedItem) { $script:VSW_ROOT = [string]$cmbRoot.SelectedItem } })
$btnDisks.Add_Click({ Invoke-Gui 'Rescan disks' { Refresh-GuiDisks } })
$cmbDisk.Add_SelectedIndexChanged({ Update-InstallPreview })
$cmbStyle.Add_SelectedIndexChanged({ Update-InstallPreview })
$chkSecure.Add_CheckedChanged({ Update-InstallPreview })
$numReserve.Add_ValueChanged({ Update-InstallPreview })
$cmbFs.Add_SelectedIndexChanged({ Update-InstallPreview })
$txtRelease.Add_Leave({ $script:VSW_RELEASE = $txtRelease.Text; Update-InstallPreview })

$btnInstall.Add_Click({
    $sel = [string]$cmbDisk.SelectedItem
    if (-not $sel) { [System.Windows.Forms.MessageBox]::Show('Select a physical disk first.', 'Ventoy Suite'); return }
    $dev = ($sel -split '\s+')[0]
    $ans = [System.Windows.Forms.MessageBox]::Show(
        "Install Ventoy to $dev ?`n`nALL DATA ON THIS DEVICE WILL BE LOST.", 'Confirm install',
        'YesNo', 'Warning', 'Button2')
    if ($ans -ne 'Yes') { return }
    Invoke-Gui 'Install' {
        Invoke-VswGuiAction 'install' @{
            device = $dev; style = [string]$cmbStyle.SelectedItem
            secure_boot = $chkSecure.Checked; reserve_mb = [int]$numReserve.Value
            filesystem = [string]$cmbFs.SelectedItem
        }
        Refresh-GuiIsoList
    }
})
$btnUpdate.Add_Click({
    $sel = [string]$cmbDisk.SelectedItem
    if (-not $sel) { return }
    $dev = ($sel -split '\s+')[0]
    if ([System.Windows.Forms.MessageBox]::Show("Update Ventoy boot files on $dev ?", 'Confirm update', 'YesNo', 'Question') -ne 'Yes') { return }
    Invoke-Gui 'Update' { Invoke-VswGuiAction 'update' @{ device = $dev } }
})

$btnScan.Add_Click({ Invoke-Gui 'Scan' { Refresh-GuiIsoList; Invoke-VswGuiAction 'status' } })
$btnHash.Add_Click({ Invoke-Gui 'Hash' { Invoke-VswGuiAction 'iso_hash' } })
$btnVerify.Add_Click({ Invoke-Gui 'Verify' { Invoke-VswGuiAction 'iso_verify' } })
$btnDedupe.Add_Click({
    if ([System.Windows.Forms.MessageBox]::Show('Remove duplicate images (keep shortest path)?', 'Dedupe', 'YesNo', 'Question') -ne 'Yes') { return }
    Invoke-Gui 'Dedupe' { Invoke-VswIsoDedupe -Delete | Out-Null; Refresh-GuiIsoList }
})
$btnCatalog.Add_Click({ Invoke-Gui 'Catalog' { Invoke-VswGuiAction 'iso_catalog'; Refresh-GuiIsoList } })
$btnPack.Add_Click({ Invoke-Gui 'Boot pack' { Invoke-VswGuiAction 'pack' } })
$btnVlnk.Add_Click({
    if (-not $txtVlnkIn.Text) { [System.Windows.Forms.MessageBox]::Show('Choose a source image first.', 'Vlnk'); return }
    Invoke-Gui 'Vlnk' { Invoke-VswGuiAction 'vlnk' @{ input = $txtVlnkIn.Text; output = '' } }
})
$btnUnattend.Add_Click({
    if (-not $txtUnattend.Text) { [System.Windows.Forms.MessageBox]::Show('Choose an output XML path first.', 'autounattend'); return }
    Invoke-Gui 'autounattend' { Invoke-VswGuiAction 'autounattend' @{ output = $txtUnattend.Text; bypass_win11 = $chkWin11.Checked } }
})
$btnQemu.Add_Click({ Invoke-Gui 'QEMU mock' { Invoke-VswGuiAction 'qemu' } })
$btnPlugson.Add_Click({ Invoke-Gui 'Plugson' { Invoke-VswGuiAction 'plugson' @{} } })
$btnPolicy.Add_Click({ Invoke-Gui 'Secure Boot policy' { Set-VswSecureBootPolicy ([string]$cmbPolicy.SelectedItem) } })
$qemuItem.Add_Click({ Invoke-Gui 'QEMU mock' { Invoke-VswGuiAction 'qemu' } })
$plugsonItem.Add_Click({ Invoke-Gui 'Plugson' { Invoke-VswGuiAction 'plugson' @{} } })

$form.Shown.Add({ Refresh-GuiAll })
[void][System.Windows.Forms.Application]::Run($form)
