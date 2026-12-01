# Third-party notices

MUFFIN is licensed under the **GNU General Public License v3.0** ([LICENSE](LICENSE)).
It includes or is derived from the components below. Their licenses are compatible
with GPLv3 and their full texts are in [LICENSES/](LICENSES).

| Component | Version | License | Where in MUFFIN | Changes |
|---|---|---|---|---|
| [Rufus](https://github.com/pbatard/rufus) by Pete Batard | `8337c3e` | GPL-3.0-or-later | `Sources/MuffinCore/Unattend.swift`, `Writer.customize()`, Windows image detection, `Sources/CMuffin/mssys.c` | Ported from C/Win32 to Swift/POSIX |
| Rufus translations (`res/loc/rufus.loc`) by the Rufus translators | from Rufus `8337c3e` | GPL-3.0-or-later | `Sources/MuffinApp/Resources/*.lproj` | Subset, `%s`→`%@`, "Rufus"→"MUFFIN" |
| [Fido](https://github.com/pbatard/Fido) by Pete Batard | 1.72 | GPL-3.0-or-later | `Sources/MuffinCore/ISODownload.swift` | Ported from PowerShell to Swift |
| [ms-sys](https://ms-sys.sourceforge.net/) by Henrik Carlqvist, as modified in Rufus | from Rufus `8337c3e` | GPL-2.0-or-later | `Sources/CMuffin/br.c`, `fat32.c`, `ntfs.c`, `*.h` | Unchanged |
| ms-sys `file.c`, as modified in Rufus | from Rufus `8337c3e` | GPL-2.0-or-later | `Sources/CMuffin/file.c` | Win32 I/O replaced with `pread`/`pwrite` |
| [ntfs-3g](https://github.com/tuxera/ntfs-3g): libntfs-3g | `76c5f3d` | LGPL-2.0-or-later | `Sources/CNTFS/lib`, `Sources/CNTFS/ntfs-3g` | `unix_io.c`: `fd:N[:OFFSET]` devices, sector-aligned bounce I/O. See `Sources/CNTFS/README.MUFFIN` |
| [ntfs-3g](https://github.com/tuxera/ntfs-3g): mkntfs (ntfsprogs) | `76c5f3d` | GPL-2.0-or-later | `Sources/CNTFS/progs` | `main` renamed; globals reset after each run |
| [wimlib](https://wimlib.net) by Eric Biggers | 1.14.5 | GPL-3.0-or-later / LGPL-3.0-or-later | `Sources/CWim` | Built in-process without FUSE/NTFS-3G; `cwim.c` wrapper; `thread_create` renamed. See `Sources/CWim/README.MUFFIN` |
| Rufus Windows 11 setup wrapper (`setup_x64.exe`, `setup_arm64.exe`) by Pete Batard | from Rufus `8337c3e` (`res/setup`) | GPL-3.0-or-later | `Sources/MuffinCore/Resources/` (binaries) | Unchanged. **Source:** [third_party/rufus-setup](third_party/rufus-setup) |
| UEFI:NTFS partition image (`uefi-ntfs.img`) | from Rufus `8337c3e` (`res/uefi`) | see below | `Sources/MuffinCore/Resources/uefi-ntfs.img` | Unchanged. Details: [third_party/uefi-ntfs/readme.txt](third_party/uefi-ntfs/readme.txt) |

### Contents of `uefi-ntfs.img`

A 1 MB FAT image from Rufus. It holds binaries built from these projects:

| Binary | Project | License |
|---|---|---|
| UEFI:NTFS bootloader 2.8: `EFI/Boot/boot{x64,ia32,aa64,arm,riscv64}.efi` | [pbatard/uefi-ntfs](https://github.com/pbatard/uefi-ntfs) | GPL-2.0-or-later |
| NTFS UEFI driver 1.9: `EFI/Rufus/ntfs_{x64,ia32,aa64}.efi` | [pbatard/ntfs-3g](https://github.com/pbatard/ntfs-3g) (UEFI port of ntfs-3g) | GPL-2.0-or-later |
| EfiFs 1.12: `EFI/Rufus/exfat_*.efi`, `EFI/Rufus/ntfs_{arm,riscv64}.efi` | [pbatard/efifs](https://github.com/pbatard/efifs) | GPL-3.0-or-later |

The corresponding source code is available at the repositories above, at the release
tags named in the readme.

### Boot code

The MBR and boot-record byte arrays in `Sources/CMuffin/mbr_*.h` and `br_*.h` come from
ms-sys as shipped with Rufus. ms-sys writes the same standard boot code that DOS and
Windows install, so that these disks start on BIOS PCs.

## Runtime dependencies (built into macOS)

| Component | License | Use |
|---|---|---|
| macOS `diskutil`, `hdiutil`, `/usr/libexec/authopen`, `gunzip`, `bunzip2`, `unzip`, `Compression` | Apple | Partitioning, ISO mounting, administrator access to raw disks, compressed `.gz`/`.bz2`/`.zip`/`.xz` images |

## Development only (not distributed)

QEMU and its edk2/SeaBIOS firmware are used by `scripts/qemu-boot.sh` to test boot.

## Trademarks

Windows is a trademark of Microsoft. Rufus is a project by Pete Batard. MUFFIN is an
independent project and is not affiliated with or endorsed by Microsoft or the Rufus project.
