<p align="center">
  <img src="../Resources/AppIcon.svg" width="96" height="96" alt="Logotipo do MUFFIN">
</p>

<h1 align="center">MUFFIN</h1>
<p align="center">
  <strong>Mac USB Flash &amp; Format INstaller</strong> — porte nativo do <a href="https://rufus.ie/">Rufus</a> para macOS, independente e sem Homebrew ou dependências externas.
</p>

<p align="center">
  <a href="../README.md">English</a> |
  <a href="README.ko.md">한국어</a> |
  <a href="README.ja.md">日本語</a> |
  <a href="README.zh-Hans.md">简体中文</a> |
  <a href="README.zh-Hant.md">繁體中文</a> |
  <a href="README.es.md">Español</a> |
  <a href="README.fr.md">Français</a> |
  <a href="README.de.md">Deutsch</a> |
  <strong>Português (Brasil)</strong> |
  <a href="README.ru.md">Русский</a>
</p>

---

## Destaques (v1.1.0)

- **Zero dependências externas (sem Homebrew)**: Inclui `wimlib 1.14.5` (`CWim`) e `ntfs-3g` (`CNTFS`) ligados estaticamente, rodando em qualquer macOS padrão sem `brew install wimlib`.
- **Binário Universal macOS**: SwiftUI + `DiskArbitration` + `authopen` (`x86_64` e `arm64`, macOS 13+). A interface nunca roda como root; solicita senha de administrador apenas ao gravar no dispositivo bruto.
- **USB inicializável do Windows (FAT32 e NTFS)**:
  - **FAT32**: Divide `install.wim` > 4 GiB automaticamente via `CWim` integrado para boot UEFI nativo.
  - **NTFS**: Formata em NTFS com `CNTFS` e grava a partição `UEFI:NTFS` (e código BIOS em modo `MBR`).
- **Experiência do Usuário do Windows (`unattend.xml` + WinPE)**: Ignorar TPM 2.0 / Secure Boot / 4 GiB+ RAM, pular conta Microsoft, criar conta local, desativar telemetria, manter discos internos offline (`SanPolicy=4`), desativar BitLocker automático, ajustes QoL, S-Mode, `SkuSiPolicy.p7b` e instalação silenciosa.
- **Download oficial de ISO do Windows**: Windows 11 26H2 e Windows 10 22H2 (`x64` / `arm64`) direto da Microsoft com detecção de idioma, tentativa novamente e cópia de link válido por 24 h.
- **Modo DD e imagens compactadas**: Gravação direta em DD para Linux, BSD, Raspberry Pi e descompressão em streaming de `.xz`, `.gz`, `.bz2` e `.zip`.
- **Modo imagem ISO para Linux e persistência**: Copia a ISO para FAT32 (UEFI e, com MBR, BIOS pelo Syslinux/GRUB da ISO), ajusta a configuração de boot ao novo rótulo e cria uma partição persistente ext3 para Ubuntu / Debian Live. ISOs híbridas continuam podendo ser gravadas em modo DD.
- **FreeDOS**: Unidade de boot FreeDOS (FAT32, MBR) como no Rufus, com o layout de teclado e a página de código deste Mac.
- **Formatação não inicializável e utilitários**: **FAT32 / exFAT / NTFS / UDF / ext2 / ext3 / ext4** (`GPT` / `MBR`), tamanho de cluster para FAT32, exFAT, NTFS e ext, **formatação rápida / completa** (preenchimento com zeros), **verificação de blocos defeituosos** (1, 2 ou 4 passagens: `0x55`, `0xAA`, `0xFF`, `0x00`), **salvar unidade como `.img`** e **hashes (`MD5`, `SHA-1`, `SHA-256`, `SHA-512`)** com comparação e cópia.
- **38 idiomas e 2 layouts**: **Layout Mac** ou **Rufus**, suporte RTL e CLI completa.

---

## Requisitos, compilação e testes

- **Sistema**: macOS 13.0 (Ventura) ou superior (Apple Silicon e Intel), **sem dependências externas**.

**Download:** baixe `MUFFIN-1.1.0.zip` em [Releases](https://github.com/alekjin/muffin/releases/latest), descompacte e mova `MUFFIN.app` para Aplicativos. O app não é notarizado, então o macOS bloqueia a primeira abertura: Ajustes do Sistema → Privacidade e Segurança → **Abrir Mesmo Assim**, ou execute `xattr -dr com.apple.quarantine /Applications/MUFFIN.app`.

Compilar a partir do código-fonte:

```bash
git clone https://github.com/alekjin/muffin.git
cd muffin
./scripts/bundle.sh
open build/MUFFIN.app
swift test
```

## CLI (`muffin` / `muffin-cli`)

- `muffin list [--all]` — Listar unidades removíveis
- `muffin inspect <image>` — Inspecionar partições, sistema e compressão da imagem
- `muffin write <image> <diskN> [options]` — Criar USB bootável ou DD (`--dd`, `--windows`, `--scheme`, `--fs`, `--cluster-size`, `--full-format`, `--bad-blocks`, `--label`, `--yes`)
- `muffin format <diskN> [options]` — Formatar como FAT32 / exFAT / NTFS / UDF / ext2–4, ou FreeDOS (`--freedos`)
- `muffin check <diskN> [--passes 1|2|4] [--yes]` — Verificar blocos defeituosos
- `muffin save <diskN> <output.img>` — Salvar disco em `.img`
- `muffin hash <image>` — Calcular `MD5`, `SHA-1`, `SHA-256` e `SHA-512`
- `muffin unattend [windows options]` — Exibir `unattend.xml` gerado
- `muffin download [download options]` — Baixar ISO oficial da Microsoft

## Comparação com Rufus e licença

Não suporta Windows To Go (requer `bcdboot.exe`) nem opções WUE exclusivas de host Windows. Para o boot BIOS no modo imagem ISO, o MUFFIN inclui todas as versões de Syslinux e GRUB que o Rufus baixa quando necessário (3,3 MB).  
Licenciado sob **GPL v3.0** ([LICENSE](../LICENSE)); veja [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) e [LICENSES](../LICENSES).
