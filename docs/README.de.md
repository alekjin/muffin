<p align="center">
  <img src="../Resources/AppIcon.svg" width="96" height="96" alt="MUFFIN-Logo">
</p>

<h1 align="center">MUFFIN</h1>
<p align="center">
  <strong>Mac USB Flash &amp; Format INstaller</strong> — eine eigenständige native macOS-Portierung von <a href="https://rufus.ie/">Rufus</a> ohne Homebrew oder externe Laufzeitabhängigkeiten.
</p>

<p align="center">
  <a href="../README.md">English</a> |
  <a href="README.ko.md">한국어</a> |
  <a href="README.ja.md">日本語</a> |
  <a href="README.zh-Hans.md">简体中文</a> |
  <a href="README.zh-Hant.md">繁體中文</a> |
  <a href="README.es.md">Español</a> |
  <a href="README.fr.md">Français</a> |
  <strong>Deutsch</strong> |
  <a href="README.pt-BR.md">Português (Brasil)</a> |
  <a href="README.ru.md">Русский</a>
</p>

---

## Highlights (v1.1.0)

- **Keine externen Abhängigkeiten (ohne Homebrew)**: Statisch eingebettetes `wimlib 1.14.5` (`CWim`) und `ntfs-3g` (`CNTFS`) laufen direkt auf jedem Standard-macOS ohne `brew install wimlib`.
- **Universal-macOS-App**: SwiftUI + `DiskArbitration` + `authopen` (`x86_64` & `arm64`, macOS 13+). Die GUI läuft nie als Root; Administratorrechte werden nur beim Öffnen von Raw-Blockgeräten angefordert.
- **Bootfähige Windows-USB-Sticks (FAT32 & NTFS)**:
  - **FAT32**: Teilt `install.wim` > 4 GiB automatisch über integriertes `CWim` für natives UEFI-Booten.
  - **NTFS**: Formatiert NTFS mit `CNTFS` und schreibt die `UEFI:NTFS`-Bootpartition (sowie MBR-BIOS-Bootcode bei `MBR`).
- **Windows-Benutzererfahrung (`unattend.xml` + WinPE)**: TPM 2.0 / Secure Boot / 4 GiB+ RAM umgehen, Microsoft-Konto überspringen, lokales Konto anlegen, Datenerfassung deaktivieren, interne Laufwerke offline setzen (`SanPolicy=4`), automatisches BitLocker deaktivieren, QoL-Anpassungen, S-Mode, `SkuSiPolicy.p7b` und unbeaufsichtigte Installation.
- **Offizieller Windows-ISO-Download**: Windows 11 26H2 & Windows 10 22H2 (`x64` / `arm64`) von Microsoft inkl. automatischer Sprachwahl, Wiederholung und Link-Kopie.
- **DD-Rohmodus & komprimierte Images**: Direkte DD-Schreibvorgänge inkl. Streaming-Dekomprimierung für `.xz`, `.gz`, `.bz2` und `.zip`.
- **Linux-ISO-Image-Modus & Persistenz**: Linux-ISOs als FAT32-Kopie schreiben (UEFI, bei MBR auch BIOS über das Syslinux/GRUB des ISOs), Boot-Konfiguration an das neue Label anpassen und für Ubuntu / Debian Live eine persistente ext3-Partition anlegen. Hybride ISOs lassen sich weiterhin im DD-Modus schreiben.
- **FreeDOS**: Bootfähiges FreeDOS-Laufwerk (FAT32, MBR) wie in Rufus, mit Tastaturlayout und Codepage dieses Macs.
- **Nicht-bootfähige Formatierung & Laufwerkstools**: **FAT32 / exFAT / NTFS / UDF / ext2 / ext3 / ext4** (`GPT` / `MBR`), Clustergröße für FAT32, exFAT, NTFS und ext, **Schnell- / vollständige Formatierung** (Nullen), **Defekte-Blöcke-Prüfung** (1, 2 oder 4 Durchläufe: `0x55`, `0xAA`, `0xFF`, `0x00`), **Laufwerk als `.img` sichern**, **Prüfsummen (`MD5`, `SHA-1`, `SHA-256`, `SHA-512`)** mit Vergleich und Kopie.
- **38 UI-Sprachen & 2 Layouts**: Natives **Mac-Layout** und klassisches **Rufus-Layout**, RTL-Unterstützung und vollständige CLI.

---

## Voraussetzungen, Build & Tests

- **System**: macOS 13.0 (Ventura) oder neuer (Apple Silicon & Intel), **keine externen Abhängigkeiten**.

**Download:** `MUFFIN-1.1.0.zip` unter [Releases](https://github.com/alekjin/muffin/releases/latest) laden, entpacken und `MUFFIN.app` in „Programme“ verschieben. Die App ist nicht notarisiert, daher blockiert macOS den ersten Start: Systemeinstellungen → Datenschutz & Sicherheit → **Dennoch öffnen**, oder `xattr -dr com.apple.quarantine /Applications/MUFFIN.app` ausführen.

Aus dem Quellcode bauen:

```bash
git clone https://github.com/alekjin/muffin.git
cd muffin
./scripts/bundle.sh
open build/MUFFIN.app
swift test
```

## CLI (`muffin` / `muffin-cli`)

- `muffin list [--all]` — Wechseldatenträger auflisten
- `muffin inspect <image>` — Image-Partitionierung, OS und Kompression prüfen
- `muffin write <image> <diskN> [options]` — Boot-USB oder DD-Image schreiben (`--dd`, `--windows`, `--scheme`, `--fs`, `--cluster-size`, `--full-format`, `--bad-blocks`, `--label`, `--yes`)
- `muffin format <diskN> [options]` — Formatieren: FAT32 / exFAT / NTFS / UDF / ext2–4, oder FreeDOS (`--freedos`)
- `muffin check <diskN> [--passes 1|2|4] [--yes]` — Prüfung auf defekte Blöcke
- `muffin save <diskN> <output.img>` — Laufwerk als `.img` speichern
- `muffin hash <image>` — `MD5`, `SHA-1`, `SHA-256`, `SHA-512` berechnen
- `muffin unattend [windows options]` — Generierte `unattend.xml` ausgeben
- `muffin download [download options]` — Offizielle Windows-ISO herunterladen

## Unterschiede zu Rufus & Lizenz

Nicht unterstützt: Windows To Go (benötigt `bcdboot.exe`) und reine Windows-Host-WUE-Optionen. Für BIOS-Boot im ISO-Image-Modus bringt MUFFIN alle Syslinux- und GRUB-Versionen mit, die Rufus bei Bedarf herunterlädt (3,3 MB).  
Lizenziert unter **GPL v3.0** ([LICENSE](../LICENSE)); Details unter [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) und [LICENSES](../LICENSES).
