# Windows disk enumeration and Ventoy2Disk.exe VTOYCLI wrapper (PowerShell)

function Get-VswDisks {
    if (-not (Get-Command Get-Disk -ErrorAction SilentlyContinue)) {
        Write-VswWarn 'Get-Disk unavailable on this platform'
        return @()
    }
    return @(Get-Disk | Sort-Object Number | ForEach-Object {
        [PSCustomObject]@{
            Number = $_.Number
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

function ConvertTo-VswDiskTarget {
    param([string]$Target)
    $t = $Target.Trim()
    if ($t -match '^/?Drive:([A-Za-z]):?$') { return ('/Drive:{0}:' -f $Matches[1].ToUpperInvariant()) }
    if ($t -match '^/?PhyDrive:(\d+)$') { return ('/PhyDrive:{0}' -f $Matches[1]) }
    if ($t -match '^[A-Za-z]:$') { return ('/Drive:{0}:' -f [char]::ToUpperInvariant($t[0])) }
    if ($t -match '^\d+$') { return ('/PhyDrive:{0}' -f $t) }
    Stop-Vsw ('invalid disk target: {0} (use E: or /PhyDrive:1)' -f $Target)
}

function Test-VswDiskSafety {
    param([string]$DiskTarget)
    if ($script:VSW_FORCE) { return $true }
    if (-not (Get-Command Get-Disk -ErrorAction SilentlyContinue)) { return $true }
    if ($DiskTarget -match '^/PhyDrive:(\d+)$') {
        $num = [int]$Matches[1]
        $d = Get-Disk -Number $num -ErrorAction SilentlyContinue
        if ($d -and ($d.IsSystem -or $d.IsBoot)) {
            Stop-Vsw ('disk {0} is a system/boot disk; refusing without -Force' -f $num)
        }
    } elseif ($DiskTarget -match '^/Drive:([A-Za-z]):$') {
        $drive = $Matches[1]
        $parts = Get-Partition -DriveLetter $drive -ErrorAction SilentlyContinue
        foreach ($p in $parts) {
            if ($p.IsSystem -or $p.IsBoot -or $p.AssignDriveLetter -eq 'C') {
                Stop-Vsw ('drive {0}: hosts system partitions; refusing without -Force' -f $drive)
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
    $exe = Join-Path $dir 'Ventoy2Disk.exe'
    $disk = ConvertTo-VswDiskTarget $Target
    Test-VswDiskSafety $disk | Out-Null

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
    Write-VswOk ('Ventoy {0} {1} completed on {2}' -f $v, $Command, $disk)
    return 0
}

function Start-VswPlugson {
    param([string]$Target = '', [string]$Version = '')
    $v = Resolve-VswVersion $Version
    $dir = Get-VswReleaseFetch $v
    $exe = Join-Path $dir 'VentoyPlugson.exe'
    $args = @()
    if ($Target) { $args += (ConvertTo-VswDiskTarget $Target) }
    Write-VswInfo 'VentoyPlugson web UI: http://127.0.0.1:24681'
    Invoke-VswExternal 'VentoyPlugson' $exe $args
}
