#!/bin/bash
# 构建 日程管理系统.app（含 iOS 签名与设备工具；无激活、无服务器通讯、无会议与语音）
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
DISPLAY="日程管理系统"
BUNDLE_ID="com.worktracker.local"
VERSION="${WORKTRACKER_VERSION:-3.7.3p}"
WT_BUILD_PRODUCTS="${WORKTRACKER_BUILD_PRODUCTS:-$DIR/.build/release}"
APP="${WORKTRACKER_OUTPUT_APP:-$DIR/$DISPLAY.app}"
case "$APP" in
    "$DIR/"*.app) ;;
    *) echo "❌ 输出 App 必须是项目目录下的 .app：$APP"; exit 1 ;;
esac
echo "▶ 编译 release 版本…"
# 清理 .build 缓存：本项目与标准版共用 WorkTracker 包名，Swift 的 ModuleCache 会因路径不同
# 报 PCH 冲突。每次干净编译可避免与标准版先后编译时的缓存互相干扰。
# SKIP_CLEAN_BUILD=1 时跳过清理与编译（用已有编译产物直接组装，便于快速迭代）。
if [ "${SKIP_CLEAN_BUILD:-0}" != "1" ]; then
    rm -rf "$DIR/.build"
    swift build -c release --package-path "$DIR" --disable-sandbox
else
    echo "⏭ 跳过清理与编译（SKIP_CLEAN_BUILD=1）"
fi

echo "▶ 组装 $DISPLAY.app…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources"
mkdir -p "$APP/Contents/Frameworks"

cp "$WT_BUILD_PRODUCTS/WorkTracker" "$APP/Contents/MacOS/WorkTracker"

echo "▶ 复制 AltSign 动态库 / OpenSSL framework（IPA 签名）…"
# 新版 AltSign 是 SideStore 源码包，产物是 libAltSign-Dynamic.dylib（不再是 AltSign.framework）
ALT_SIGN_DYLIB="$WT_BUILD_PRODUCTS/libAltSign-Dynamic.dylib"
if [ -f "$ALT_SIGN_DYLIB" ]; then
    cp "$ALT_SIGN_DYLIB" "$APP/Contents/Frameworks/libAltSign-Dynamic.dylib"
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/WorkTracker" 2>/dev/null || true
    echo "libAltSign-Dynamic.dylib 已嵌入"
else
    echo "⚠️ 警告：未找到 libAltSign-Dynamic.dylib（IPA 签名功能将不可用）"
fi

if [ -d "$WT_BUILD_PRODUCTS/OpenSSL.framework" ]; then
    cp -R "$WT_BUILD_PRODUCTS/OpenSSL.framework" "$APP/Contents/Frameworks/OpenSSL.framework"
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/WorkTracker" 2>/dev/null || true
    echo "OpenSSL.framework 已嵌入"
else
    echo "⚠️ 警告：未找到 OpenSSL.framework（IPA 签名功能将不可用）"
fi

echo "▶ 复制Excel解析工具…"
if [ -f "$DIR/parse_excel" ]; then
    cp "$DIR/parse_excel" "$APP/Contents/MacOS/parse_excel"
    chmod +x "$APP/Contents/MacOS/parse_excel"
else
    echo "⚠️ 警告：未找到 parse_excel 可执行文件"
fi

echo "▶ 组装本机 Mac 签名认证组件…"
WT_MAC_SIGNING_HELPER="${WORKTRACKER_MAC_SIGNING_HELPER:-$WT_BUILD_PRODUCTS/mac-signing-adi}"
if [ -z "${WORKTRACKER_MAC_SIGNING_HELPER:-}" ]; then
    bash "$DIR/Vendor/MacSigningADI/build.sh" "$WT_MAC_SIGNING_HELPER"
fi
if [ ! -x "$WT_MAC_SIGNING_HELPER" ]; then
    echo "❌ 缺少本机 Mac 签名认证组件"
    exit 1
fi
install -m 0755 "$WT_MAC_SIGNING_HELPER" "$APP/Contents/MacOS/mac-signing-adi"
WT_MAC_SIGNING_NOTICES="$APP/Contents/Resources/ThirdPartyLicenses/MacSigningADI"
mkdir -p "$WT_MAC_SIGNING_NOTICES"
cp "$DIR/Vendor/MacSigningADI/THIRD_PARTY.md" "$DIR/Vendor/MacSigningADI/"LICENSE-* "$WT_MAC_SIGNING_NOTICES/"

echo "▶ 复制 idevice（设备检测组件，自给自足）…"
if [ -d "$DIR/idevice" ]; then
    ditto "$DIR/idevice" "$APP/Contents/Resources/idevice"
    chmod +x "$APP/Contents/Resources/idevice/bin/idevice_id"
    chmod +x "$APP/Contents/Resources/idevice/bin/ideviceinfo"
    chmod +x "$APP/Contents/Resources/idevice/bin/ideviceinstaller" 2>/dev/null || true
    echo "已嵌入 idevice 设备检测组件"
else
    echo "⚠️ 警告：未找到 idevice（设备检测功能将不可用）"
fi

echo "▶ 复制图标…"
if [ -f "$DIR/AppIcon.appiconset/AppIcon.icns" ]; then
    cp "$DIR/AppIcon.appiconset/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
    echo "已从 AppIcon.appiconset 复制图标"
else
    swift "$DIR/generate_icon.swift" "$APP/Contents/Resources"
fi

cat > "$APP/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>             <string>$DISPLAY</string>
    <key>CFBundleDisplayName</key>      <string>$DISPLAY</string>
    <key>CFBundleIdentifier</key>       <string>$BUNDLE_ID</string>
    <key>CFBundleVersion</key>          <string>$VERSION</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleExecutable</key>       <string>WorkTracker</string>
    <key>CFBundlePackageType</key>      <string>APPL</string>
    <key>CFBundleIconFile</key>         <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>   <string>14.0</string>
    <key>NSHighResolutionCapable</key>  <true/>
    <key>NSPrincipalClass</key>         <string>NSApplication</string>
    <key>NSHumanReadableCopyright</key> <string>© 2026</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
    <key>NSCameraUsageDescription</key>
    <string>课件演示使用连接的 iPhone 屏幕画面（系统将该投屏源归入摄像头权限）</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>通过同一局域网发现、读取 iPhone 和 iPad，并将您确认签名的 IPA 无线安装到所选设备</string>
    <key>NSBonjourServices</key>
    <array><string>_apple-mobdev2._tcp</string></array>
</dict>
</plist>
PLIST

# 拷贝的 framework 可能带 Finder 元数据，代码签名要求生成的包移除该属性。
xattr -rd com.apple.FinderInfo "$APP/Contents/Frameworks" 2>/dev/null || true
echo "▶ 代码签名：固定自签名证书，保证升级后不重复请求权限"
SIGN_IDENTITY="B3D1B01A7C5C165A82933C219A18621C3D373F8F"
if security find-identity -p codesigning 2>/dev/null | grep -qi "${SIGN_IDENTITY}"; then
    codesign --force --deep --sign "${SIGN_IDENTITY}" "$APP"
    SIGN_EXIT=$?
    if [ "$SIGN_EXIT" -ne 0 ]; then
        echo "❌ 代码签名失败（退出码 $SIGN_EXIT），app 签名无效，已中止"
        exit 1
    fi
    if ! codesign --verify --deep --strict "$APP" 2>/dev/null; then
        echo "❌ 签名校验失败：$APP 存在未密封的 framework（常见原因：framework 内二进制名与框架名不一致）"
        exit 1
    fi
    echo "✓ 已签名，证书指纹：${SIGN_IDENTITY}"
    codesign -dv "$APP" 2>&1 | grep -E "Identifier|Signature" || true
else
    echo "⚠ 未找到固定签名证书，指纹：${SIGN_IDENTITY}"
    echo "   改用 ad-hoc 签名：本机可直接运行；换机后首次打开需在「系统设置 → 隐私与安全性」放行，"
    echo "   或执行 xattr -dr com.apple.quarantine \"$APP\""
    codesign --force --deep --sign - "$APP"
    if ! codesign --verify --deep --strict "$APP" 2>/dev/null; then
        echo "❌ ad-hoc 签名校验失败：$APP"
        exit 1
    fi
    echo "✓ 已 ad-hoc 签名并通过校验"
fi

echo ""
echo "✓ $APP"
