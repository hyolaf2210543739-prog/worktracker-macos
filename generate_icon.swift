#!/usr/bin/env swift
import Foundation

let args = CommandLine.arguments
let resourcesDir = args.count > 1 ? args[1] : "日程管理系统.app/Contents/Resources"

let systemIconPath = URL(fileURLWithPath: "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/Clock.icns")
let icnsPath = URL(fileURLWithPath: resourcesDir).appendingPathComponent("AppIcon.icns")

do {
    let iconData = try Data(contentsOf: systemIconPath)
    try iconData.write(to: icnsPath)
    print("Icon copied: \(icnsPath.path)")
} catch {
    print("Error: \(error)")
}
