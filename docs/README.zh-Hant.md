<p align="center">
  <img src="../Resources/AppIcon.svg" width="96" height="96" alt="MUFFIN 標誌">
</p>

<h1 align="center">MUFFIN</h1>
<p align="center">
  <strong>Mac USB Flash &amp; Format INstaller</strong> — 無須 Homebrew 或外部執行期相依套件，可在原生 macOS 上獨立執行的 <a href="https://rufus.ie/">Rufus</a> 原生 macOS 移植版。
</p>

<p align="center">
  <a href="../README.md">English</a> |
  <a href="README.ko.md">한국어</a> |
  <a href="README.ja.md">日本語</a> |
  <a href="README.zh-Hans.md">简体中文</a> |
  <strong>繁體中文</strong> |
  <a href="README.es.md">Español</a> |
  <a href="README.fr.md">Français</a> |
  <a href="README.de.md">Deutsch</a> |
  <a href="README.pt-BR.md">Português (Brasil)</a> |
  <a href="README.ru.md">Русский</a>
</p>

---

## 主要特色 (v1.1.1)

- **零外部相依套件（不依賴 Homebrew）**：內建靜態連結的 `wimlib 1.14.5`（`CWim`）與 `ntfs-3g`（`CNTFS`），無須 `brew install wimlib` 即可在純淨 macOS 上完整運作。
- **Universal macOS 通用二進位檔**：SwiftUI + `DiskArbitration` + `authopen`（`x86_64` 與 `arm64`，macOS 13+）。GUI 不以 root 權限執行，僅於寫入原始區塊裝置時請求管理員授權。
- **Windows 開機隨身碟（FAT32 & NTFS）**：
  - **FAT32**：透過內建 `CWim` 自動分割超過 4 GiB 的 `install.wim`，直接建立 UEFI 開機磁碟。
  - **NTFS**：透過內建 `CNTFS` 格式化 NTFS 並寫入 `UEFI:NTFS` 開機磁區（選擇 `MBR` 時同步寫入 BIOS 引導程式碼）。
- **Windows 使用者體驗（`unattend.xml` + WinPE）**：支援略過 TPM 2.0 / 安全開機 / 4 GiB+ 記憶體檢查、跳過 Microsoft 帳戶需求、建立本機帳戶、停用資料收集、離線內部磁碟（`SanPolicy=4`）、停用自動 BitLocker、QoL 調整、S-Mode、`SkuSiPolicy.p7b` 與無人值守安裝。
- **官方 Windows ISO 下載**：內建 Microsoft 目錄下載流程（Windows 11 26H2 / Windows 10 22H2，`x64` / `arm64`），自動符合系統語言並支援重試與複製 24 小時下載連結。
- **DD 原始寫入與壓縮映像串流解壓**：支援 `.img` / `.iso` / `.dmg` 及 `.xz`、`.gz`、`.bz2`、`.zip` 串流解壓寫入。
- **Linux ISO 映像模式與永久儲存**：將 ISO 複製到 FAT32（UEFI；選擇 MBR 時亦可透過 ISO 內建的 Syslinux/GRUB 支援 BIOS），依新磁碟區標籤修正開機設定，並可為 Ubuntu / Debian Live 建立 ext3 永久分割區。混合 ISO 仍可使用 DD 模式寫入。
- **FreeDOS**：與 Rufus 相同的 FreeDOS 開機碟（FAT32，MBR），並使用此 Mac 的鍵盤配置與字碼頁。
- **非開機格式化與磁碟公用程式**：支援 **FAT32 / exFAT / NTFS / UDF / ext2 / ext3 / ext4**（`GPT` / `MBR`）、FAT32、exFAT、NTFS 與 ext 叢集大小選擇、**快速 / 完整格式化**（填零）、**壞軌檢查**（1 / 2 / 4 次 `0x55`、`0xAA`、`0xFF`、`0x00` 讀寫驗證）、**將磁碟儲存為 `.img`**，以及 **雜湊值計算（`MD5`、`SHA-1`、`SHA-256`、`SHA-512`）與比對驗證**。
- **38 種介面語言與雙版面**：可切換 **Mac 版面** 與經典 **Rufus 版面**，含 RTL 語言支援與完整 CLI 工具。

---

## 安裝、建置與測試

- **需求**：macOS 13.0 (Ventura) 以上（Apple Silicon 與 Intel 通用），**無外部套件需求**。

**下載：** 從 [Releases](https://github.com/alekjin/muffin/releases/latest) 取得 `MUFFIN-1.1.1.zip`，解壓縮後將 `MUFFIN.app` 移到「應用程式」。此 App 未經公證，首次啟動會被 macOS 阻擋：前往 系統設定 → 隱私權與安全性 → **強制打開**，或執行 `xattr -dr com.apple.quarantine /Applications/MUFFIN.app`。

從原始碼建置：

```bash
git clone https://github.com/alekjin/muffin.git
cd muffin
./scripts/bundle.sh
open build/MUFFIN.app
swift test
```

## CLI 命令列（`muffin` / `muffin-cli`）

- `muffin list [--all]` — 列出可卸除式磁碟
- `muffin inspect <image>` — 檢視映像分割結構、OS 資訊與壓縮格式
- `muffin write <image> <diskN> [options]` — 建立開機碟或 DD 寫入（`--dd`, `--windows`, `--scheme`, `--fs`, `--cluster-size`, `--full-format`, `--bad-blocks`, `--label`, `--yes`）
- `muffin format <diskN> [options]` — 格式化為 FAT32 / exFAT / NTFS / UDF / ext2–4，或 FreeDOS（`--freedos`）
- `muffin check <diskN> [--passes 1|2|4] [--yes]` — 壞軌檢查
- `muffin save <diskN> <output.img>` — 將磁碟存為 `.img`
- `muffin hash <image>` — 計算 `MD5` / `SHA-1` / `SHA-256` / `SHA-512`
- `muffin unattend [windows options]` — 輸出 `unattend.xml`
- `muffin download [download options]` — 下載官方 Windows ISO

## 與 Rufus 差異及授權條款

目前不支援 Windows To Go（需 Windows `bcdboot.exe`）以及僅限 Windows 主機的離線登錄檔設定。ISO 映像模式下 BIOS 開機所需的各版本 Syslinux 與 GRUB（即 Rufus 依需求下載的檔案，共 3.3 MB）已全部內建於 MUFFIN。  
採用 **GPL v3.0** 授權（[LICENSE](../LICENSE)），第三方授權請參閱 [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) 與 [LICENSES](../LICENSES)。
