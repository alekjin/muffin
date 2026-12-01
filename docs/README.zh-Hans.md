<p align="center">
  <img src="../Resources/AppIcon.svg" width="96" height="96" alt="MUFFIN 徽标">
</p>

<h1 align="center">MUFFIN</h1>
<p align="center">
  <strong>Mac USB Flash &amp; Format INstaller</strong> — 无需 Homebrew 或任何第三方运行时依赖，可在原版 macOS 上独立运行的 <a href="https://rufus.ie/">Rufus</a> 原生 macOS 移植版。
</p>

<p align="center">
  <a href="../README.md">English</a> |
  <a href="README.ko.md">한국어</a> |
  <a href="README.ja.md">日本語</a> |
  <strong>简体中文</strong> |
  <a href="README.zh-Hant.md">繁體中文</a> |
  <a href="README.es.md">Español</a> |
  <a href="README.fr.md">Français</a> |
  <a href="README.de.md">Deutsch</a> |
  <a href="README.pt-BR.md">Português (Brasil)</a> |
  <a href="README.ru.md">Русский</a>
</p>

---

## 核心特性 (v1.1.0)

- **零外部依赖，脱离 Homebrew 运行**：内置静态链接的 `wimlib 1.14.5`（`CWim`）与 `ntfs-3g`（`CNTFS`），无需 `brew install wimlib` 或额外工具即可在纯净 macOS 上运行全部功能。
- **Universal macOS 应用**：基于 SwiftUI + `DiskArbitration` + `authopen` 构建（同时支持 `x86_64` 与 `arm64`，macOS 13+）。GUI 不以 root 权限启动，仅在打开原始块设备写入时请求管理员授权。
- **Windows 启动盘制作（FAT32 & NTFS）**：
  - **FAT32**：通过内置 `CWim` 自动拆分超过 4 GiB 的 `install.wim`，直接生成 UEFI 可启动 U 盘。
  - **NTFS**：通过内置 `CNTFS` 格式化 NTFS 分区并写入 `UEFI:NTFS` 引导分区（选择 `MBR` 时同步写入 BIOS 引导代码）。
- **Windows 用户体验（`unattend.xml` + WinPE）**：支持绕过 TPM 2.0 / 安全启动 / 4 GiB+ 内存检查、跳过微软账号要求、预建本地账户、禁用隐私数据收集、禁用内置磁盘联机（`SanPolicy=4`）、禁用自动 BitLocker、QoL 优化、S-Mode、`SkuSiPolicy.p7b` 及无人值守安装。
- **官方 Windows ISO 下载**：内置 Microsoft 目录下载流程，支持 Windows 11 26H2 与 Windows 10 22H2（`x64` / `arm64`），自动匹配系统语言并支持重试与复制 24 小时直链。
- **DD 原始写入与压缩镜像流式解压**：支持直接 DD 写入 `.img` / `.iso` / `.dmg`，并可流式解压写入 `.xz`、`.gz`、`.bz2`、`.zip` 镜像。
- **Linux ISO 镜像模式与持久化**：将 ISO 复制到 FAT32（UEFI；选择 MBR 时还可通过 ISO 自带的 Syslinux/GRUB 支持 BIOS），按新卷标修正引导配置，并可为 Ubuntu / Debian Live 创建 ext3 持久化分区。混合 ISO 仍可使用 DD 模式写入。
- **FreeDOS**：与 Rufus 相同的 FreeDOS 启动盘（FAT32，MBR），并使用此 Mac 的键盘布局与代码页。
- **非引导格式化与磁盘工具**：支持 **FAT32 / exFAT / NTFS / UDF / ext2 / ext3 / ext4**（`GPT` / `MBR`）、FAT32、exFAT、NTFS 与 ext 簇大小选择、**快速格式化 / 完全格式化**（填零）、**坏块检测**（1 / 2 / 4 轮读写校验：`0x55`、`0xAA`、`0xFF`、`0x00`）、**导出驱动器为 `.img`**，以及 **校验和计算（`MD5`、`SHA-1`、`SHA-256`、`SHA-512`）与哈希比对**。
- **38 种界面语言与双布局**：支持原生 **Mac 布局** 与经典 **Rufus 布局**，包含 RTL 语言支持与完整命令行工具。

---

## 安装、构建与测试

- **系统要求**：macOS 13.0 (Ventura) 或更高版本（Apple Silicon 与 Intel 通用），**无外部依赖**。

**下载：** 从 [Releases](https://github.com/alekjin/muffin/releases/latest) 获取 `MUFFIN-1.1.0.zip`，解压后将 `MUFFIN.app` 移到“应用程序”。此 App 未经公证，首次启动会被 macOS 阻止：前往 系统设置 → 隐私与安全性 → **仍要打开**，或运行 `xattr -dr com.apple.quarantine /Applications/MUFFIN.app`。

从源码构建：

```bash
git clone https://github.com/alekjin/muffin.git
cd muffin
./scripts/bundle.sh
open build/MUFFIN.app
swift test
```

## CLI 命令行（`muffin` / `muffin-cli`）

- `muffin list [--all]` — 列出可移动磁盘
- `muffin inspect <image>` — 检测镜像格式、系统信息与压缩类型
- `muffin write <image> <diskN> [options]` — 制作启动盘或 DD 写入（`--dd`, `--windows`, `--scheme`, `--fs`, `--cluster-size`, `--full-format`, `--bad-blocks`, `--label`, `--yes`）
- `muffin format <diskN> [options]` — 格式化为 FAT32 / exFAT / NTFS / UDF / ext2–4，或 FreeDOS（`--freedos`）
- `muffin check <diskN> [--passes 1|2|4] [--yes]` — 执行坏块检测
- `muffin save <diskN> <output.img>` — 将磁盘保存为 `.img`
- `muffin hash <image>` — 计算 `MD5` / `SHA-1` / `SHA-256` / `SHA-512`
- `muffin unattend [windows options]` — 输出生成的 `unattend.xml`
- `muffin download [download options]` — 下载官方 Windows ISO

## 与 Rufus 的差异说明及许可证

暂不支持 Windows To Go（依赖 Windows `bcdboot.exe`）以及仅限 Windows 主机的离线设置选项。ISO 镜像模式下的 BIOS 启动所需的 Syslinux 与 GRUB 各版本（即 Rufus 按需下载的文件，共 3.3 MB）已全部内置于 MUFFIN。  
本项目采用 **GPL v3.0** 协议（[LICENSE](../LICENSE)），第三方组件许可请参阅 [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) 与 [LICENSES](../LICENSES)。
