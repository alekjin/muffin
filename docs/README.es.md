<p align="center">
  <img src="../Resources/AppIcon.svg" width="96" height="96" alt="Logo de MUFFIN">
</p>

<h1 align="center">MUFFIN</h1>
<p align="center">
  <strong>Mac USB Flash &amp; Format INstaller</strong> — versión nativa de <a href="https://rufus.ie/">Rufus</a> para macOS, autónoma y sin Homebrew ni dependencias externas en tiempo de ejecución.
</p>

<p align="center">
  <a href="../README.md">English</a> |
  <a href="README.ko.md">한국어</a> |
  <a href="README.ja.md">日本語</a> |
  <a href="README.zh-Hans.md">简体中文</a> |
  <a href="README.zh-Hant.md">繁體中文</a> |
  <strong>Español</strong> |
  <a href="README.fr.md">Français</a> |
  <a href="README.de.md">Deutsch</a> |
  <a href="README.pt-BR.md">Português (Brasil)</a> |
  <a href="README.ru.md">Русский</a>
</p>

---

## Aspectos destacados (v1.1.0)

- **Cero dependencias externas (sin Homebrew)**: Incluye `wimlib 1.14.5` (`CWim`) y `ntfs-3g` (`CNTFS`) enlazados estáticamente, funcionando en cualquier macOS estándar sin `brew install wimlib`.
- **Binario Universal para macOS**: SwiftUI + `DiskArbitration` + `authopen` (`x86_64` y `arm64`, macOS 13+). La interfaz nunca se ejecuta como root; solo solicita autorización de administrador al abrir dispositivos de disco en bruto.
- **USB arrancable de Windows (FAT32 y NTFS)**:
  - **FAT32**: Divide automáticamente `install.wim` > 4 GiB mediante `CWim` integrado para arranque UEFI nativo.
  - **NTFS**: Formatea en NTFS con `CNTFS` integrado y escribe la partición `UEFI:NTFS` (y código BIOS MBR cuando se selecciona `MBR`).
- **Experiencia de usuario de Windows (`unattend.xml` + WinPE)**: Permite omitir TPM 2.0 / Arranque seguro / 4 GiB+ RAM, omitir cuenta Microsoft, crear cuenta local, desactivar telemetría, mantener discos internos sin conexión (`SanPolicy=4`), desactivar BitLocker automático, ajustes QoL, S-Mode, `SkuSiPolicy.p7b` e instalación desatendida.
- **Descarga oficial de ISO de Windows**: Descarga Windows 11 26H2 y Windows 10 22H2 (`x64` / `arm64`) desde Microsoft con coincidencia automática de idioma, reintento y copia de enlace válido por 24 h.
- **Modo DD e imágenes comprimidas**: Escritura directa en modo DD para Linux, BSD, Raspberry Pi y `.xz`, `.gz`, `.bz2`, `.zip` con descompresión en flujo.
- **Modo imagen ISO para Linux y persistencia**: Copia la ISO a FAT32 (UEFI y, con MBR, BIOS mediante el Syslinux/GRUB de la ISO), adapta la configuración de arranque a la nueva etiqueta y crea una partición persistente ext3 para Ubuntu / Debian Live. Las ISO híbridas siguen pudiendo escribirse en modo DD.
- **FreeDOS**: Unidad de arranque FreeDOS (FAT32, MBR) como en Rufus, con la distribución de teclado y la página de códigos de este Mac.
- **Formato no arrancable y utilidades de disco**: **FAT32 / exFAT / NTFS / UDF / ext2 / ext3 / ext4** (`GPT` / `MBR`), tamaño de clúster para FAT32, exFAT, NTFS y ext, **formato rápido o completo** (llenado con ceros), **comprobación de bloques defectuosos** (1, 2 o 4 pasadas: `0x55`, `0xAA`, `0xFF`, `0x00`), **guardar unidad como `.img`** y **sumas de comprobación (`MD5`, `SHA-1`, `SHA-256`, `SHA-512`)** con comparación y copia.
- **38 idiomas y doble diseño**: Diseño nativo **Mac** o clásico **Rufus**, soporte RTL y CLI completa.

---

## Requisitos, compilación y pruebas

- **Sistema**: macOS 13.0 (Ventura) o posterior (Apple Silicon e Intel), **sin dependencias externas**.

**Descarga:** obtén `MUFFIN-1.1.0.zip` en [Releases](https://github.com/alekjin/muffin/releases/latest), descomprímelo y mueve `MUFFIN.app` a Aplicaciones. La app no está notarizada, así que macOS bloquea el primer inicio: ve a Ajustes del Sistema → Privacidad y seguridad → **Abrir igualmente**, o ejecuta `xattr -dr com.apple.quarantine /Applications/MUFFIN.app`.

Compilar desde el código fuente:

```bash
git clone https://github.com/alekjin/muffin.git
cd muffin
./scripts/bundle.sh
open build/MUFFIN.app
swift test
```

## CLI (`muffin` / `muffin-cli`)

- `muffin list [--all]` — Listar unidades extraíbles
- `muffin inspect <image>` — Inspeccionar particiones, SO y compresión de la imagen
- `muffin write <image> <diskN> [options]` — Crear USB arrancable o DD (`--dd`, `--windows`, `--scheme`, `--fs`, `--cluster-size`, `--full-format`, `--bad-blocks`, `--label`, `--yes`)
- `muffin format <diskN> [options]` — Formatear como FAT32 / exFAT / NTFS / UDF / ext2–4, o FreeDOS (`--freedos`)
- `muffin check <diskN> [--passes 1|2|4] [--yes]` — Buscar bloques defectuosos
- `muffin save <diskN> <output.img>` — Guardar disco en archivo `.img`
- `muffin hash <image>` — Calcular `MD5`, `SHA-1`, `SHA-256` y `SHA-512`
- `muffin unattend [windows options]` — Imprimir `unattend.xml` generado
- `muffin download [download options]` — Descargar ISO oficial de Microsoft

## Diferencias con Rufus y licencia

No incluye Windows To Go (requiere `bcdboot.exe`) ni opciones WUE exclusivas de Windows. Para el arranque BIOS en modo imagen ISO, MUFFIN incluye todas las versiones de Syslinux y GRUB que Rufus descarga cuando hace falta (3,3 MB).  
Licencia **GPL v3.0** ([LICENSE](../LICENSE)); consulte [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) y [LICENSES](../LICENSES).
