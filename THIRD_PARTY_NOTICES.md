# 第三方组件与许可说明

本仓库包含第三方源码与预编译二进制。**发布或分发前请逐项确认下列义务**；
本文件只记录仓库内可核实的许可文件，未替任何组件下许可结论。

## 仓库内自带许可文件的组件

| 组件 | 位置 | 仓库内许可文件 |
|---|---|---|
| ldid | `Vendor/AltSign/Dependencies/ldid/` | `COPYING` |
| libplist（ldid 依赖） | `Vendor/AltSign/Dependencies/ldid/libplist/` | `COPYING`、`COPYING.LESSER`、`libcnary/COPYING` |
| minizip-ng | `Vendor/AltSign/Dependencies/minizip-ng/` | `LICENSE` |
| Unicorn | `Vendor/MacSigningADI/`（构建时拉取源码） | `LICENSE-Unicorn-GPL-2.0.txt`、`LICENSE-Unicorn-LGPL-2.0.txt`、`LICENSE-Unicorn-GLIB.txt`、`LICENSE-Unicorn-QEMU.txt` |
| OpenTagViewer | `Vendor/MacSigningADI/` | `LICENSE-OpenTagViewer-MIT.txt` |

详见 `Vendor/MacSigningADI/THIRD_PARTY.md`。

## 需要补充许可文本的组件

| 组件 | 位置 | 情况 |
|---|---|---|
| **OpenSSL** | `Vendor/AltSign/OpenSSL.xcframework/` | 预编译 xcframework，**包内未附许可文本**。OpenSSL 3.x 采用 Apache-2.0，分发时应在仓库补充其 `LICENSE.txt` |
| **libimobiledevice 工具链** | `idevice/bin/`、`idevice/lib/` | 预编译二进制，**仓库内无许可文件**。该工具链通常为 LGPL-2.1，若静态链接或分发二进制，需附许可文本并提供获取对应源码的方式 |
| **AltSign** | `Vendor/AltSign/` | 仓库内未见顶层许可文件，仅其依赖各自带许可。使用前请回到上游确认授权条款 |
| **parse_excel** | 根目录 | 由本仓库的 `parse_excel_v2.py` 用 PyInstaller 打包，内含 Python 运行时（PSF 许可）与解析用第三方库 |

## 平台与商标

- Apple、iPhone、iPad、macOS、App Store、Apple ID 等为 Apple Inc. 的商标。
- 本软件为非官方工具，与 Apple Inc. 及任何品牌方均无隶属关系。
- `WorkTracker/` 内的业务对接代码面向特定品牌方的公开业务接口；其接口本身的权利归对应品牌方所有。

## 凭据与隐私

- 仓库内**不包含**任何账号、密码、令牌、私钥、证书或服务端密钥。
- 运行时凭据由使用者在自己的机器上输入，加密保存在 `~/Library/Application Support/WorkTracker/Support/`。
