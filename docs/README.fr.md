<p align="center">
  <img src="../Resources/AppIcon.svg" width="96" height="96" alt="Logo MUFFIN">
</p>

<h1 align="center">MUFFIN</h1>
<p align="center">
  <strong>Mac USB Flash &amp; Format INstaller</strong> — portage natif de <a href="https://rufus.ie/">Rufus</a> pour macOS, autonome et sans Homebrew ni dépendance externe.
</p>

<p align="center">
  <a href="../README.md">English</a> |
  <a href="README.ko.md">한국어</a> |
  <a href="README.ja.md">日本語</a> |
  <a href="README.zh-Hans.md">简体中文</a> |
  <a href="README.zh-Hant.md">繁體中文</a> |
  <a href="README.es.md">Español</a> |
  <strong>Français</strong> |
  <a href="README.de.md">Deutsch</a> |
  <a href="README.pt-BR.md">Português (Brasil)</a> |
  <a href="README.ru.md">Русский</a>
</p>

---

## Points forts (v1.1.0)

- **Zéro dépendance externe (sans Homebrew)** : `wimlib 1.14.5` (`CWim`) et `ntfs-3g` (`CNTFS`) sont intégrés et liés statiquement, sans `brew install wimlib`.
- **Binaire macOS universel** : SwiftUI + `DiskArbitration` + `authopen` (`x86_64` & `arm64`, macOS 13+). L'interface ne s'exécute jamais en root ; l'authentification administrateur n'est demandée que pour l'accès brut au disque.
- **Clé USB Windows bootable (FAT32 & NTFS)** :
  - **FAT32** : Découpe automatiquement `install.wim` > 4 Gio via `CWim` intégré pour un démarrage UEFI natif.
  - **NTFS** : Formate en NTFS avec `CNTFS` et installe la partition `UEFI:NTFS` (plus le code de démarrage BIOS en mode `MBR`).
- **Personnalisation Windows (`unattend.xml` + WinPE)** : Contournement TPM 2.0 / Secure Boot / 4 Gio+ RAM, suppression du compte Microsoft obligatoire, création d'un compte local, désactivation de la télémétrie, disques internes hors ligne (`SanPolicy=4`), désactivation BitLocker automatique, optimisations QoL, mode S, `SkuSiPolicy.p7b` et installation silencieuse.
- **Téléchargement officiel d'ISO Windows** : Windows 11 26H2 & Windows 10 22H2 (`x64` / `arm64`) depuis Microsoft avec détection automatique de la langue, réessai et copie du lien 24 h.
- **Mode DD & images compressées** : Écriture brute pour Linux, BSD, Raspberry Pi et décompression en flux de `.xz`, `.gz`, `.bz2`, `.zip`.
- **Mode image ISO pour Linux & persistance** : copie de l'ISO sur FAT32 (UEFI et, en MBR, BIOS via le Syslinux/GRUB de l'ISO), adaptation de la configuration de démarrage au nouveau label et partition persistante ext3 pour Ubuntu / Debian Live. Les ISO hybrides restent inscriptibles en mode DD.
- **FreeDOS** : clé de démarrage FreeDOS (FAT32, MBR) comme dans Rufus, avec la disposition de clavier et la page de codes de ce Mac.
- **Formatage non bootable & utilitaires disque** : **FAT32 / exFAT / NTFS / UDF / ext2 / ext3 / ext4** (`GPT` / `MBR`), taille de cluster pour FAT32, exFAT, NTFS et ext, **formatage rapide / complet** (mise à zéro), **contrôle des blocs défectueux** (1, 2 ou 4 passes : `0x55`, `0xAA`, `0xFF`, `0x00`), **sauvegarde en `.img`**, et **sommes de contrôle (`MD5`, `SHA-1`, `SHA-256`, `SHA-512`)** avec comparaison et copie.
- **38 langues & double présentation** : **Disposition Mac** ou **Rufus**, support RTL et CLI complète.

---

## Prérequis, compilation et tests

- **Système** : macOS 13.0 (Ventura) ou ultérieur (Apple Silicon & Intel), **sans aucune dépendance externe**.

**Téléchargement :** récupérez `MUFFIN-1.1.0.zip` dans [Releases](https://github.com/alekjin/muffin/releases/latest), décompressez-le et placez `MUFFIN.app` dans Applications. L'app n'est pas notarisée, macOS bloque donc le premier lancement : Réglages Système → Confidentialité et sécurité → **Ouvrir quand même**, ou exécutez `xattr -dr com.apple.quarantine /Applications/MUFFIN.app`.

Compiler depuis les sources :

```bash
git clone https://github.com/alekjin/muffin.git
cd muffin
./scripts/bundle.sh
open build/MUFFIN.app
swift test
```

## Ligne de commande (`muffin` / `muffin-cli`)

- `muffin list [--all]` — Lister les lecteurs amovibles
- `muffin inspect <image>` — Analyser le format, l'OS et la compression d'une image
- `muffin write <image> <diskN> [options]` — Écrire une image bootable ou DD (`--dd`, `--windows`, `--scheme`, `--fs`, `--cluster-size`, `--full-format`, `--bad-blocks`, `--label`, `--yes`)
- `muffin format <diskN> [options]` — Formater en FAT32 / exFAT / NTFS / UDF / ext2–4, ou FreeDOS (`--freedos`)
- `muffin check <diskN> [--passes 1|2|4] [--yes]` — Vérifier les blocs défectueux
- `muffin save <diskN> <output.img>` — Sauvegarder un lecteur vers `.img`
- `muffin hash <image>` — Calculer `MD5`, `SHA-1`, `SHA-256`, `SHA-512`
- `muffin unattend [windows options]` — Afficher le `unattend.xml` généré
- `muffin download [download options]` — Télécharger une ISO officielle Windows

## Différences avec Rufus et licence

Ne prend pas en charge Windows To Go (`bcdboot.exe`) ni les options WUE propres à un hôte Windows. Pour le démarrage BIOS en mode image ISO, MUFFIN embarque toutes les versions de Syslinux et GRUB que Rufus télécharge au besoin (3,3 Mo).  
Sous licence **GPL v3.0** ([LICENSE](../LICENSE)) ; voir [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) et [LICENSES](../LICENSES).
