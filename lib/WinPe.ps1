# Windows-specific Ventoy features: Vlnk, WinPE/WIM (DISM), autounattend, Secure Boot

$script:VSW_VLNK_SUFFIXES = @('.vlnk.iso','.vlnk.wim','.vlnk.img','.vlnk.vhd','.vlnk.vhdx','.vlnk.efi','.vlnk.vtoy','.vlnk.dat')

function Test-VswVlnkName {
    param([string]$Name)
    foreach ($s in $script:VSW_VLNK_SUFFIXES) {
        if ($Name.EndsWith($s)) { return $true }
    }
    return $false
}

function New-VswVlnk {
    param(
        [Parameter(Mandatory=$true)][string]$InputImage,
        [string]$Output = '',
        [string]$Version = '',
        [switch]$CopyToVolume
    )
    if (-not (Test-Path -LiteralPath $InputImage)) { Stop-Vsw ('image not found: {0}' -f $InputImage) }
    $src = (Resolve-Path -LiteralPath $InputImage).Path
    $ext = [System.IO.Path]::GetExtension($src).ToLowerInvariant()
    if (-not $Output) {
        $Output = ('{0}.vlnk{1}' -f [System.IO.Path]::GetFileNameWithoutExtension($src), $ext)
    }
    if (-not (Test-VswVlnkName $Output)) {
        Stop-Vsw ('invalid vlnk suffix: {0} (must end in lower-case .vlnk.<image-ext>)' -f $Output)
    }
    $v = Resolve-VswVersion $Version
    $dir = Get-VswReleaseFetch $v
    if (Test-VswWindows) {
        $exe = Join-Path $dir 'VentoyVlnk.exe'
        Invoke-VswExternal 'VentoyVlnk' $exe @('-i', $src, '-o', $Output)
    } else {
        $exe = Join-Path $dir 'VentoyVlnk.sh'
        $work = Join-Path ([System.IO.Path]::GetTempPath()) ('vsw-vlnk-{0}' -f [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $work -Force | Out-Null
        try {
            Push-Location $work
            try { Invoke-VswExternal 'VentoyVlnk.sh' 'bash' @($exe, '-c', $src) } finally { Pop-Location }
            $gen = Get-ChildItem -LiteralPath $work -File | Where-Object { Test-VswVlnkName $_.Name } | Select-Object -First 1
            if (-not $gen) { Stop-Vsw ('VentoyVlnk.sh did not produce a .vlnk file in {0}' -f $work) }
            if (-not $script:VSW_DRYRUN) { Move-Item -LiteralPath $gen.FullName -Destination $Output -Force }
        } finally {
            Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    if (-not $script:VSW_DRYRUN) {
        if (-not (Test-Path -LiteralPath $Output)) { Stop-Vsw ('vlnk not created: {0}' -f $Output) }
        Write-VswOk ('created {0}' -f $Output)
    }
    if ($CopyToVolume) {
        $root = Resolve-VswRoot
        $dst = Join-Path $root (Split-Path -Leaf $Output)
        if (-not $script:VSW_DRYRUN) { Copy-Item -LiteralPath $Output -Destination $dst -Force }
        Write-VswOk ('copied to {0}' -f $dst)
    }
}

function Get-VswVlnkInfo {
    param([Parameter(Mandatory=$true)][string]$Vlnk)
    if (-not (Test-Path -LiteralPath $Vlnk)) { Stop-Vsw ('vlnk not found: {0}' -f $Vlnk) }
    if (-not (Test-VswVlnkName $Vlnk)) { Stop-Vsw ('not a vlnk file: {0}' -f $Vlnk) }
    $bytes = [System.IO.File]::ReadAllBytes($Vlnk)
    $utf16 = [System.Text.Encoding]::Unicode.GetString($bytes)
    $ascii = [System.Text.Encoding]::ASCII.GetString($bytes)
    $match = [regex]::Match($utf16, '[A-Za-z]:\\[^\x00\r\n]{2,260}')
    if (-not $match.Success) { $match = [regex]::Match($ascii, '[A-Za-z]:\\[^\x00\r\n]{2,260}') }
    $target = if ($match.Success) { $match.Value } else { '' }
    return [PSCustomObject]@{
        vlnk = $Vlnk
        target = $target
        target_exists = if ($target) { Test-Path -LiteralPath $target } else { $false }
        size = [long]$bytes.Length
    }
}

function Get-VswDismPath {
    if (-not (Test-VswWindows)) { return '' }
    $candidates = @(
        'C:/Windows/System32/dism.exe',
        (Join-Path $env:WINDIR 'System32/dism.exe')
    )
    if ($env:VSW_DISM) { return $env:VSW_DISM }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    return 'dism.exe'
}

function Get-VswWimInfo {
    param([Parameter(Mandatory=$true)][string]$WimFile)
    if (-not (Test-VswWindows)) { Stop-Vsw "DISM WIM tooling requires Windows" }
    if (-not (Test-Path -LiteralPath $WimFile)) { Stop-Vsw ('WIM not found: {0}' -f $WimFile) }
    $dism = Get-VswDismPath
    Invoke-VswExternal 'DISM Get-WimInfo' $dism @('/Get-WimInfo', ('/WimFile:{0}' -f $WimFile))
}

function Mount-VswWim {
    param([Parameter(Mandatory=$true)][string]$WimFile, [int]$Index = 1, [Parameter(Mandatory=$true)][string]$MountDir)
    if (-not (Test-VswWindows)) { Stop-Vsw "DISM WIM tooling requires Windows" }
    if (-not (Test-Path -LiteralPath $MountDir)) { New-Item -ItemType Directory -Path $MountDir -Force | Out-Null }
    Invoke-VswExternal 'DISM Mount-Wim' (Get-VswDismPath) @(
        '/Mount-Wim', ('/WimFile:{0}' -f $WimFile), ('/Index:{0}' -f $Index), ('/MountDir:{0}' -f $MountDir)
    )
}

function Dismount-VswWim {
    param([Parameter(Mandatory=$true)][string]$MountDir, [switch]$Discard)
    if (-not (Test-VswWindows)) { Stop-Vsw "DISM WIM tooling requires Windows" }
    $args = @('/Unmount-Wim', ('/MountDir:{0}' -f $MountDir))
    $args += if ($Discard) { '/Discard' } else { '/Commit' }
    Invoke-VswExternal 'DISM Unmount-Wim' (Get-VswDismPath) $args
}

function Add-VswWimDriver {
    param([Parameter(Mandatory=$true)][string]$MountDir, [Parameter(Mandatory=$true)][string]$DriverPath, [switch]$Recurse)
    if (-not (Test-VswWindows)) { Stop-Vsw "DISM WIM tooling requires Windows" }
    $args = @('/Add-Driver', ('/Image:{0}' -f $MountDir), ('/Driver:{0}' -f $DriverPath))
    if ($Recurse) { $args += '/Recurse' }
    Invoke-VswExternal 'DISM Add-Driver' (Get-VswDismPath) $args
}

function New-VswWinPeIso {
    if (-not (Test-VswWindows)) { Stop-Vsw "WinPE ISO creation requires Windows ADK" }
    param(
        [Parameter(Mandatory=$true)][string]$WorkDir,
        [Parameter(Mandatory=$true)][string]$OutputIso,
        [string]$Arch = 'amd64'
    )
    # Requires Windows ADK Deployment Tools (copype.cmd and makewinpemedia.cmd).
    $copype = 'C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit\Windows Preinstallation Environment\copype.cmd'
    $makepe = 'C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit\Windows Preinstallation Environment\makewinpemedia.cmd'
    if (-not (Test-Path -LiteralPath $copype)) { Stop-Vsw ('Windows ADK copype.cmd not found: {0}' -f $copype) }
    if (-not (Test-Path -LiteralPath $makepe)) { Stop-Vsw ('Windows ADK makewinpemedia.cmd not found: {0}' -f $makepe) }
    if (-not (Test-Path -LiteralPath $WorkDir)) { New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null }
    Invoke-VswExternal 'copype' 'cmd.exe' @('/c', $copype, $Arch, $WorkDir)
    Invoke-VswExternal 'makewinpemedia /ISO' 'cmd.exe' @('/c', $makepe, '/ISO', $WorkDir, $OutputIso)
    Write-VswOk ('WinPE ISO: {0}' -f $OutputIso)
}

function New-VswAutounattend {
    param(
        [Parameter(Mandatory=$true)][string]$Output,
        [string]$UserName = 'ventoy',
        [string]$ComputerName = 'ventoy-host',
        [string]$Locale = 'en-US',
        [string]$TimeZone = 'UTC',
        [switch]$BypassWin11Checks,
        [switch]$NoPassword
    )
    $esc = { param([string]$s) [System.Security.SecurityElement]::Escape($s) }
    $user = & $esc $UserName
    $comp = & $esc $ComputerName
    $loc = & $esc $Locale
    $tz = & $esc $TimeZone
    $passwordXml = if ($NoPassword) {
        '<Password><Value></Value><PlainText>true</PlainText></Password>'
    } else {
        '<Password><Value>CHANGE_ME</Value><PlainText>true</PlainText></Password>'
    }
    $bypassXml = ''
    if ($BypassWin11Checks) {
        $bypassXml = @'
      <RunSynchronous>
        <RunSynchronousCommand wcm:action="add"><Order>1</Order><Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassTPMCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add"><Order>2</Order><Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassSecureBootCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add"><Order>3</Order><Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassRAMCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
      </RunSynchronous>
'@
    }
    $xml = @"
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
  <settings pass="windowsPE">
    <component name="Microsoft-Windows-International-Core-WinPE" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <SetupUILanguage><UILanguage>$loc</UILanguage></SetupUILanguage>
      <InputLocale>$loc</InputLocale><SystemLocale>$loc</SystemLocale>
      <UILanguage>$loc</UILanguage><UserLocale>$loc</UserLocale>
    </component>
    <component name="Microsoft-Windows-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <DiskConfiguration>
        <Disk wcm:action="add">
          <DiskID>0</DiskID><WillWipeDisk>true</WillWipeDisk>
          <CreatePartitions>
            <CreatePartition wcm:action="add"><Order>1</Order><Type>EFI</Type><Size>300</Size></CreatePartition>
            <CreatePartition wcm:action="add"><Order>2</Order><Type>MSR</Type><Size>128</Size></CreatePartition>
            <CreatePartition wcm:action="add"><Order>3</Order><Type>Primary</Type><Extend>true</Extend></CreatePartition>
          </CreatePartitions>
          <ModifyPartitions>
            <ModifyPartition wcm:action="add"><Order>1</Order><PartitionID>1</PartitionID><Format>FAT32</Format><Label>System</Label></ModifyPartition>
            <ModifyPartition wcm:action="add"><Order>2</Order><PartitionID>3</PartitionID><Format>NTFS</Format><Label>Windows</Label><Letter>C</Letter></ModifyPartition>
          </ModifyPartitions>
        </Disk>
      </DiskConfiguration>
      <ImageInstall><OSImage><InstallFrom><MetaData wcm:action="add"><Key>/IMAGE/INDEX</Key><Value>1</Value></MetaData></InstallFrom><InstallTo><DiskID>0</DiskID><PartitionID>3</PartitionID></InstallTo></OSImage></ImageInstall>
      <UserData><ProductKey><WillShowUI>OnError</WillShowUI></ProductKey><AcceptEula>true</AcceptEula></UserData>
$bypassXml
    </component>
  </settings>
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <ComputerName>$comp</ComputerName><TimeZone>$tz</TimeZone>
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <OOBE><HideEULAPage>true</HideEULAPage><HideLocalAccountScreen>true</HideLocalAccountScreen><HideOnlineAccountScreens>true</HideOnlineAccountScreens><ProtectYourPC>3</ProtectYourPC></OOBE>
      <UserAccounts><LocalAccounts><LocalAccount wcm:action="add"><Name>$user</Name><Group>Administrators</Group>$passwordXml</LocalAccount></LocalAccounts></UserAccounts>
    </component>
  </settings>
</unattend>
"@
    [System.IO.File]::WriteAllText($Output, $xml, (New-Object System.Text.UTF8Encoding($false)))
    Write-VswOk ('autounattend.xml: {0}' -f $Output)
}

function Get-VswSecureBootStatus {
    if (Test-VswWindows) {
        if (Get-Command Confirm-SecureBootUEFI -ErrorAction SilentlyContinue) {
            try { return [bool](Confirm-SecureBootUEFI) } catch { return $false }
        }
        return $false
    }
    if (Test-VswLinux) {
        if (-not (Test-Path -LiteralPath '/sys/firmware/efi')) { return $false }
        if (Get-Command efivar -ErrorAction SilentlyContinue) {
            efivar -n 8be4df61-93ca-11d2-aa0d-00e098032b8c-SecureBoot 2>$null | Select-String -Pattern '\x01' -Quiet
            return [bool]$?
        }
        return $true
    }
    return $false
}

function Set-VswSecureBootPolicy {
    param([ValidateSet('0','1','2')][string]$Policy)
    Set-VswControlValue 'VTOY_SECURE_BOOT_POLICY' $Policy
    Write-VswInfo ('Secure Boot active on host: {0}' -f (Get-VswSecureBootStatus))
}
