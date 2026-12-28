# Disk enumeration and Ventoy installer wrappers (PowerShell, Windows + Linux)

function Get-VswBaseDevice {
    param([string]$Device)
    $b = Split-Path -Leaf $Device
    return ($b -replace '(p[0-9]+|[0-9]+)$', '')
}

function Get-VswMountsForDevice {
    param([string]$Device)
    $base = Get-VswBaseDevice $Device
    if (-not (Test-Path -LiteralPath '/proc/mounts')) { return @() }
    return @(Get-Content -LiteralPath '/proc/mounts' | Where-Object {
        $_ -match ('^/dev/' + [regex]::Escape($base) + '(p[0-9]+|[0-9]+)?\s')
    } | ForEach-Object { ($_ -split '\s')[1] })
}

function Get-VswDisks {
    if (Test-VswWindows) {
        if (-not (Get-Command Get-Disk -ErrorAction SilentlyContinue)) { return @() }
        return @(Get-Disk | Sort-Object Number | ForEach-Object {
            [PSCustomObject]@{
                Number = $_.Number
                Device = ('/PhyDrive:{0}' -f $_.Number)
                FriendlyName = $_.FriendlyName
                Size = $_.Size
                SizeText = Get-VswHumanSize ([long]$_.Size)
                BusType = [string]$_.BusType
                PartitionStyle = [string]$_.PartitionStyle
                IsSystem = [bool]$_.IsSystem
                IsBoot = [bool]$_.IsBoot
            }
        })
    }
    if (-not (Test-Path -LiteralPath '/sys/block')) {
        Write-VswWarn 'no /sys/block on this platform'
        return @()
    }
    $idx = 0
    $out = @()
    foreach ($dir in (Get-ChildItem -LiteralPath '/sys/block' -Directory | Sort-Object Name)) {
        if ($dir.Name -match '^(loop|ram|dm-|zram)') { continue }
        $dev = '/dev/' + $dir.Name
        if (-not (Test-Path -LiteralPath $dev)) { continue }
        $sectors = 0
        $sizePath = Join-Path $dir.FullName 'size'
        if (Test-Path -LiteralPath $sizePath) { $sectors = [long](Get-Content -LiteralPath $sizePath -Raw).Trim() }
        $remPath = Join-Path $dir.FullName 'removable'
        $removable = if (Test-Path -LiteralPath $remPath) { ((Get-Content -LiteralPath $remPath -Raw).Trim() -eq '1') } else { $false }
        $modelPath = Join-Path $dir.FullName 'device/model'
        $model = if (Test-Path -LiteralPath $modelPath) { (Get-Content -LiteralPath $modelPath -Raw).Trim() } else { $dir.Name }
        $mounts = @(Get-VswMountsForDevice $dev)
        $isSys = @($mounts | Where-Object { $_ -in @('/','/boot','/boot/efi','/usr','/var','/home') }).Count -gt 0
        $out += [PSCustomObject]@{
            Number = $idx++
            Device = $dev
            FriendlyName = $model
            Size = $sectors * 512
            SizeText = Get-VswHumanSize ($sectors * 512)
            BusType = if ($removable) { 'USB/Removable' } else { 'Fixed' }
            PartitionStyle = '-'
            IsSystem = $isSys
            IsBoot = $isSys
            Mounts = ($mounts -join ',')
        }
    }
    return $out
}

function ConvertTo-VswDiskTarget {
    param([string]$Target)
    $t = $Target.Trim()
    if (Test-VswWindows) {
        if ($t -match '^/?Drive:([A-Za-z]):?$') { return ('/Drive:{0}:' -f $Matches[1].ToUpperInvariant()) }
        if ($t -match '^/?PhyDrive:(\d+)$') { return ('/PhyDrive:{0}' -f $Matches[1]) }
        if ($t -match '^[A-Za-z]:$') { return ('/Drive:{0}:' -f [char]::ToUpperInvariant($t[0])) }
        if ($t -match '^\d+$') { return ('/PhyDrive:{0}' -f $t) }
    } else {
        if ($t -match '^/dev/[A-Za-z0-9._-]+$') { return $t }
        if ($t -match '^[A-Za-z0-9._-]+$') { return ('/dev/' + $t) }
    }
    Stop-Vsw ('invalid disk target: {0}' -f $Target)
}

function Test-VswDiskSafety {
    param([string]$DiskTarget)
    if ($script:VSW_FORCE) { return $true }
    if (Test-VswWindows) {
        if (-not (Get-Command Get-Disk -ErrorAction SilentlyContinue)) { return $true }
        if ($DiskTarget -match '^/PhyDrive:(\d+)$') {
            $d = Get-Disk -Number ([int]$Matches[1]) -ErrorAction SilentlyContinue
            if ($d -and ($d.IsSystem -or $d.IsBoot)) {
                Stop-Vsw ('disk {0} is a system/boot disk; refusing without -Force' -f $d.Number)
            }
        } elseif ($DiskTarget -match '^/Drive:([A-Za-z]):$') {
            foreach ($p in (Get-Partition -DriveLetter $Matches[1] -ErrorAction SilentlyContinue)) {
                if ($p.IsSystem -or $p.IsBoot) {
                    Stop-Vsw ('drive {0}: hosts system partitions; refusing without -Force' -f $Matches[1])
                }
            }
        }
    } else {
        $mounts = @(Get-VswMountsForDevice $DiskTarget)
        if ($mounts.Count -gt 0) {
            Stop-Vsw ('device {0} has mounted partitions ({1}); unmount first or use -Force' -f $DiskTarget, ($mounts -join ', '))
        }
        $rem = Join-Path '/sys/block' ((Get-VswBaseDevice $DiskTarget) + '/removable')
        if (Test-Path -LiteralPath $rem) {
            if (((Get-Content -LiteralPath $rem -Raw).Trim() -ne '1') -and -not (Test-Path -LiteralPath '/dev/mapper')) {
                Write-VswWarn ('device {0} is not marked removable' -f $DiskTarget)
            }
        }
    }
    return $true
}

function Invoke-VswDiskOp {
    param(
        [ValidateSet('/I','/U')][string]$Command,
        [string]$Target,
        [string]$Version,
        [switch]$Gpt,
        [switch]$NoSecureBoot,
        [int]$ReserveMb = 0,
        [string]$FileSystem = '',
        [switch]$NonDestructive
    )
    $v = Resolve-VswVersion $Version
    $dir = Get-VswReleaseFetch $v
    $disk = ConvertTo-VswDiskTarget $Target
    Test-VswDiskSafety $disk | Out-Null

    if (Test-VswWindows) {
        $exe = Join-Path $dir 'Ventoy2Disk.exe'
        $doneFile = Join-Path $dir 'cli_done.txt'
        if (Test-Path -LiteralPath $doneFile) { Remove-Item -LiteralPath $doneFile -Force }
        $args = @('VTOYCLI', $Command, $disk)
        if ($Gpt) { $args += '/GPT' }
        if ($NoSecureBoot) { $args += '/NOSB' }
        if ($script:VSW_FORCE) { $args += '/NOUSBCheck' }
        if ($ReserveMb -gt 0) { $args += ('/R:{0}' -f $ReserveMb) }
        if ($FileSystem) { $args += ('/FS:{0}' -f $FileSystem) }
        if ($NonDestructive) { $args += '/NonDest' }
        Invoke-VswExternal ('Ventoy {0} {1}' -f $v, $Command) $exe $args | Out-Null
        if ($script:VSW_DRYRUN) { return 0 }
        $deadline = (Get-Date).AddMinutes(10)
        while (-not (Test-Path -LiteralPath $doneFile)) {
            if ((Get-Date) -gt $deadline) { Stop-Vsw 'timed out waiting for cli_done.txt' }
            Start-Sleep -Seconds 1
        }
        $code = (Get-Content -LiteralPath $doneFile -Raw).Trim()
        if ($code -ne '0') {
            $log = Join-Path $dir 'cli_log.txt'
            if (Test-Path -LiteralPath $log) { Write-VswWarn (Get-Content -LiteralPath $log -Tail 20) }
            Stop-Vsw ('Ventoy2Disk.exe reported failure (cli_done.txt={0})' -f $code)
        }
    } else {
        if (-not $script:VSW_DRYRUN -and (id -u) -ne 0) {
            Stop-Vsw 'Linux Ventoy2Disk.sh requires root; run with sudo'
        }
        $exe = Join-Path $dir 'Ventoy2Disk.sh'
        $args = @()
        $args += if ($Command -eq '/I') { if ($script:VSW_FORCE) { '-I' } else { '-i' } } else { '-u' }
        if ($Gpt) { $args += '-g' }
        $args += if ($NoSecureBoot) { '-S' } else { '-s' }
        if ($ReserveMb -gt 0) { $args += @('-r', [string]$ReserveMb) }
        if ($NonDestructive) { $args += '-n' }
        $args += $disk
        Invoke-VswExternal ('Ventoy {0} {1}' -f $v, $Command) 'bash' (@($exe) + $args) | Out-Null
        if ($script:VSW_DRYRUN) { return 0 }
    }
    Write-VswOk ('Ventoy {0} {1} completed on {2}' -f $v, $Command, $disk)
    return 0
}

function Start-VswPlugson {
    param([string]$Target = '', [string]$Version = '')
    $v = Resolve-VswVersion $Version
    $dir = Get-VswReleaseFetch $v
    Write-VswInfo 'VentoyPlugson web UI: http://127.0.0.1:24681'
    if (Test-VswWindows) {
        $args = @()
        if ($Target) { $args += (ConvertTo-VswDiskTarget $Target) }
        Invoke-VswExternal 'VentoyPlugson' (Join-Path $dir 'VentoyPlugson.exe') $args
    } else {
        $args = @(Join-Path $dir 'VentoyPlugson.sh')
        if ($Target) { $args += (ConvertTo-VswDiskTarget $Target) }
        Invoke-VswExternal 'VentoyPlugson' 'bash' $args
    }
}
