import Foundation

/// 面板与菜单栏上的时间文字。
enum TimeText {
    /// 倒计时：「1:02:05」「12:30」「0:07」。向上取整，最后一秒显示 0:01 而不是 0:00。
    static func countdown(_ remaining: TimeInterval) -> String {
        let total = max(0, Int(remaining.rounded(.up)))
        let hours = total / 3600, minutes = total % 3600 / 60, seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }

    /// 菜单栏上的短格式：1 小时以上「1:05」（时:分），不足 1 小时「25分」，最后一分钟「42秒」。
    static func compact(_ remaining: TimeInterval) -> String {
        let total = max(0, Int(remaining.rounded(.up)))
        if total >= 3600 {
            let minutesLeft = (total + 59) / 60           // 按分钟向上取整
            return String(format: "%d:%02d", minutesLeft / 60, minutesLeft % 60)
        }
        if total >= 60 { return "\((total + 59) / 60)分" }
        return "\(total)秒"
    }

    /// 已经持续了多久：「不到 1 分钟」「12 分钟」「2 小时 5 分钟」。
    static func elapsed(_ interval: TimeInterval) -> String {
        let minutes = max(0, Int(interval)) / 60
        if minutes < 1 { return "不到 1 分钟" }
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分钟"
    }

    /// 结束时刻：今天「16:35」，明天「明天 01:35」，更远「11月12日 09:00」。
    static func clock(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        let time = formatter.string(from: date)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return time
        case 1: return "明天 \(time)"
        default:
            formatter.dateFormat = "M月d日 HH:mm"
            return formatter.string(from: date)
        }
    }
}
