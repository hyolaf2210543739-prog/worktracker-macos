//
//  FileManager+Zip.swift
//  AltSign
//

import Foundation
import SwiftBridge

extension FileManager {

    // MARK: - Zip POSIX Constants
    // POSIX file type flags (external attributes in ZIP catalog are shifted by 16 bits)
    private static let S_IFREG: UInt32 = 0o100000 // Regular file
    private static let S_IFDIR: UInt32 = 0o040000 // Directory

    // Default permissions when not defined in the source archive
    private static let defaultFilePermissions: UInt32 = 0o644
    private static let defaultDirPermissions: UInt32 = 0o755

    // MARK: unzipArchive

    func unzipArchive(
        at archiveURL: URL,
        to directoryURL: URL,
        progress: Progress? = nil
    ) throws {
        verboseLog("[AltSign] FileManager.unzipArchive started for archive: \(archiveURL.path) to: \(directoryURL.path)")
        let archive = try ZipBridge.Archive.open(at: archiveURL)
        try archive.goToFirstFile()

        repeat {

            let name = try archive.currentFilename()

            if name.hasPrefix("__MACOSX") {
                verboseLog("[AltSign] FileManager.unzipArchive: skipping __MACOSX entry: \(name)")
                continue
            }

            let outputURL =
                directoryURL.appendingPathComponent(name)

            let externalAttributes = archive.currentFileExternalAttributes()
            var permissions = (externalAttributes >> 16) & 0x01FF
            if permissions == 0 {
                permissions = name.hasSuffix("/") ? Self.defaultDirPermissions : Self.defaultFilePermissions
            }

            if name.hasSuffix("/") {
                verboseLog("[AltSign] FileManager.unzipArchive: creating directory: \(outputURL.path)")
                try createDirectory(
                    at: outputURL,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: NSNumber(value: permissions)]
                )
                continue
            }

            verboseLog("[AltSign] FileManager.unzipArchive: extracting file: \(outputURL.path)")
            try createDirectory(
                at: outputURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )

            try archive.extractCurrentFile(to: outputURL)

            if permissions != 0 {
                try setAttributes([.posixPermissions: NSNumber(value: permissions)], ofItemAtPath: outputURL.path)
            }

            if let attributes = try? attributesOfItem(atPath: outputURL.path),
               let size = attributes[.size] as? NSNumber {
                progress?.completedUnitCount += size.int64Value
            }

        } while archive.goToNextFile()
        verboseLog("[AltSign] FileManager.unzipArchive completed successfully")
    }

    public func unzipAppBundle(
        at ipaURL: URL,
        to directoryURL: URL
    ) throws -> URL {
        verboseLog("[AltSign] FileManager.unzipAppBundle starting for: \(ipaURL.path) to: \(directoryURL.path)")
        try unzipArchive(at: ipaURL, to: directoryURL)

        let payload = directoryURL.appendingPathComponent("Payload")
        let contents = try contentsOfDirectory(atPath: payload.path)
        verboseLog("[AltSign] FileManager.unzipAppBundle: checking payload folder contents: \(contents)")

        for file in contents where file.lowercased().hasSuffix(".app") {

            let appURL = payload.appendingPathComponent(file)
            let outputURL = directoryURL.appendingPathComponent(file)

            verboseLog("[AltSign] FileManager.unzipAppBundle: moving app bundle from \(appURL.path) to \(outputURL.path)")
            try moveItem(at: appURL, to: outputURL)
            try removeItem(at: payload)

            verboseLog("[AltSign] FileManager.unzipAppBundle completed. Return app path: \(outputURL.path)")
            return outputURL
        }

        verboseLog("[AltSign] FileManager.unzipAppBundle error: missing app bundle inside Payload folder of \(ipaURL.path)")
        throw ZipError.missingAppBundle(ipaURL)
    }

    public func unzipAppBundle(at ipaURL: URL, toDirectory directoryURL: URL) throws -> URL {
        return try self.unzipAppBundle(at: ipaURL, to: directoryURL)
    }

    // MARK: zipAppBundle

    public func zipAppBundle(at appBundleURL: URL) throws -> URL {
        verboseLog("[AltSign] FileManager.zipAppBundle starting for: \(appBundleURL.path)")
        let name = appBundleURL.deletingPathExtension().lastPathComponent

        let ipaURL = appBundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("\(name).ipa")

        if fileExists(atPath: ipaURL.path) {
            verboseLog("[AltSign] FileManager.zipAppBundle: removing existing ipa at \(ipaURL.path)")
            try removeItem(at: ipaURL)
        }

        let writer = try ZipBridge.Writer.create(at: ipaURL)
        writer.setCompressLevel(1) // Fast compression level for re-signing

        let payloadRoot =
            URL(fileURLWithPath: "Payload", isDirectory: true)

        let bundleRoot =
            payloadRoot.appendingPathComponent(
                appBundleURL.lastPathComponent
            )

        // 关键修复：不再用「enumerator + 字符串前缀替换」计算 zip 内相对路径。
        // 原因：macOS 上 /var → /private/var、/tmp → /private/tmp 是根级符号链接，
        // temporaryDirectory 返回 /var/... 而 enumerator 枚举出的路径是解析后的 /private/var/...，
        // 两者前缀不一致，导致字符串替换失败，relative 变成完整绝对路径，
        // 最终 zip 条目名被破坏（/private/.../Info.plist 错位成 "privateInfo.plist"）。
        // 这里改为显式递归，用 appendingPathComponent 逐层拼路径，天然与磁盘路径一致，
        // 不依赖任何符号链接解析。
        try zipContentsRecursively(
            of: appBundleURL,
            bundleRootInZip: bundleRoot,
            writer: writer
        )

        verboseLog("[AltSign] FileManager.zipAppBundle completed. Packaged ipa path: \(ipaURL.path)")
        return ipaURL
    }

    /// 递归把 `directoryURL` 下的内容写入 zip，`zipRoot` 是其在 zip 内的根路径。
    /// 相对路径通过 appendingPathComponent 逐层构建，避免符号链接前缀（/var vs /private/var）导致的路径破坏。
    private func zipContentsRecursively(
        of directoryURL: URL,
        bundleRootInZip zipRoot: URL,
        writer: ZipBridge.Writer
    ) throws {
        // 注意：不能加 .skipsHiddenFiles！否则会丢掉点开头的隐藏文件
        // （如微信/Flutter 类 IPA 里的 .packed_svg 等封存资源），
        // 导致 _CodeSignature/CodeResources 记录的资源缺失 → 安装报 0xe8008017。
        let entries = try contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        )

        // 目录内容排序，保证 zip 条目顺序稳定（可选）
        let sortedEntries = entries.sorted { $0.lastPathComponent < $1.lastPathComponent }

        for entry in sortedEntries {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false

            // zip 内的相对路径 = zipRoot + 当前条目名。
            // 关键：必须用 .relativePath（相对路径），不能用 .path（会解析 cwd 成 /private/tmp/... 绝对路径，
            // 导致 zip 条目名被 "/private" 前缀污染 → 产物 IPA 损坏）。
            let zipPath = zipRoot
                .appendingPathComponent(entry.lastPathComponent)
                .relativePath + (isDir ? "/" : "")

            let attributes = try self.attributesOfItem(atPath: entry.path)
            let posixPermissions = (attributes[.posixPermissions] as? NSNumber)?.uint32Value
                ?? (isDir ? Self.defaultDirPermissions : Self.defaultFilePermissions)

            verboseLog("[AltSign] FileManager.zipAppBundle: writing zip entry path: \(zipPath), isDir: \(isDir), permissions: \(String(format: "%0o", posixPermissions))")

            if isDir {
                let permissions = Self.S_IFDIR + posixPermissions
                try writer.writeFile(path: zipPath, data: nil, permissions: permissions)
                // 递归进入子目录
                try zipContentsRecursively(
                    of: entry,
                    bundleRootInZip: zipRoot.appendingPathComponent(entry.lastPathComponent),
                    writer: writer
                )
            } else {
                try writer.addFile(at: entry, pathInZip: zipPath)
            }
        }
    }
}
