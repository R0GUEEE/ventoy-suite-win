# ventoy-suite-win

Native PowerShell toolkit for [Ventoy](https://www.ventoy.net/) with full host parity plus Windows-specific Vlnk, WinPE/WIM, autounattend and Secure Boot tooling. Runs on **Windows PowerShell 5.1**, **PowerShell 7+ on Windows**, and **PowerShell 7+ on Linux** with no WSL required.

## Quick start

Windows:
```powershell
# From cmd.exe or Explorer double-click:
ventoy-suite.cmd help
ventoy-gui.cmd

# From PowerShell:
.\ventoy-suite.ps1 -Version
.\ventoy-suite.ps1 status -Root E:
.\ventoy-suite.ps1 list
```

Linux (requires PowerShell 7+, `pwsh`):
```sh
chmod +x ventoy-suite ventoy-gui
./ventoy-suite --version
./ventoy-suite -Root /mnt/ventoy status
./ventoy-gui                 # console menu on Linux (WinForms form on Windows)
```

Ventoy releases are downloaded from GitHub and verified against `sha256.txt` before extraction. State lives in `~/.config/ventoy-suite/config.json` and `~/.cache/ventoy-suite/`.

## Global options

| Option | Meaning |
| --- | --- |
| `-Root DIR` | Ventoy volume root (drive letter or mounted directory) |
| `-Config FILE` | Config JSON path |
| `-Cache DIR` | Release cache directory |
| `-Release VER` | Pin Ventoy version (`auto` = latest) |
| `-Json` | JSON output for status/diag/iso scan/inventory |
| `-DryRun` | Print external commands without executing |
| `-Yes` | Skip confirmation prompts |
| `-Force` | Allow `/NOUSBCheck`, overwrites and backend recreation |
| `-Mock` / `-OutDir DIR` | QEMU harness mock mode and results directory |
| `-Version` | Print version |

## Disk operations

```powershell
.\ventoy-suite.ps1 list
.\ventoy-suite.ps1 release list
.\ventoy-suite.ps1 release fetch 1.1.19
.\ventoy-suite.ps1 install E: -Gpt -Yes
.\ventoy-suite.ps1 install E: -NoSecureBoot -ReserveMb 1024 -Fs EXFAT -Yes
.\ventoy-suite.ps1 update E: -Yes
.\ventoy-suite.ps1 plugson E:        # http://127.0.0.1:24681
```

Uses `Ventoy2Disk.exe VTOYCLI /I|/U /Drive:E:|/PhyDrive:N [/GPT] [/NOSB] [/NOUSBCheck] [/R:MB] [/FS:...]`, waits for `cli_done.txt` (`0` = success) and dumps `cli_log.txt` on failure. System/boot disks are refused unless `-Force`. Select the USB drive carefully; installation repartitions and formats it.

## ISO library

```powershell
.\ventoy-suite.ps1 iso table
.\ventoy-suite.ps1 iso scan -Hash
.\ventoy-suite.ps1 iso hash
.\ventoy-suite.ps1 iso verify
.\ventoy-suite.ps1 iso dedupe -Delete
.\ventoy-suite.ps1 iso download URL [SHA256] [DEST]
.\ventoy-suite.ps1 iso catalog -Apply
.\ventoy-suite.ps1 inventory -Format csv|json|md
```

ISO 9660 PVD (sector 16) and El Torito boot record (sector 17) are read directly in PowerShell with no external tools. `.sha256` sidecars use standard `sha256sum` format. `iso catalog -Apply` generates `menu_alias`, `menu_class` and `menu_tip` in `ventoy.json` by image identity, preserving manual overrides.

## ventoy.json plugins and boot pack

```powershell
.\ventoy-suite.ps1 config list|get|set
.\ventoy-suite.ps1 control list|keys|get|set
.\ventoy-suite.ps1 plugin list|enable|disable
.\ventoy-suite.ps1 theme list|set
.\ventoy-suite.ps1 persistence list|add|remove|extend
.\ventoy-suite.ps1 pack install [-WithExamples] [-Force]
```

`ventoy.json` validation enforces Ventoy's simple UTF-8, no-BOM object format; array merges use natural identity (`image`, `dir`, `key`, `parent`, `VTOY_*`). Timestamped backups are written before changes. `pack install` deploys the bundled NOCTIS GRUB theme, F6 custom menu, icons and auto-install templates; existing user settings win on conflict.

## Windows-specific tooling

### Vlnk (boot ISO/WIM/VHD images from local disks)

```powershell
.\ventoy-suite.ps1 vlnk create -Input D:\ISOs\ubuntu.iso -Output ubuntu.vlnk.iso -CopyToVolume
.\ventoy-suite.ps1 vlnk info ubuntu.vlnk.iso
```

Wraps `VentoyVlnk.exe -i <image> -o <name>.vlnk.<ext>` and validates the required lower-case `.vlnk.iso|.wim|.img|.vhd|.vhdx|.efi|.vtoy|.dat` suffix. `vlnk info` extracts the target path from a vlnk file.

### WinPE / WIM via DISM

```powershell
.\ventoy-suite.ps1 wim info D:\ISOs\boot.wim
.\ventoy-suite.ps1 wim mount D:\ISOs\boot.wim 1 C:\wim-mount
.\ventoy-suite.ps1 wim driver C:\wim-mount C:\drivers\nic -Recurse
.\ventoy-suite.ps1 wim unmount C:\wim-mount
.\ventoy-suite.ps1 winpe iso C:\winpe-build D:\winpe.iso   # requires Windows ADK
```

### Autounattend and Secure Boot

```powershell
.\ventoy-suite.ps1 winpe autounattend D:\autounattend.xml -BypassWin11Checks -NoPassword
.\ventoy-suite.ps1 secureboot status
.\ventoy-suite.ps1 secureboot policy 1
```

`winpe autounattend` generates valid XML with GPT/EFI partitioning, locale, admin account, time zone and optional Windows 11 TPM/Secure Boot/RAM bypass registry commands. `secureboot policy` sets `VTOY_SECURE_BOOT_POLICY` in `ventoy.json`.

## QEMU boot-test harness

```powershell
.\ventoy-suite.ps1 qemu list
.\ventoy-suite.ps1 -Mock qemu all        # synthetic MBR/GPT images + serial assertions
```

Six profiles (`bios-mbr`, `uefi-gpt`, `custom-menu`, `theme-noctis`, `persistence`, `iso-library`) build synthetic Ventoy-like images, probe MBR/GPT and the `XXXXXXXXXXXXXXXXVT` marker, assert `expect`/`reject` strings, and write `result.json` + `junit.xml`. Pass `-QemuBin` to run a real `qemu-system-x86_64.exe` binary.

## WinForms GUI wrapper

```powershell
.\ventoy-gui.cmd                 # or: powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File ventoy-gui.ps1
.\ventoy-suite.ps1 -Root E: gui  # launch from the CLI
```

`ventoy-gui.ps1` is a dependency-free WinForms form (PowerShell 5.1 STA, dark NOCTIS theme) covering the common operations: Ventoy volume/root selection with browse, physical disk selection with MBR/GPT + Secure Boot + Reserve MiB + FS options and a live `Ventoy2Disk.exe VTOYCLI` command preview, install/update with explicit data-loss confirmation, ISO library scan/hash/verify/dedupe/catalog, boot pack install, Vlnk creation, autounattend.xml generation, QEMU mock tests, VentoyPlugson, and Secure Boot policy. All actions go through `lib/GuiController.ps1` and the same libraries as the CLI.

Headless controller checks: `./tests/gui-tests.ps1` (20 checks; runs on any PowerShell host).

## Linux support

The same PowerShell codebase runs on Linux with `pwsh` 7+:

| Area | Windows | Linux |
| --- | --- | --- |
| Release asset | `ventoy-<v>-windows.zip` | `ventoy-<v>-linux.tar.gz` |
| Installer | `Ventoy2Disk.exe VTOYCLI /I|/U /Drive:E:|/PhyDrive:N` | `bash Ventoy2Disk.sh -i|-u [-g] [-s|-S] [-r MB] /dev/sdX` (root required) |
| Disk list / guards | `Get-Disk`, `Get-Partition` | `/sys/block`, `/proc/mounts` |
| Volume detection | `Get-PSDrive` | `/proc/mounts`, `/media`, `/mnt`, `/run/media` |
| Vlnk | `VentoyVlnk.exe -i -o` | `VentoyVlnk.sh -c` from Linux release |
| Plugson | `VentoyPlugson.exe` | `bash VentoyPlugson.sh` |
| GUI | WinForms (`ventoy-gui.cmd`, `-STA`) | console menu (`./ventoy-gui`) |
| DISM / WinPE ISO | DISM + Windows ADK | Windows-only (explicit error); `autounattend.xml` generation works on both |

Linux launcher scripts: `./ventoy-suite` (CLI) and `./ventoy-gui` (console menu). CI runs the full test matrix on both `windows-latest` and `ubuntu-latest`; runner labels can be overridden with `VENTOY_WIN_CI_RUNNER`, `VENTOY_LINUX_CI_RUNNER`, or the `runner` dispatch input.

## Testing

```powershell
./tests/run.ps1                  # 68 checks: CLI/controller/library, both platforms
./tests/gui-tests.ps1            # 22 checks: GUI controller + form structure
```

68 + 22 checks covering config, JSON validation/merge, ISO 9660 probing, hashing/verification, dedupe, catalog, control/plugin/theme/persistence, boot pack install, release discovery + SHA-256 verification (local `file://` fixture), disk target guards, Vlnk, autounattend XML, Secure Boot policy, and QEMU mock/JUnit. No USB device or administrator privileges required.

## Layout

```
ventoy-suite.ps1    CLI dispatcher (Windows + Linux)
ventoy-suite.cmd    cmd.exe / Explorer launcher
ventoy-suite        Linux launcher (pwsh)
ventoy-gui.ps1      WinForms GUI on Windows / console menu on Linux
ventoy-gui.cmd      Windows GUI launcher (-STA)
ventoy-gui          Linux console-menu launcher
lib/GuiController.ps1  headless GUI action/state controller
lib/*.ps1           Common, Json, Volume, Release, Disk, Iso, Plugins, Pack, WinPe, Qemu, Report
data/               ventoy.json, ventoy_grub.cfg, bundled NOCTIS boot pack
profiles/           QEMU test profiles
tests/              run.ps1 (CLI/library) + gui-tests.ps1 (GUI)
```
