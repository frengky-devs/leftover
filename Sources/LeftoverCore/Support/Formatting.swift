import Foundation

public enum Format {
    /// "2.1 GB", "860 MB", "under 1 MB". Counts in decimal units, as Finder does.
    /// - Parameter mb: Size in units of 1,048,576 bytes, like `Item.sizeMB`.
    public static func size(_ mb: Double) -> String {
        let decimal = mb * 1.048576
        if decimal < 1 { return "under 1 MB" }
        // Rounded before choosing the unit, so 999.6 is "1.0 GB" and not "1000 MB".
        let whole = decimal.rounded()
        return whole >= 1000 ? String(format: "%.1f GB", decimal / 1000) : String(format: "%.0f MB", whole)
    }

    /// Sentence form: "changed today", "last changed 6 days ago", "last changed 3 months ago". Nil when unknown.
    public static func age(_ days: Double) -> String? {
        relativeAge(days).map { ($0 == "today" ? "changed " : "last changed ") + $0 }
    }

    /// "today", "yesterday", "6 days ago", "3 months ago". Nil when unknown.
    public static func relativeAge(_ days: Double) -> String? {
        if days < 0 || days == .greatestFiniteMagnitude { return nil }
        if days < 1 { return "today" }
        if days < 2 { return "yesterday" }
        if days < 60 { return String(format: "%.0f days ago", days) }
        if days < 730 { return String(format: "%.0f months ago", days / 30) }
        return String(format: "%.1f years ago", days / 365)
    }

    /// Table form: "today", "3 days", "5 mo", "2.1 yr", "—".
    public static func shortAge(_ days: Double) -> String {
        if days < 0 || days == .greatestFiniteMagnitude { return "—" }
        if days < 1 { return "today" }
        if days < 2 { return "yesterday" }
        if days < 60 { return String(format: "%.0f days", days) }
        if days < 730 { return String(format: "%.0f mo", days / 30) }
        return String(format: "%.1f yr", days / 365)
    }

    /// When something was done: "today at 14:05", "yesterday", "5 days ago". Counts calendar days.
    public static func moment(_ date: Date, now: Date = Date(), calendar: Calendar = .current,
                              locale: Locale = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        if days == 1 { return "yesterday" }
        if days > 1 { return "\(days) days ago" }
        var time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        time.timeZone = calendar.timeZone
        return "today at " + date.formatted(time)
    }

    public static func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
}
