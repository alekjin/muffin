<p align="center"><img src="Resources/AppIcon.svg" width="128" alt="MUFFIN icon"></p>

<h1 align="center">MUFFIN</h1>

<p align="center"><b>M</b>ac <b>U</b>SB <b>F</b>lash &amp; <b>F</b>ormat <b>IN</b>staller<br>
Make bootable USB drives on macOS — Windows installers and Linux live drives — the way <a href="https://rufus.ie">Rufus</a> does on Windows.</p>

---

## Features

- **Windows 11 / 10 installation USBs** from an official ISO
  - **FAT32** (default): `install.wim` files of 4 GB or more are split automatically.
  - **NTFS**: no split, plus Rufus' small *UEFI:NTFS* partition so UEFI PCs can still boot it.
  - **GPT** (UEFI) or **MBR** (legacy BIOS *and* UEFI).
- **Windows setup tweaks** (Rufus' "Windows User Experience"): remove the TPM 2.0 / Secure Boot / 4 GB RAM
  requirement, skip the Microsoft account, create a local account, skip the privacy questions, keep Windows away from
  internal disks, turn off automatic BitLocker, QoL tweaks, and the Expert options (S-Mode, SkuSiPolicy).
- **Download Windows** straight from Microsoft: Windows 11 and 10, every edition, 38 languages, x64 or ARM64.
- **Linux and other images** (Ubuntu, Fedora, Raspberry Pi `.img`, …) written byte for byte (DD mode).
- **Erase only** ("Non bootable"): format a stick as FAT32 or exFAT.
- **Save a drive** to an image, **checksums** (MD5, SHA-1, SHA-256, SHA-512), full **log**.
- **38 languages** (the Rufus translations) with a language menu in the app.
- Two layouts: **Mac** (default) and **Rufus** (classic). Switch in View → Layout.
- **Safe by default**: internal disks are never listed, external hard drives only on request, nothing is erased
  without a confirmation naming the drive.
- Universal app: Apple Silicon and Intel Macs, macOS 13 or later.

## Install

1. Download `MUFFIN.app` from Releases and move it to **Applications**.
2. Not notarized yet: the first time, right-click **MUFFIN** → **Open** → **Open**.
3. For Windows images, install [wimlib](https://wimlib.net) once: `brew install wimlib`. MUFFIN tells you if it's missing.

## Make a Windows installation USB

1. **Plug in the USB drive** (8 GB+). It appears under **Device** on its own.
2. **Choose the image**: drag the `.iso` onto the window, click **Select…**, or **Download…** from Microsoft
   (x64 is right for almost every PC).
3. **Windows options** appear for Windows images; the defaults match Rufus.
4. Click **Start**, read the warning (it names the drive), confirm, and approve the macOS administrator prompt if asked.
5. When it says **READY**, click **Eject** and unplug.

**GPT or MBR?** GPT for PCs from ~2012 on (UEFI); MBR for older PCs (also boots on UEFI).
**FAT32 or NTFS?** FAT32 works everywhere incl. Secure Boot; NTFS keeps files whole. Both under the advanced sections.

## Make a Linux USB

Choose the `.iso`/`.img` and click **Start**: it's written byte for byte (DD mode), as most distributions recommend.
macOS may then say it can't read the disk — that's expected.

## FAQ

- **Why the administrator password?** Boot code and DD images need raw disk access; MUFFIN asks macOS through the
  standard prompt (`authopen`), never `sudo`.
- **"Microsoft is temporarily refusing downloads (715-123130)"**: Microsoft rate-limits per network. Retry later or
  download the ISO in a browser and use **Select…**.
- **The drive doesn't boot**: try MBR for older PCs, FAT32 with Secure Boot, another USB port; verify the image with **#**.

## Command line

```sh
muffin list                                     # removable drives (--all adds external HDD/SSD)
muffin inspect Win11.iso
muffin write Win11.iso disk4 --bypass-tpm --no-online-account --user alex
muffin write Win11.iso disk4 --scheme mbr --fs ntfs
muffin write ubuntu.iso disk4                   # DD mode
muffin download --lang Korean --arch x64
```

The CLI ships inside the app (`MUFFIN.app/Contents/MacOS/muffin-cli`). Run it without arguments for every option.

## MUFFIN and Rufus

| Rufus | MUFFIN |
|---|---|
| Disk/ISO image, Non bootable, GPT/MBR, BIOS boot (ms-sys) | ✓ |
| Windows on FAT32 (split) or NTFS + UEFI:NTFS | ✓ |
| Windows User Experience + Expert options, 24H2 setup wrapper | ✓ (not "copy this PC's regional settings") |
| ISOHybrid in DD mode, Windows download (Fido), save drive, checksums, log, 38 languages | ✓ |
| Windows To Go, Linux persistence, bad blocks, ISO mode for Linux, UDF/ext, FreeDOS/Syslinux | not yet |

## Build from source

macOS 13+, Xcode 16+, `brew install wimlib`.

```sh
swift build            # debug build
scripts/bundle.sh      # build/MUFFIN.app (Universal: arm64 + x86_64)
swift test             # unit + end-to-end tests on throwaway disk images
```

Translations: `scripts/import-rufus-loc.py path/to/rufus.loc` regenerates `Sources/MuffinApp/Resources/*.lproj` from
Rufus' translations plus `scripts/muffin-strings.json`. Boot tests: `scripts/qemu-boot.sh disk.img uefi|bios /tmp/shot 20 90`.

## Verified

Apple Silicon Mac, SanDisk USB 3.2 sticks, booted in QEMU (OVMF UEFI, SeaBIOS):
Ubuntu 26.04.1 (DD, SHA-256 identical, GRUB on UEFI+BIOS); Windows 11 26H2 on FAT32+GPT (Setup reaches disk selection
without TPM/Secure Boot), FAT32+MBR (BIOS) and NTFS+MBR (UEFI via UEFI:NTFS, and BIOS). Not yet tried on physical PCs.

## Credits and license

GNU GPL v3 ([LICENSE](LICENSE)). Built on Rufus, Fido and UEFI:NTFS by Pete Batard and the Rufus translators, ms-sys by
Henrik Carlqvist, ntfs-3g by Tuxera, wimlib by Eric Biggers. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md),
[LICENSES/](LICENSES), [third_party/](third_party). Not affiliated with the Rufus project or Microsoft.
