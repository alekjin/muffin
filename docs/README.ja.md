<p align="center">
  <img src="../Resources/AppIcon.svg" width="96" height="96" alt="MUFFIN ロゴ">
</p>

<h1 align="center">MUFFIN</h1>
<p align="center">
  <strong>Mac USB Flash &amp; Format INstaller</strong> — Homebrew や外部ランタイム依存なしで標準 macOS 上でそのまま動作する <a href="https://rufus.ie/">Rufus</a> のネイティブ macOS 移植版です。
</p>

<p align="center">
  <a href="../README.md">English</a> |
  <a href="README.ko.md">한국어</a> |
  <strong>日本語</strong> |
  <a href="README.zh-Hans.md">简体中文</a> |
  <a href="README.zh-Hant.md">繁體中文</a> |
  <a href="README.es.md">Español</a> |
  <a href="README.fr.md">Français</a> |
  <a href="README.de.md">Deutsch</a> |
  <a href="README.pt-BR.md">Português (Brasil)</a> |
  <a href="README.ru.md">Русский</a>
</p>

---

## 主な特徴 (v1.1.0)

- **Homebrew 不要の完全スタンドアロン**: `wimlib 1.14.5`（`CWim`）と `ntfs-3g`（`CNTFS`）を内蔵静的リンクしているため、`brew install wimlib` なしで素の macOS で動作します。
- **Universal macOS バイナリ**: SwiftUI + `DiskArbitration` + `authopen`（`x86_64` / `arm64`、macOS 13+）。アプリ全体を root で起動せず、生ディスクへの書き込み時のみ管理者認証を行います。
- **Windows 起動ディスク作成 (FAT32 & NTFS)**:
  - **FAT32**: 4 GiB を超える `install.wim` を内蔵 `CWim` で自動分割し、UEFI 起動 USB を作成します。
  - **NTFS**: 内蔵 `CNTFS` で NTFS フォーマットし、GPT では `UEFI:NTFS` EFI パーティションを作成、MBR では BIOS ブートコードも書き込みます。
- **Windows ユーザーエクスペリエンス (`unattend.xml` + WinPE)**:
  - TPM 2.0 / セキュアブート / 4 GiB+ RAM 要件回避、Microsoft アカウント必須化スキップ、ローカルアカウント作成、データ収集無効化、内蔵ドライブのオフライン化（`SanPolicy=4`）、BitLocker 自動暗号化無効化、QoL 調整、S-Mode、`SkuSiPolicy.p7b` 適用、サイレントインストールに対応。
- **Microsoft 公式 Windows ISO ダウンロード**: Windows 11 26H2 / Windows 10 22H2（`x64` / `arm64`）を macOS 言語自動一致・再試行・24 時間有効 URL コピー付きで取得可能。
- **DD モード & 圧縮イメージ展開**: `.img` / `.iso` / `.dmg` に加え、`.xz`、`.gz`、`.bz2`、`.zip` をストリーミング展開しながら直接書き込みます。
- **Linux 向け ISO イメージモード & 永続領域**: ISO を FAT32 にコピー（UEFI。MBR では ISO 内の Syslinux/GRUB で BIOS 起動も可能）、新しいボリュームラベルに合わせて起動設定を修正し、Ubuntu / Debian Live 用の ext3 永続パーティションも作成できます。ハイブリッド ISO は引き続き DD モードでも書き込めます。
- **FreeDOS**: Rufus と同じ FreeDOS 起動ドライブ（FAT32、MBR）。この Mac のキーボード配列とコードページを使います。
- **非起動フォーマット & ディスク診断ツール**:
  - **FAT32 / exFAT / NTFS / UDF / ext2 / ext3 / ext4**（`GPT` / `MBR`）、FAT32・exFAT・NTFS・ext のクラスターサイズ選択。
  - **クイックフォーマット / フルフォーマット**（ゼロフィル）、**不良ブロック検査**（1 / 2 / 4 パス：`0x55`、`0xAA`、`0xFF`、`0x00`）、**`.img` へのバックアップ**、**ハッシュ計算（`MD5`、`SHA-1`、`SHA-256`、`SHA-512`）および一致検証・コピー**。
- **38 言語対応 & 2 種類のレイアウト**: **Mac レイアウト** とクラシック **Rufus レイアウト** を切り替え可能（RTL 言語を含む 38 言語対応 + CLI）。

---

## 動作要件とビルド方法

- **OS**: macOS 13.0 (Ventura) 以降、Apple Silicon (`arm64`) / Intel (`x86_64`)
- **外部依存**: **なし。** macOS 標準機能と内蔵ライブラリのみで完結します。

**ダウンロード:** [Releases](https://github.com/alekjin/muffin/releases/latest) から `MUFFIN-1.1.0.zip` を入手して展開し、`MUFFIN.app` をアプリケーションフォルダへ移動します。公証されていないため初回起動時に macOS がブロックします。システム設定 → プライバシーとセキュリティ → **このまま開く**、または `xattr -dr com.apple.quarantine /Applications/MUFFIN.app` を実行してください。

ソースからビルド:

```bash
git clone https://github.com/alekjin/muffin.git
cd muffin
./scripts/bundle.sh
open build/MUFFIN.app
swift test
```

## CLI コマンド (`muffin` / `muffin-cli`)

- `muffin list [--all]` — リムーバブルドライブ一覧表示
- `muffin inspect <image>` — イメージ構成・OS 情報・圧縮形式を表示
- `muffin write <image> <diskN> [options]` — 起動用または DD イメージ書き込み（`--dd`, `--windows`, `--scheme`, `--fs`, `--cluster-size`, `--full-format`, `--bad-blocks`, `--label`, `--yes`）
- `muffin format <diskN> [options]` — FAT32 / exFAT / NTFS / UDF / ext2–4、または FreeDOS（`--freedos`）でフォーマット
- `muffin check <diskN> [--passes 1|2|4] [--yes]` — 不良ブロック検査
- `muffin save <diskN> <output.img>` — ドライブを `.img` ファイルに保存
- `muffin hash <image>` — `MD5` / `SHA-1` / `SHA-256` / `SHA-512` を計算
- `muffin unattend [windows options]` — `unattend.xml` を出力
- `muffin download [download options]` — Microsoft 公式 ISO をダウンロード

## Rufus との比較・ライセンス

Windows の Rufus に比べ、Windows To Go（`bcdboot.exe` 必須）と Windows ホスト専用 WUE 設定は非対応です。ISO イメージモードの BIOS 起動に必要な Syslinux・GRUB の各バージョン（Rufus が必要に応じてダウンロードするファイル、計 3.3 MB）はすべて MUFFIN に内蔵されています。
ライセンスは **GPL v3.0**（[LICENSE](../LICENSE)）であり、詳細は [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) と [LICENSES](../LICENSES) を参照してください。
