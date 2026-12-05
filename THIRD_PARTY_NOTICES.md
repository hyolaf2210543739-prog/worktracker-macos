# 第三方组件与许可说明

本仓库由两部分组成，**适用不同的许可**：

| 范围 | 许可 |
|---|---|
| 原创部分：`WorkTracker/`、`WorkTrackerTests/`、`build_app.sh`、`generate_icon.swift`、`parse_excel_v2.py`、`parse_excel.spec`、本文档 | **Unlicense（公有领域）**，见 [LICENSE](LICENSE) |
| `Vendor/`、`idevice/`、`parse_excel`（二进制） | 各自上游许可，见下文 |

> ⚠️ **重要：原创代码进入公有领域，但并不解除第三方组件的义务。**
> 其中 `ldid` 为 **AGPL-3.0**、`Unicorn` 为 **GPL-2.0/LGPL-2.1**，且两者都被**静态编译进**最终 `日程管理系统.app`。
> 因此你分发的**二进制**仍需履行这些 copyleft 许可（提供对应源代码、保留声明）。
> 若希望发行物完全无 copyleft 约束，需要移除 IPA 签名功能（`Vendor/AltSign` + `Vendor/MacSigningADI`）。

## 一、随源码一同分发的许可全文

位于 `licenses/`：

| 文件 | 覆盖组件 |
|---|---|
| `AGPL-3.0.txt` | ldid（AGPL-3.0） |
| `GPL-2.0.txt` | ideviceinstaller、Unicorn（GPL-2.0 部分）、QEMU 兼容代码 |
| `LGPL-2.1.txt` | libplist、libimobiledevice、libusbmuxd、libimobiledevice-glue |
| `Apache-2.0.txt` | OpenSSL 3.6.2 |
| `libzip-BSD-3-Clause.txt` | libzip 5 |
| `zstd-BSD-3-Clause.txt` | libzstd 1 |
| `xz-0BSD.txt` | liblzma 5（XZ Utils） |

## 二、逐组件明细

| 组件 | 位置 | 版本 | 许可 | 许可文本所在 |
|---|---|---|---|---|
| ldid | `Vendor/AltSign/Dependencies/ldid/` | — | **AGPL-3.0** | `licenses/AGPL-3.0.txt`、`ldid/COPYING` |
| libplist | `Vendor/AltSign/Dependencies/ldid/libplist/` | — | LGPL-2.1（GPL-2.0 双许可） | `libplist/COPYING`、`COPYING.LESSER` |
| minizip-ng | `Vendor/AltSign/Dependencies/minizip-ng/` | — | zlib | `minizip-ng/LICENSE` |
| OpenSSL | `Vendor/AltSign/OpenSSL.xcframework/` | 3.6.2 | Apache-2.0 | `licenses/Apache-2.0.txt` |
| Unicorn | `Vendor/MacSigningADI/`（构建时拉取源码） | 2.1.4 | GPL-2.0 / LGPL-2.1 | `Vendor/MacSigningADI/LICENSE-Unicorn-*` |
| OpenTagViewer | `Vendor/MacSigningADI/` | — | MIT | `Vendor/MacSigningADI/LICENSE-OpenTagViewer-MIT.txt` |
| AltSign | `Vendor/AltSign/` | — | 上游未在包内提供顶层许可文件，**使用前请回上游确认** | — |
| libimobiledevice / idevice_id / ideviceinfo | `idevice/` | 1.0.6 | LGPL-2.1 | `licenses/LGPL-2.1.txt` |
| libimobiledevice-glue | `idevice/lib/` | 1.0.0 | LGPL-2.1 | `licenses/LGPL-2.1.txt` |
| libusbmuxd | `idevice/lib/` | 2.0.7 | LGPL-2.1 | `licenses/LGPL-2.1.txt` |
| libplist（动态库） | `idevice/lib/` | 2.0.4 | LGPL-2.1 | `licenses/LGPL-2.1.txt` |
| ideviceinstaller | `idevice/bin/` | — | **GPL-2.0** | `licenses/GPL-2.0.txt` |
| libzip | `idevice/lib/` | 5 | BSD-3-Clause | `licenses/libzip-BSD-3-Clause.txt` |
| libzstd | `idevice/lib/` | 1 | BSD-3-Clause（或 GPL-2.0 双许可） | `licenses/zstd-BSD-3-Clause.txt` |
| liblzma | `idevice/lib/` | 5 | 0BSD（公有领域式） | `licenses/xz-0BSD.txt` |
| libssl / libcrypto | `idevice/lib/` | 3 | Apache-2.0 | `licenses/Apache-2.0.txt` |
| parse_excel | 根目录（由 `parse_excel_v2.py` 打包） | — | 原创脚本为 Unlicense；内含 Python 运行时（PSF-2.0）与 PyInstaller 引导代码（GPL-2.0 + 启动例外条款） | `licenses/GPL-2.0.txt` |

## 三、若分发了二进制（`日程管理系统.app`）

由于 `ldid`（AGPL-3.0）与 `Unicorn`（GPL-2.0）被**静态链接**进主程序，分发 app 时必须：

1. 随包提供对应源代码（本仓库即满足 ldid/Unicorn 源码：ldid 在 `Vendor/AltSign/Dependencies/ldid/`，Unicorn 由 `Vendor/MacSigningADI/build.sh` 按 `THIRD_PARTY.md` 记录的地址与哈希拉取）；
2. 保留 `Vendor/MacSigningADI/THIRD_PARTY.md` 与本文件；
3. 不得对接收方附加额外限制。

`build_app.sh` 已把 `Vendor/MacSigningADI/THIRD_PARTY.md` 与各许可文件复制进 `Contents/Resources/ThirdPartyLicenses/`。**注意**：随 2026-12-05 的会议功能移除，`build_app.sh` 里原有的 LiveKit / RNNoise 许可复制步骤已删除——若重新引入类似组件，需要一并恢复该步骤。

## 四、平台与商标

- Apple、iPhone、iPad、macOS、App Store、Apple ID 等为 Apple Inc. 的商标。
- 本软件为非官方工具，与 Apple Inc. 及任何品牌方均无隶属关系，也未获其背书。
- `WorkTracker/` 内的业务对接代码面向特定品牌方的公开业务接口；接口本身的权利归对应品牌方所有。

## 五、凭据与隐私

- 仓库内**不包含**任何账号、密码、令牌、私钥、证书或服务端密钥。
- 运行时凭据由使用者在自己的机器上输入，加密保存在 `~/Library/Application Support/WorkTracker/Support/`。
