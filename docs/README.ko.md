<p align="center">
  <img src="../Resources/AppIcon.svg" width="96" height="96" alt="MUFFIN 로고">
</p>

<h1 align="center">MUFFIN</h1>
<p align="center">
  <strong>Mac USB Flash &amp; Format INstaller</strong> — Homebrew나 외부 런타임 의존성 없이 일반 macOS에서 바로 실행되는 <a href="https://rufus.ie/">Rufus</a> 네이티브 macOS 포트입니다.
</p>

<p align="center">
  <a href="../README.md">English</a> |
  <strong>한국어</strong> |
  <a href="README.ja.md">日本語</a> |
  <a href="README.zh-Hans.md">简体中文</a> |
  <a href="README.zh-Hant.md">繁體中文</a> |
  <a href="README.es.md">Español</a> |
  <a href="README.fr.md">Français</a> |
  <a href="README.de.md">Deutsch</a> |
  <a href="README.pt-BR.md">Português (Brasil)</a> |
  <a href="README.ru.md">Русский</a>
</p>

---

## 주요 특징 (v1.1.0)

- **Homebrew 없는 단독 실행 (Zero External Dependencies)**: `wimlib 1.14.5`(`CWim`)와 `ntfs-3g`(`CNTFS`)를 C 타깃으로 내장 정적 링크해, `brew install wimlib` 등 별도 설치 없이 순정 macOS에서 모든 기능이 동작합니다.
- **Universal macOS 바이너리**: SwiftUI + `DiskArbitration` + `authopen` 기반(`x86_64` & `arm64`, macOS 13+). GUI 전체를 root 권한으로 실행하지 않고 원시 디스크 쓰기 시에만 macOS 관리자 인증을 요청합니다.
- **Windows 부팅 USB 생성 (FAT32 & NTFS)**:
  - **FAT32**: 4 GiB를 초과하는 `install.wim`을 내장 `CWim`으로 자동 분할해 순정 UEFI 부팅 USB를 만듭니다.
  - **NTFS**: 내장 `CNTFS`로 NTFS 포맷 후 `UEFI:NTFS` EFI 파티션을 구성하며, `MBR` 선택 시 BIOS 부트 코드도 기록합니다.
- **Windows 사용자 경험(WUE) 자동화 (`unattend.xml` + WinPE)**:
  - TPM 2.0 / 보안 부팅 / 4 GiB+ RAM 검사 우회(`bypass-tpm`), Microsoft 온라인 계정 우회(`no-online-account`), 로컬 계정 생성(`user`), 데이터 수집 비활성화(`no-data-collection`), 내부 디스크 오프라인화(`offline-drives`), BitLocker 자동 암호화 비활성화(`disable-bitlocker`), QoL 트윅(`qol`), S-Mode(`s-mode`), `SkuSiPolicy.p7b`(`skusipolicy`), 무인 자동 설치(`silent`) 지원.
- **공식 Microsoft Windows ISO 다운로드**: Windows 11 26H2 / Windows 10 22H2(`x64` / `arm64`) 카탈로그 조회, Mac 언어 자동 매칭, 재시도 및 24시간 유효 URL 복사 지원.
- **DD 원시 기록 및 압축 이미지 스트리밍**: `.img`, `.iso`, `.dmg`뿐 아니라 `.xz`, `.gz`, `.bz2`, `.zip` 압축 이미지를 별도 임시 파일 없이 스트리밍 해제하며 DD 모드로 기록합니다.
- **Linux ISO 이미지 모드 & 영구 파티션**: ISO를 FAT32로 복사해 기록(UEFI, MBR 선택 시 ISO의 Syslinux/GRUB으로 BIOS 부팅도 지원)하고, 새 볼륨 레이블에 맞게 부팅 설정을 고치며, Ubuntu / Debian Live용 ext3 영구 파티션을 만듭니다. 하이브리드 ISO는 계속 DD 모드로도 기록할 수 있습니다.
- **FreeDOS**: Rufus와 같은 FreeDOS 부팅 드라이브(FAT32, MBR). 이 Mac의 키보드 배열과 코드 페이지를 사용합니다.
- **부팅 불가 포맷 및 디스크 점검 도구**:
  - **FAT32 / exFAT / NTFS / UDF / ext2 / ext3 / ext4**(`GPT` / `MBR`) 포맷, FAT32 / exFAT / NTFS / ext 클러스터 크기 선택.
  - **빠른 포맷 / 전체 포맷**(0으로 채우기), **배드 블록 검사**(1 / 2 / 4회 `0x55`, `0xAA`, `0xFF`, `0x00` 쓰기·검증), **드라이브를 `.img`로 저장**, **체크섬 계산(`MD5`, `SHA-1`, `SHA-256`, `SHA-512`) + 예상 해시 일치 비교 및 복사**.
- **38개 언어 & 2가지 UI 레이아웃**: 네이티브 **Mac 레이아웃**과 클래식 **Rufus 레이아웃** 전환, 아랍어/히브리어/페르시아어 RTL 포함한 38개 UI 언어 및 전체 CLI 제공.

---

## 시스템 요구 사항 및 빌드

- **OS**: macOS 13.0 (Ventura) 이상, Apple Silicon (`arm64`) 및 Intel (`x86_64`) 지원
- **외부 의존성**: **없음.** macOS 기본 프레임워크(`/usr/lib/libcompression.dylib`, `/usr/bin/gunzip`, `/usr/bin/bunzip2`, `/usr/bin/unzip`, `hdiutil`, `diskutil`, `authopen`)와 내장 C 라이브러리(`CNTFS`, `CWim`, `CMuffin`)만 사용합니다.

### Universal `.app` 번들 빌드

**다운로드:** [Releases](https://github.com/alekjin/muffin/releases/latest)에서 `MUFFIN-1.1.0.zip`을 받아 압축을 풀고 `MUFFIN.app`을 응용 프로그램 폴더로 옮기세요. 공증(notarization)되지 않은 앱이라 첫 실행 때 macOS가 막습니다. 시스템 설정 → 개인정보 보호 및 보안 → **그래도 열기**를 누르거나 `xattr -dr com.apple.quarantine /Applications/MUFFIN.app`를 실행하세요.

소스에서 빌드:

```bash
git clone https://github.com/alekjin/muffin.git
cd muffin
./scripts/bundle.sh
open build/MUFFIN.app
```

`scripts/bundle.sh`는 GUI(`MUFFIN`)와 CLI(`build/MUFFIN.app/Contents/MacOS/muffin-cli`)가 모두 포함된 Universal `build/MUFFIN.app`(`x86_64 arm64`)을 생성합니다.

### 테스트 실행

```bash
swift test
```

> 48개 단위·통합 테스트(`DownloadTests`, `HelperTests`, `IntegrationTests`, `LocalizationTests`, `UnattendTests`)는 실제 USB 없이 가상 `hdiutil` 스파스 디스크 이미지로 동작하며, Homebrew 없는 `PATH`에서도 모두 통과합니다.

---

## CLI 사용법 (`muffin` / `muffin-cli`)

```bash
swift build --product muffin
# 또는 앱 번들 내 CLI 직접 실행:
build/MUFFIN.app/Contents/MacOS/muffin-cli --help
```

| 명령어 | 설명 |
| --- | --- |
| `muffin list [--all]` | 이동식 드라이브 목록 표시 (`--all`: 외장 HDD/SSD 포함) |
| `muffin inspect <image>` | 이미지의 파티션 구조, OS 정보, 압축 형식 분석 |
| `muffin write <image> <diskN> [options]` | 부팅 USB 또는 DD 이미지 기록 (**`diskN` 초기화**) |
| `muffin format <diskN> [options]` | FAT32 / exFAT / NTFS / UDF / ext2–4 또는 FreeDOS(`--freedos`) 포맷 (**`diskN` 초기화**) |
| `muffin check <diskN> [options]` | 1 / 2 / 4회 패스 배드 블록 검사 (**`diskN` 초기화**) |
| `muffin save <diskN> <output.img>` | 드라이브 전체를 `.img` 파일로 백업 |
| `muffin hash <image>` | `MD5`, `SHA-1`, `SHA-256`, `SHA-512` 해시 계산 |
| `muffin unattend [windows options]` | 생성된 `unattend.xml` 출력 |
| `muffin download [download options]` | Microsoft 공식 Windows ISO 다운로드 |

---

## Rufus와의 기능 비교

| 기능 | Rufus (Windows) | MUFFIN (macOS) |
| --- | :---: | :---: |
| Windows ISO / ESD 부팅 USB 생성 | 지원 | 지원 |
| FAT32 4 GiB 초과 `install.wim` 자동 분할 | 지원 (`wimlib`) | 지원 (내장 `CWim`, Homebrew 불필요) |
| NTFS + `UEFI:NTFS` 부트로더 | 지원 | 지원 (내장 `CNTFS` + `uefi-ntfs.img`) |
| MBR BIOS 부트 코드 기록 | 지원 | 지원 |
| Windows 사용자 경험 (`unattend.xml` + WinPE) | 지원 | 지원 |
| 공식 Windows ISO 다운로드 | 지원 (Fido) | 지원 (내장 카탈로그 클라이언트) |
| DD 원시 기록 + `.xz`/`.gz`/`.bz2`/`.zip` 압축 해제 | 지원 | 지원 |
| 부팅 불가 포맷 (`FAT32`, `exFAT`, `NTFS`, `UDF`, `ext2`, `ext3`, `ext4`) + FreeDOS | 지원 | 지원 |
| 클러스터 크기 & 빠른/전체 포맷(0 채우기) | 지원 | 지원 |
| 배드 블록 검사 (1 / 2 / 4회) | 지원 | 지원 |
| `.img` 백업 & 해시 계산/검증 | 지원 | 지원 |
| 38개 다국어 UI + RTL + CLI | GUI 전용 | GUI (Mac/Rufus 레이아웃) + CLI |
| 리눅스 ISO 이미지 모드(파일 복사, 레이블 보정) + 영구 파티션 | 지원 | 지원 |
| ISO 이미지 모드 BIOS 부팅 (ISO 버전에 맞는 Syslinux / GRUB) | 지원 (해당 버전 다운로드) | 지원 (Rufus가 제공하는 모든 버전 내장, 3.3 MB) |
| Windows To Go | 지원 | 미지원 (`bcdboot.exe` 필요) |
| Windows 호스트 전용 WUE 옵션 (현재 PC 설정 복사, 오프라인 레지스트리, 2023 인증서 교체) | 지원 | macOS에서 해당 없음 |

---

## 라이선스 및 서드파티 고지

MUFFIN은 **GNU General Public License v3.0**([LICENSE](../LICENSE))을 따릅니다.  
포함된 서드파티 컴포넌트 및 라이선스 전문은 [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) 및 [LICENSES](../LICENSES) 디렉터리에서 확인할 수 있습니다 (`Rufus` GPLv3+, `ms-sys`·`Syslinux`·`FreeDOS` GPLv2+, `GRUB` GPLv3+, `ntfs-3g` LGPLv2+/GPLv2+, `e2fsprogs` LGPLv2, `wimlib 1.14.5` LGPLv3+/GPLv3+).
