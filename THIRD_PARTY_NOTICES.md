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
| [Syslinux](https://www.syslinux.org) `libfat` + `libinstaller` by H. Peter Anvin et al., as modified in Rufus | from Rufus `8337c3e` (`src/syslinux`) | GPL-2.0-or-later | `Sources/CMuffin/syslinux` | `_mm_malloc` replaced with `posix_memalign` |
| Syslinux boot loader (`ldlinux.sys/.bss`) | 4.07 (Rufus `res/syslinux`) and 5.00–6.04 incl. pre-releases (Rufus' files server, [pbatard/rufus-web](https://github.com/pbatard/rufus-web) `files/` @ `fa01517`) | GPL-2.0-or-later | `Sources/MuffinCore/Resources/bootloaders/syslinux-*` (binaries) | Unchanged. **Source:** official binaries from https://www.kernel.org/pub/linux/utils/boot/syslinux/ (see each `readme.txt`, [third_party/syslinux](third_party/syslinux/readme.txt)) |
| [GRUB](https://www.gnu.org/software/grub/) `core.img` for BIOS | 2.00–2.16 and distribution variants, built by Pete Batard (Rufus' files server, `pbatard/rufus-web` `files/` @ `fa01517`) | GPL-3.0-or-later | `Sources/MuffinCore/Resources/bootloaders/grub-*` (binaries) | Unchanged. **Source and build steps:** each folder's `readme.txt` (GRUB release tarball + listed patches), [third_party/grub2](third_party/grub2/readme.txt) |
| [FreeDOS](https://www.freedos.org) kernel, FreeCOM, KEYB, DISPLAY, MODE and CPIDOS code pages | FreeDOS 1.4, from Rufus `8337c3e` (`res/freedos`) | GPL-2.0-or-later | `Sources/MuffinCore/Resources/freedos` (binaries) | Unchanged (Rufus enabled FORCELBA in the kernel). **Source:** [third_party/freedos](third_party/freedos/readme.txt) |
| [e2fsprogs](https://e2fsprogs.sourceforge.net) `libext2fs` subset, as vendored in Rufus | from Rufus `8337c3e` (`src/ext2fs`) | LGPL-2.0 | `Sources/CExt2/ext2fs` | Windows I/O (`nt_io.c`) removed, macOS `config.h`, `rb_node` renamed. See `Sources/CExt2/README.MUFFIN` |
| Rufus ext formatter (`src/format_ext.c`), boot record and boot loader lookup logic (`src/format.c`, `src/syslinux.c`, `src/rufus.c`, `src/iso.c`, `src/parser.c`) and DOS locale (`src/dos_locale.c`) | from Rufus `8337c3e` | GPL-3.0-or-later | `Sources/CExt2/cext2.c`, `Sources/CMuffin/bootloaders.c`, `Sources/MuffinCore/WriterISO.swift`, `Sources/MuffinCore/DOSLocale.swift` | Ported to POSIX/Swift; ext4 features added |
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
| macOS `diskutil`, `hdiutil`, `mount_cd9660`, `newfs_msdos`, `newfs_exfat`, `newfs_udf`, `/usr/libexec/authopen`, `gunzip`, `bunzip2`, `unzip`, `Compression` | Apple | Partitioning, ISO mounting, FAT32/exFAT/UDF formatting, administrator access to raw disks, compressed `.gz`/`.bz2`/`.zip`/`.xz` images |

## Development only (not distributed)

QEMU and its edk2/SeaBIOS firmware are used by `scripts/qemu-boot.sh` to test boot. The tests use
e2fsprogs' `e2fsck`/`dumpe2fs` (Homebrew) when installed to check the ext file systems MUFFIN writes.

## Trademarks

Windows is a trademark of Microsoft. Rufus is a project by Pete Batard. MUFFIN is an
independent project and is not affiliated with or endorsed by Microsoft or the Rufus project.
