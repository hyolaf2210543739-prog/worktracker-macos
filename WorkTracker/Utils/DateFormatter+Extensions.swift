import Foundation

// MARK: - 统一的 DateFormatter 缓存池
// 避免每次调用都创建新的 DateFormatter（创建开销大），全部使用静态缓存
extension DateFormatter {
    /// yyyy-MM-dd
    static let ymd: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    /// yyyy-MM-dd HH:mm:ss
    static let ymdHms: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    /// yyyy年MM月dd日
    static let cnYMD: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy年MM月dd日"
        f.locale = Locale(identifier: "zh_CN")
        return f
    }()

    /// yyyy年MM月
    static let cnYM: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy年MM月"
        f.locale = Locale(identifier: "zh_CN")
        return f
    }()

    /// M月d日
    static let cnMD: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M月d日"
        f.locale = Locale(identifier: "zh_CN")
        return f
    }()

    /// M/d
    static let md: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    /// MM-dd
    static let mmdd: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    /// HH:mm
    static let hm: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    /// d (day of month)
    static let dayOnly: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    /// EE (weekday short, e.g. 周一/周二)
    static let weekdayShort: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EE"
        f.locale = Locale(identifier: "zh_CN")
        return f
    }()

    /// EEE, dd MMM yyyy HH:mm:ss zzz (HTTP Date header)
    static let httpDate: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    /// yyyy-MM-dd'T'HH:mm:ss'Z' (ISO 8601 timestamp)
    static let iso8601Z: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
}