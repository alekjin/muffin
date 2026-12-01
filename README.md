<p align="center">
  <img src="Resources/AppIcon.svg" width="96" height="96" alt="MUFFIN logo">
</p>

<h1 align="center">MUFFIN</h1>
<p align="center">
  <strong>Mac USB Flash &amp; Format INstaller</strong> — a standalone native macOS port of <a href="https://rufus.ie/">Rufus</a> with zero Homebrew or third-party runtime dependencies.
</p>

<p align="center">
  <strong>English</strong> |
  <a href="docs/README.ko.md">한국어</a> |
  <a href="docs/README.ja.md">日本語</a> |
  <a href="docs/README.zh-Hans.md">简体中文</a> |
  <a href="docs/README.zh-Hant.md">繁體中文</a> |
  <a href="docs/README.es.md">Español</a> |
  <a href="docs/README.fr.md">Français</a> |
  <a href="docs/README.de.md">Deutsch</a> |
  <a href="docs/README.pt-BR.md">Português (Brasil)</a> |
  <a href="docs/README.ru.md">Русский</a>
</p>

---

## Highlights (v1.1.0)

- **Zero External Dependencies on Plain macOS**: Built-in vendored `wimlib 1.14.5` (`CWim`) and `ntfs-3g` (`CNTFS`) run directly inside the app and CLI—no Homebrew, no `brew install wimlib`, and no external binaries required.
- **Universal macOS Binary**: Native SwiftUI + `DiskArbitration` + `authopen` (`x86_64` & `arm64`, macOS 13+). Never runs the GUI as root; requests administrator authorization only when opening raw disk devices.
- **Windows Bootable USB (FAT32 & NTFS)**:
  - **FAT32**: Automatically splits `install.wim` > 4 GiB via built-in `CWim` for native UEFI boot.
  - **NTFS**: Formats NTFS volumes and writes the `UEFI:NTFS` EFI bootloader partition on GPT (plus MBR BIOS boot code when `MBR` is selected), no WIM splitting needed.
- **Windows User Experience (`unattend.xml` + WinPE)**:
  - Bypass TPM 2.0 / Secure Boot / 4 GiB+ RAM checks (`bypass-tpm`), skip Microsoft Account requirement (`no-online-account`), create a local account (`user`), disable data collection (`no-data-collection`), set `SanPolicy=4` offline internal disks (`offline-drives`), disable automatic BitLocker (`disable-bitlocker`), apply QoL tweaks (`qol`), enforce S-Mode (`s-mode`), apply `SkuSiPolicy.p7b` (`skusipolicy`), or run silent install (`silent`).
- **Official Microsoft Windows ISO Downloader**: Built-in Microsoft catalog flow for Windows 11 26H2 & Windows 10 22H2 (`x64` / `arm64`) with macOS language auto-matching, retry, and 24h link copy.
- **DD Raw Mode & Compressed Images**: Direct raw writes for Linux, BSD, Raspberry Pi, and macOS disk images, including streaming decompression for `.xz`, `.gz`, `.bz2`, and `.zip`.
- **Linux ISO Image Mode & Persistence**: Copy Linux ISOs to FAT32 (UEFI, plus BIOS through the ISO's own Syslinux/GRUB when `MBR` is selected), patch the boot configuration for the new volume label, and add an ext3 persistent partition for Ubuntu / Debian Live. Hybrid ISOs can still be written in DD mode.
- **FreeDOS**: Bootable FreeDOS drive (FAT32, MBR), as in Rufus, set up for this Mac's keyboard layout and code page.
- **Non-Bootable Format & Drive Utilities**:
  - Format drives as **FAT32**, **exFAT**, **NTFS**, **UDF**, **ext2**, **ext3** or **ext4** (`GPT` or `MBR`), with selectable cluster sizes for FAT32, exFAT, NTFS and ext.
  - **Quick Format** / **Full Format** (zero-fill), **Bad Blocks Check** (1, 2, or 4 read/write pattern passes: `0x55`, `0xAA`, `0xFF`, `0x00`), **Save Drive to `.img`**, and **Checksums** (`MD5`, `SHA-1`, `SHA-256`, `SHA-512`) with expected-hash comparison & one-click copy.
- **38 UI Languages & Dual Layouts**: Switch between native **Mac Layout** and classic **Rufus Layout**, localized across 38 languages including RTL support.

---

## Requirements & Installation

- **OS**: macOS 13.0 (Ventura) or newer on Apple Silicon (`arm64`) or Intel (`x86_64`).
- **Runtime prerequisites**: **None.** Standard macOS system frameworks (`/usr/lib/libcompression.dylib`, `/usr/bin/gunzip`, `/usr/bin/bunzip2`, `/usr/bin/unzip`, `hdiutil`, `diskutil`, `authopen`) and vendored C libraries (`CNTFS`, `CWim`, `CMuffin`) are self-contained.

### Download

Get `MUFFIN-1.1.0.zip` from [Releases](https://github.com/alekjin/muffin/releases/latest), unzip, and move `MUFFIN.app` to Applications. The app is not notarized, so macOS blocks the first launch: open System Settings → Privacy & Security → **Open Anyway**, or run `xattr -dr com.apple.quarantine /Applications/MUFFIN.app`.

### Build Universal `.app` Bundle

```bash
git clone https://github.com/alekjin/muffin.git
cd muffin
./scripts/bundle.sh
open build/MUFFIN.app
```

`scripts/bundle.sh` produces `build/MUFFIN.app` (`x86_64 arm64`) containing both the GUI (`MUFFIN`) and the CLI (`build/MUFFIN.app/Contents/MacOS/muffin-cli`).

### Run Unit & Integration Tests

```bash
swift test
```

> All 48 tests (`DownloadTests`, `HelperTests`, `IntegrationTests`, `LocalizationTests`, `UnattendTests`) run against virtual `hdiutil` sparse disk images without touching physical drives or requiring Homebrew.

---

## CLI Usage (`muffin` / `muffin-cli`)

Build or use the bundled CLI:

```bash
swift build --product muffin
# or use the bundled binary directly:
build/MUFFIN.app/Contents/MacOS/muffin-cli --help
```

### Commands

| Command | Description |
| --- | --- |
| `muffin list [--all]` | List removable drives (`--all` includes external HDD/SSD) |
| `muffin inspect <image>` | Show detected partition layout, OS info, and compression |
| `muffin write <image> <diskN> [options]` | Write bootable or raw image (**ERASES `diskN`**) |
| `muffin format <diskN> [options]` | Format FAT32, exFAT, NTFS, UDF, ext2, ext3 or ext4, or make a FreeDOS drive (`--freedos`) (**ERASES `diskN`**) |
| `muffin check <diskN> [options]` | Check drive for bad blocks with 1, 2, or 4 passes (**ERASES `diskN`**) |
| `muffin save <diskN> <output.img>` | Save raw disk contents to a `.img` file |
| `muffin hash <image>` | Compute `MD5`, `SHA-1`, `SHA-256`, and `SHA-512` checksums |
| `muffin unattend [windows options]` | Print generated Windows `unattend.xml` to stdout |
| `muffin download [download options]` | Download official Windows ISO from Microsoft |

### Common Options

- **Write (`muffin write`)**: `--dd`, `--iso`, `--windows`, `--persistence SIZE` (e.g. `4G`, ISO Image mode), `--scheme gpt|mbr`, `--fs fat32|ntfs`, `--cluster-size N`, `--full-format`, `--bad-blocks 1|2|4`, `--label NAME`, `--yes`
- **Format (`muffin format`)**: `--fs fat32|exfat|ntfs|udf|ext2|ext3|ext4`, `--freedos`, `--keyboard CODE`, `--scheme gpt|mbr`, `--cluster-size N`, `--full-format`, `--bad-blocks 1|2|4`, `--label NAME`, `--yes`
- **Check (`muffin check`)**: `--passes 1|2|4`, `--yes`
- **Download (`muffin download`)**: `--release 1|2`, `--edition N`, `--lang NAME`, `--arch x64|arm64`, `--out DIR`, `--list`, `--print-url`
- **Windows User Experience (`write` / `unattend`)**: `--bypass-tpm`, `--no-online-account`, `--user NAME`, `--no-data-collection`, `--offline-drives`, `--disable-bitlocker`, `--qol`, `--s-mode`, `--skusipolicy`, `--silent`, `--edition N`

---

## Comparison with Rufus

| Feature | Rufus (Windows) | MUFFIN (macOS) |
| --- | :---: | :---: |
| Windows ISO / ESD bootable USB | Yes | Yes |
| FAT32 > 4 GiB `install.wim` auto-split | Yes (`wimlib`) | Yes (built-in `CWim`, zero Homebrew) |
| NTFS + `UEFI:NTFS` bootloader | Yes | Yes (built-in `CNTFS` + `uefi-ntfs.img`) |
| MBR BIOS boot code | Yes | Yes |
| Windows User Experience (`unattend.xml` + WinPE) | Yes | Yes |
| Official Windows ISO download | Yes (Fido) | Yes (native catalog client) |
| DD raw write + `.xz`/`.gz`/`.bz2`/`.zip` decompression | Yes | Yes |
| Non-bootable format (`FAT32`, `exFAT`, `NTFS`, `UDF`, `ext2`, `ext3`, `ext4`) + FreeDOS | Yes | Yes |
| Cluster size & Quick / Full zero-fill format | Yes | Yes |
| Bad blocks check (1 / 2 / 4 passes) | Yes | Yes |
| Save drive to `.img` & Checksums + verify | Yes | Yes |
| 38 UI languages + RTL + CLI | GUI only | GUI (Mac/Rufus layout) + CLI |
| Linux ISO Image mode (file copy, label fixes) + persistent partition | Yes | Yes |
| BIOS boot in ISO Image mode (Syslinux / GRUB, matched to the ISO's version) | Yes (downloads the version) | Yes (every version Rufus offers is bundled, 3.3 MB) |
| Windows To Go | Yes | Not supported (requires `bcdboot.exe`) |
| Windows-host-only WUE (copy PC settings, offline registry, 2023 cert swap) | Yes | Not applicable on macOS |

---

## License & Third-Party Notices

MUFFIN is licensed under the **GNU General Public License v3.0** ([LICENSE](LICENSE)).

Embedded third-party components and licenses are documented in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and stored under [LICENSES](LICENSES):
- **Rufus**, **Fido**, **UEFI:NTFS** by Pete Batard (GPLv3+ / GPLv2+): Windows customization, ISO download, ISO Image mode, `uefi-ntfs.img`, translations
- **ms-sys** (GPLv2+): MBR and boot-record code in `Sources/CMuffin`
- **Syslinux** 4.07–6.04 (GPLv2+): `libfat`, `libinstaller` and `ldlinux` for BIOS boot
- **GRUB** `core.img` 2.00–2.16 (GPLv3+), from Rufus' files server, and **FreeDOS** 1.4 (GPLv2+)
- **ntfs-3g** (libntfs-3g LGPLv2+, mkntfs GPLv2+) in `Sources/CNTFS`
- **e2fsprogs** `libext2fs` (LGPLv2) in `Sources/CExt2`
- **wimlib 1.14.5** (LGPLv3+ / GPLv3+) in `Sources/CWim`

MUFFIN is an independent project, not affiliated with or endorsed by Microsoft or the Rufus project.
