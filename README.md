# MUFFIN

**M**ac **U**SB **F**lash & **F**ormat **IN**staller: a bootable USB maker for macOS, inspired by [Rufus](https://github.com/pbatard/rufus).

- **Windows ISO to bootable USB** (FAT32, GPT/UEFI or MBR/BIOS+UEFI). An `install.wim` of 4 GB or more is split
  into `.swm` parts automatically, so no NTFS driver is needed.
- **Windows 11 setup tweaks** from Rufus: bypass TPM / Secure Boot / RAM checks, skip the online Microsoft account,
  create a local account, skip privacy questions, disable BitLocker, remove OneDrive/Outlook/Teams/Copilot, and more.
- **Linux and other images** (Ubuntu, Fedora, Raspberry Pi `.img`, ...) in raw DD mode.
- **Official Windows ISO download** from Microsoft (Windows 11 / 10, every edition and all 38 languages, x64 / ARM64),
  ported from Rufus' DOWNLOAD button ([Fido](https://github.com/pbatard/Fido)).
- Native SwiftUI app with two layouts (View › Layout, or Settings): **Rufus** (classic) and **Mac** (grouped form),
  plus a CLI. Intel and Apple Silicon Macs.
- Safe by default: internal disks are never listed. Like Rufus, external HDDs/SSDs are hidden unless you ask for them.

## Requirements

- macOS 13+
- [wimlib](https://wimlib.net) for Windows images: `brew install wimlib`
- Building: Xcode 16+ (Swift 6 toolchain)

## Build

```sh
swift build                 # debug CLI: .build/debug/muffin
scripts/bundle.sh           # build/MUFFIN.app (contains the CLI as Contents/MacOS/muffin-cli)
```

## CLI

```sh
muffin list                          # removable drives (--all adds external HDD/SSD)
muffin inspect Win11.iso             # what MUFFIN detects
muffin write Win11.iso disk4 --bypass-tpm --no-online-account --user alek
muffin write Win11.iso disk4 --scheme mbr          # also boots on legacy BIOS
muffin write ubuntu.iso disk4                      # DD mode (auto for non-Windows images)
muffin unattend --bypass-tpm --qol                 # print the generated unattend.xml
muffin download --list                             # releases, editions, languages
muffin download --lang Korean --arch x64           # official Windows 11 ISO to ~/Downloads
```

`write` asks you to type the disk identifier before erasing anything (`--yes` skips this).
Raw writes (DD mode, BIOS boot code) need administrator rights. MUFFIN asks for them through the standard
macOS prompt (`/usr/libexec/authopen`), so you don't need `sudo`.

## How it works

| Step | Windows mode | DD mode |
|---|---|---|
| Partition + format | `diskutil eraseDisk FAT32 … GPT\|MBR` | none |
| Copy | files from the mounted ISO; `install.wim` ≥ 4 GB → `wimlib-imagex split` | sector copy to `/dev/rdiskN` |
| Windows tweaks | `Autounattend.xml` injected into `boot.wim` (index 2), or `$OEM$\$$\Panther\unattend.xml`; empty `appraiserres.dll`; `setup.exe` wrapper for 24H2+ | n/a |
| BIOS boot (MBR) | Windows 7 MBR + FAT32 bootmgr boot record (ms-sys) | n/a |

## Tests

```sh
swift test          # unit tests + end-to-end writes to throwaway disk images (never real drives)
scripts/qemu-boot.sh image.img uefi /tmp/shot 20 90  # boot an image as a USB stick in QEMU, screenshot at 20s and 90s
```

## Verified

On an Apple Silicon Mac (macOS 27) with SanDisk USB 3.2 sticks:

| Image | Mode | Result |
|---|---|---|
| Ubuntu 26.04.1 desktop (6.5 GB) | DD | USB read-back SHA-256 identical to ISO; GRUB menu in QEMU on UEFI and BIOS |
| Windows 11 26H2 x64 (9 GB, 8.2 GB install.wim) | GPT, via the app | 977/977 ISO files present; split .swm verified by wimlib; Setup boots in QEMU UEFI, lists all 11 editions and reaches "Select location" on a VM without TPM or Secure Boot |
| same | MBR, via the CLI | Setup boots in QEMU with legacy BIOS (SeaBIOS) through the ms-sys MBR/PBR |

Not yet tried on physical PCs.

## What comes from Rufus

MUFFIN is a re-implementation for macOS. These parts are taken from
[Rufus](https://github.com/pbatard/rufus) (commit `8337c3e`):

| MUFFIN | Rufus source |
|---|---|
| `Sources/CMuffin/br.c`, `fat32.c`, `*.h` (ms-sys boot records) | `src/ms-sys/` (GPLv2+), unchanged |
| `Sources/CMuffin/file.c` | `src/ms-sys/file.c`, Win32 I/O replaced by `pread`/`pwrite` |
| `Sources/CMuffin/mssys.c` | logic of `WriteMBR()` / `WritePBR()` in `src/format.c` |
| `Sources/MuffinCore/Unattend.swift` | port of `CreateUnattendXml()` in `src/wue.c` |
| `Writer.customize()` | port of `ApplyWindowsCustomization()` in `src/wue.c` |
| `Sources/MuffinCore/Resources/setup_*.exe` | `res/setup/` (Windows 11 24H2 setup wrapper), unchanged |
| Windows image detection | markers from `check_iso_props()` in `src/iso.c` |
| `Sources/MuffinCore/ISODownload.swift` | port of [Fido](https://github.com/pbatard/Fido) (GPLv3), Microsoft's download API flow |

Not ported (need a Windows host or NTFS): copying the host's locale/timezone, editing the offline registry
hive, swapping in 2023-signed bootloaders, Windows To Go, NTFS + UEFI:NTFS, persistent Linux partitions,
bad block checks.

## Credits

Rufus is by Pete Batard and contributors. ms-sys is by Henrik Carlqvist.
MUFFIN is an independent project and is not affiliated with or endorsed by the Rufus project.

## License

[GNU General Public License v3.0](LICENSE)
