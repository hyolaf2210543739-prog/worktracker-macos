# WorkTracker · 日程管理系统（macOS）

面向苹果授权店（APR）私教、店员与私教经理的 macOS 原生工作日程与服务数据统计工具。

**纯本地运行**：不需要激活码，不上报任何数据，不包含遥测、埋点或崩溃收集。

---

## ⬇️ 下载安装（首次使用必看）

本应用**没有 Apple 开发者签名**（仅 ad-hoc 签名，未公证）。不做下面这一步，macOS 会直接拦截，提示「无法打开，因为它来自身份不明的开发者」。

**推荐方式：终端命令（一次即可，之后正常双击启动）**

1. 到 [Releases](https://github.com/hyolaf2210543739-prog/worktracker-macos/releases/latest) 下载 `WorkTracker-4.0.0-macOS-arm64.zip` 并解压
2. 把解压出的 `日程管理系统.app` 拖进「应用程序」文件夹
3. 打开「终端」，执行：

```bash
sudo xattr -r -d com.apple.quarantine /Applications/日程管理系统.app
```

4. 输入开机密码（**输入时屏幕不显示任何字符，属正常现象**），回车
5. 回到「应用程序」双击启动，之后每次都能正常打开

> **这条命令做了什么**：只是删掉 macOS 给这个文件打的「隔离」标记，**不是关闭系统安全保护**，也不影响其他软件。标记之外的系统防护（SIP、Gatekeeper 校验）全部照常生效。

**如果不想用终端**：在 Finder 里 **右键点应用 → 打开 → 再点「打开」**，也能放行一次。

**如果提示「已损坏」**：说明下载不完整或解压工具改动了签名，重新下载并解压即可。

> ⚠️ 本包仅支持 **Apple Silicon（M 系列芯片）**，Intel Mac 无法运行。

---

## 功能

- **三栏工作台**：左栏月历与工作周、中栏当日记录与当天日程、右栏周洞察
- **每日数据录入**：服务 / 售后 / 门店支持时长，公开课 / 私教课 / 售后课场次，可手改可删除
- **周统计**：周目标进度、每日趋势、时间构成、课程结构、重复顾客与差评提示
- **区间汇总**：任意日期范围汇总与门店支持配额判定
- **提醒**：按工作周分组，本地持久化
- **账号同步**：MyCoach 账号密码登录、MyWorkBench 内嵌网页 OAuth、手动 Token；拉取课程与排班
- **私教经理**：私教数据 Excel 导出与统计
- **设备能力**：iPhone / iPad 设备信息只读读取、IPA 本地签名与安装、课件演示（iPhone 有线投屏）、条码与二维码生成
- **其他**：Apple 保修查询外链、周目标与统计口径设置、工具栏收纳自定义

## 系统要求

- macOS 14 或更高版本（已在 macOS 27 上验证）
- 构建需要 Xcode 命令行工具（Swift 5.9+）
- Apple Silicon 与 Intel 均可编译；仓库内附的辅助二进制目前仅提供 arm64

## 构建

```bash
# 编译
swift build -c release

# 打包成 .app（含资源、辅助工具与代码签名）
SKIP_CLEAN_BUILD=1 ./build_app.sh
```

产物：仓库根目录下的 `日程管理系统.app`。

`build_app.sh` 会依次嵌入 IPA 签名组件、Excel 解析器、本机签名认证组件、设备检测工具与图标，最后按本机可用证书签名。若未导入固定签名证书，脚本会跳过签名并提示。

### 单元测试

```bash
swift test
```

## 目录结构

```
Package.swift                 SPM 工程定义
WorkTracker/                  App 源码
 ├─ WorkTrackerApp.swift      程序入口与窗口 Scene
 ├─ ContentView.swift         三栏主界面与工具栏
 ├─ Models/                   数据模型、工具栏配置、设备标识
 ├─ ViewModels/               核心状态机与登录扩展
 ├─ Views/                    各功能面板
 ├─ Services/                 签名、设备、凭据容器、课件演示等
 └─ Theme.swift               视觉令牌与通用组件
WorkTrackerTests/             单元测试
Vendor/AltSign/               IPA 签名（第三方，见下方许可）
Vendor/MacSigningADI/         本机签名认证组件（构建时自行拉取 Unicorn 源码）
idevice/                      设备检测与安装工具（第三方二进制）
parse_excel*                  私教 Excel 解析器：二进制 + 可重建源码
licenses/                     第三方许可全文
LICENSE                       原创代码的 Unlicense
AppIcon.appiconset/           应用图标
build_app.sh                  打包脚本
```

## 数据与隐私

- 所有业务数据保存在 `~/Library/Application Support/WorkTracker/`
- 凭据（品牌方登录信息、签名历史与证书）保存在同目录 `Support/` 下，使用 AES-256-GCM 加密，密钥材料仅存于本机
- 应用只与业务必需的两类服务通讯：品牌方业务站（账号同步与课程拉取），以及本机 IPA 签名所需的 Apple 服务
- 不包含任何统计、上报、心跳或远程配置请求

## 第三方组件

见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。发布或分发前请确认其中标注的许可义务（尤其 LGPL / GPL 组件）。

## 许可

原创代码采用 **[Unlicense](LICENSE)（公有领域）**：随便用、随便改、随便商用，不需要署名，也不需要保留任何声明。

第三方组件（`Vendor/`、`idevice/`、`parse_excel`）保留各自上游许可，其中 **ldid 为 AGPL-3.0、Unicorn/ideviceinstaller 为 GPL-2.0**，且被静态编入最终 app。因此**分发二进制时仍需履行这些 copyleft 义务**。完整清单与许可全文见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 与 `licenses/`。

---

## 写在最后

> 我叫 Olaf。
>
> 我开发这个软件并非炫技，而是我真的来过，我体验过。
>
> 大家都很累了，就不用再在记课程上浪费时间了。
>
> 我虽已离开，但与你们同在。
