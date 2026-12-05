import Foundation
import AppKit
import SwiftUI

/// MyCoach 头像的一次性本地缓存。
///
/// 头像 CDN 会拒绝没有浏览器来源头的直连请求（普通 `AsyncImage` 会收到 403），
/// 因此登录后用与业务 API 一致的请求头下载一次，之后始终读取本地文件。
enum UserAvatarCache {
    private static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("WorkTracker", isDirectory: true)
            .appendingPathComponent("Avatars", isDirectory: true)
    }

    static func cachedImage(for userID: String) -> NSImage? {
        let url = cachedFileURL(for: userID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return NSImage(data: data)
    }

    /// 返回 true 表示本次新写入了头像；已有有效缓存时不再发起网络请求。
    static func cacheIfNeeded(
        userID: String,
        remoteValue: String?,
        headers: [String: String]
    ) async -> Bool {
        guard !userID.isEmpty,
              cachedImage(for: userID) == nil,
              let remoteURL = resolvedRemoteURL(remoteValue) else { return false }

        var request = URLRequest(url: remoteURL)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  NSImage(data: data) != nil else {
                return false
            }

            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: cachedFileURL(for: userID), options: .atomic)
            return true
        } catch {
            NSLog("头像缓存失败：%@", error.localizedDescription)
            return false
        }
    }

    private static func resolvedRemoteURL(_ value: String?) -> URL? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        if let url = URL(string: value), let scheme = url.scheme, scheme == "http" || scheme == "https" {
            return url
        }
        return URL(string: "https://res.china-dt.com")?.appendingPathComponent(value)
    }

    private static func cachedFileURL(for userID: String) -> URL {
        let safeID = userID.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" ? Character(String(scalar)) : "_"
        }
        return directory.appendingPathComponent(String(safeID) + ".jpg")
    }
}

/// 同步页与主界面左下角共用的头像组件。
struct CachedUserAvatarView: View {
    let user: WorkTrackerViewModel.UserInfo?
    let revision: Int
    var size: CGFloat

    var body: some View {
        Group {
            if let user, let image = UserAvatarCache.cachedImage(for: user.userId) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Circle()
                    .fill(AppTheme.accent.opacity(0.13))
                    .overlay {
                        Text(String((user?.userName ?? "W").prefix(1)))
                            .font(.system(size: max(11, size * 0.38), weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { Circle().stroke(Color.white.opacity(0.7), lineWidth: size >= 40 ? 2 : 1) }
        .id(revision)
    }
}
