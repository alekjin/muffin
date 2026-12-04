<p align="center">
  <img src="../Resources/AppIcon.svg" width="96" height="96" alt="Логотип MUFFIN">
</p>

<h1 align="center">MUFFIN</h1>
<p align="center">
  <strong>Mac USB Flash &amp; Format INstaller</strong> — нативный порт <a href="https://rufus.ie/">Rufus</a> для macOS, работающий полностью автономно без Homebrew и сторонних зависимостей.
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
  <a href="README.pt-BR.md">Português (Brasil)</a> |
  <strong>Русский</strong>
</p>

---

## Основные возможности (v1.1.1)

- **Без Homebrew и внешних зависимостей**: Встроенные статически слинкованные `wimlib 1.14.5` (`CWim`) и `ntfs-3g` (`CNTFS`) работают на стандартной macOS без `brew install wimlib`.
- **Универсальный бинарный файл macOS**: SwiftUI + `DiskArbitration` + `authopen` (`x86_64` и `arm64`, macOS 13+). Интерфейс не запускается от root; права администратора запрашиваются только при записи на блочное устройство.
- **Загрузочная флешка Windows (FAT32 и NTFS)**:
  - **FAT32**: Автоматически разбивает `install.wim` > 4 ГиБ через встроенный `CWim` для нативной загрузки UEFI.
  - **NTFS**: Форматирует в NTFS через `CNTFS` и записывает раздел `UEFI:NTFS` (а при выборе `MBR` — загрузочный код BIOS).
- **Настройка Windows (`unattend.xml` + WinPE)**: Обход TPM 2.0 / Secure Boot / 4 ГиБ+ ОЗУ, пропуск учётной записи Microsoft, создание локальной учётной записи, отключение телеметрии, скрытие внутренних дисков (`SanPolicy=4`), отключение авто-BitLocker, QoL-твики, S-Mode, `SkuSiPolicy.p7b` и автоматическая установка.
- **Загрузка официальных ISO Windows**: Windows 11 26H2 и Windows 10 22H2 (`x64` / `arm64`) с серверов Microsoft, автоподбор языка, повтор попытки и копирование ссылки (действует 24 часа).
- **Режим DD и сжатые образы**: Прямая запись образов Linux, BSD, Raspberry Pi, включая потоковую распаковку `.xz`, `.gz`, `.bz2`, `.zip`.
- **Режим ISO-образа для Linux и постоянный раздел**: копирование ISO на FAT32 (UEFI, а при MBR и BIOS через Syslinux/GRUB самого ISO), исправление конфигурации загрузки под новую метку и постоянный раздел ext3 для Ubuntu / Debian Live. Гибридные ISO по-прежнему можно записать в режиме DD.
- **FreeDOS**: загрузочный диск FreeDOS (FAT32, MBR), как в Rufus, с раскладкой клавиатуры и кодовой страницей этого Mac.
- **Незагрузочное форматирование и проверка дисков**: **FAT32 / exFAT / NTFS / UDF / ext2 / ext3 / ext4** (`GPT` / `MBR`), размер кластера для FAT32, exFAT, NTFS и ext, **быстрое / полное форматирование** (заполнение нулями), **проверка сбойных блоков** (1, 2 или 4 прохода: `0x55`, `0xAA`, `0xFF`, `0x00`), **сохранение диска в `.img`** и **контрольные суммы (`MD5`, `SHA-1`, `SHA-256`, `SHA-512`)** со сравнением и копированием.
- **38 языков и два макета интерфейса**: **Макет Mac** и классический **макет Rufus**, поддержка RTL и полноценный CLI.

---

## Требования, сборка и тестирование

- **ОС**: macOS 13.0 (Ventura) или новее (Apple Silicon и Intel), **без внешних зависимостей**.

**Скачать:** загрузите `MUFFIN-1.1.1.zip` со страницы [Releases](https://github.com/alekjin/muffin/releases/latest), распакуйте и переместите `MUFFIN.app` в «Программы». Приложение не нотаризовано, поэтому macOS блокирует первый запуск: Системные настройки → Конфиденциальность и безопасность → **Всё равно открыть**, или выполните `xattr -dr com.apple.quarantine /Applications/MUFFIN.app`.

Сборка из исходников:

```bash
git clone https://github.com/alekjin/muffin.git
cd muffin
./scripts/bundle.sh
open build/MUFFIN.app
swift test
```

## CLI (`muffin` / `muffin-cli`)

- `muffin list [--all]` — Список съёмных дисков
- `muffin inspect <image>` — Анализ структуры, ОС и сжатия образа
- `muffin write <image> <diskN> [options]` — Запись загрузочного или DD-образа (`--dd`, `--windows`, `--scheme`, `--fs`, `--cluster-size`, `--full-format`, `--bad-blocks`, `--label`, `--yes`)
- `muffin format <diskN> [options]` — Форматирование в FAT32 / exFAT / NTFS / UDF / ext2–4 или FreeDOS (`--freedos`)
- `muffin check <diskN> [--passes 1|2|4] [--yes]` — Проверка сбойных блоков
- `muffin save <diskN> <output.img>` — Сохранение диска в файл `.img`
- `muffin hash <image>` — Вычисление `MD5`, `SHA-1`, `SHA-256`, `SHA-512`
- `muffin unattend [windows options]` — Вывод сгенерированного `unattend.xml`
- `muffin download [download options]` — Скачивание официального ISO Windows

## Отличия от Rufus и лицензия

Не поддерживаются Windows To Go (требует `bcdboot.exe`) и параметры WUE только для хоста Windows. Для загрузки BIOS в режиме ISO-образа MUFFIN содержит все версии Syslinux и GRUB, которые Rufus скачивает при необходимости (3,3 МБ).  
Лицензия **GPL v3.0** ([LICENSE](../LICENSE)); подробнее см. [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) и [LICENSES](../LICENSES).
