import AppKit
import Observation

/// 可选的保持时长。
enum AwakeDuration: Int, CaseIterable, Identifiable {
    case minutes30 = 30, hour1 = 60, hours2 = 120, hours4 = 240, hours8 = 480, unlimited = 0

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .minutes30: return "30 分钟"
        case .hour1: return "1 小时"
        case .hours2: return "2 小时"
        case .hours4: return "4 小时"
        case .hours8: return "8 小时"
        case .unlimited: return "不限"
        }
    }

    /// nil 表示不限时
    var seconds: TimeInterval? { rawValue == 0 ? nil : TimeInterval(rawValue * 60) }
}

/// 面板底部的一行提示。
struct Notice: Equatable, Identifiable {
    enum Kind { case info, warning }
    let id = UUID()
    let kind: Kind
    let text: String

    init(_ kind: Kind, _ text: String) {
        self.kind = kind
        self.text = text
    }
}

enum StopReason: Equatable {
    case user, timerEnded, lowBattery(Int), quit
}

/// 「醒着」的全部状态与动作。界面只读它的属性、调用它的方法。
@MainActor
@Observable
final class AwakeController {
    static let shared = AwakeController()
    static let lowBatteryThreshold = 20

    // MARK: 运行状态

    private(set) var isActive = false
    /// 本次开启的时刻（算「已持续」）
    private(set) var startDate: Date?
    /// 自动结束的时刻；不限时为 nil
    private(set) var endDate: Date?
    /// 当前这段计时的总长（画倒计时圆环用）；不限时为 nil
    private(set) var timerTotal: TimeInterval?
    /// 每秒刷新一次，驱动倒计时
    private(set) var now = Date()
    /// 本程序是否已经把系统睡眠禁用（disablesleep = 1）
    private(set) var lidApplied = false
    /// 系统睡眠当前是否被禁用（不论是谁禁用的）
    private(set) var systemSleepDisabled = false
    private(set) var lidAuthorized = false
    private(set) var isAuthorizing = false
    private(set) var power = PowerStatus(onBattery: false, level: nil)
    private(set) var launchAtLogin = false
    var notice: Notice?

    // MARK: 偏好（存在 UserDefaults 里）

    private(set) var duration: AwakeDuration
    private(set) var keepDisplayOn: Bool
    private(set) var lidMode: Bool
    private(set) var batteryGuard: Bool
    private(set) var showCountdownInMenuBar: Bool

    // MARK: 内部

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let touchesSystem: Bool
    // 断言名用英文：pmset -g assertions 显示不了非 ASCII 字符，中文名会变成空的 named: ""
    @ObservationIgnored private let systemAssertion = PowerAssertion(type: PowerAssertion.systemIdle, name: "Xingzhe: keeping Mac awake")
    @ObservationIgnored private let displayAssertion = PowerAssertion(type: PowerAssertion.displayIdle, name: "Xingzhe: keeping display on")
    @ObservationIgnored private let watchdog = LidWatchdog()
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var noticeTimer: Task<Void, Never>?
    @ObservationIgnored private var powerMonitor: PowerSourceMonitor?

    private enum Keys {
        static let duration = "duration"
        static let keepDisplayOn = "keepDisplayOn"
        static let lidMode = "lidMode"
        static let batteryGuard = "batteryGuard"
        static let showCountdown = "showCountdownInMenuBar"
        /// 本程序禁用了系统睡眠、还没恢复。崩溃后下次启动据此自动恢复。
        static let lidAppliedFlag = "lidAppliedFlag"
    }

    /// touchesSystem 为 false 时不碰 pmset、sudo 与登录项（自检用）；电源断言照常创建。
    init(defaults: UserDefaults = .standard, touchesSystem: Bool = true) {
        self.defaults = defaults
        self.touchesSystem = touchesSystem
        duration = AwakeDuration(rawValue: defaults.object(forKey: Keys.duration) as? Int ?? 0) ?? .unlimited
        keepDisplayOn = defaults.bool(forKey: Keys.keepDisplayOn)
        lidMode = defaults.bool(forKey: Keys.lidMode)
        batteryGuard = defaults.object(forKey: Keys.batteryGuard) as? Bool ?? true
        showCountdownInMenuBar = defaults.object(forKey: Keys.showCountdown) as? Bool ?? true
        power = PowerSourceMonitor.current()
        guard touchesSystem else { return }

        let monitor = PowerSourceMonitor { [weak self] status in
            MainActor.assumeIsolated { self?.powerChanged(status) }
        }
        monitor.start()
        powerMonitor = monitor
        recoverFromPreviousCrash()
        refreshSystemState()
    }

    // MARK: 给界面用的派生量

    var remaining: TimeInterval? { endDate.map { max(0, $0.timeIntervalSince(now)) } }

    /// 倒计时圆环还剩的比例（0…1）；不限时为 1
    var remainingFraction: Double {
        guard let remaining, let total = timerTotal, total > 0 else { return 1 }
        return min(1, max(0, remaining / total))
    }

    var elapsed: TimeInterval { startDate.map { now.timeIntervalSince($0) } ?? 0 }

    /// 未开启时的状态说明：提示点按杯子开启，并概括已预选的附加项
    var idleSubtitle: String {
        switch (keepDisplayOn, lidMode) {
        case (false, false): return "点按杯子开启 · 默认仅保后台不休眠"
        case (true, false):  return "点按杯子开启 · 同时启用屏幕常亮"
        case (false, true):  return "点按杯子开启 · 同时启用合盖不休眠"
        case (true, true):   return "点按杯子开启 · 含屏幕常亮与合盖不休眠"
        }
    }

    /// 开启中当前实际生效的范围说明
    var activeCapabilitiesText: String {
        switch (keepDisplayOn, lidApplied) {
        case (false, false): return "后台不休眠 · 屏幕可自动熄灭"
        case (true, false):  return "后台不休眠 · 屏幕常亮"
        case (false, true):  return "后台不休眠 · 合盖不休眠"
        case (true, true):   return "后台不休眠 · 屏幕常亮 · 合盖不休眠"
        }
    }

    /// 系统睡眠被禁用了，但不是本次开启造成的（可能是上次残留，或其他工具）
    var showsRestoreBanner: Bool { systemSleepDisabled && !lidApplied }

    var lowBattery: Bool {
        guard power.onBattery, let level = power.level else { return false }
        return level <= Self.lowBatteryThreshold
    }

    // MARK: 开关

    func toggle() {
        isActive ? deactivate(.user) : activate()
    }

    func activate() {
        guard !isActive else { return }
        if batteryGuard && lowBattery {
            show(.warning, "电量只剩 \(power.level ?? 0)%，为保护电池没有开启。可在设置里关掉「低电量时自动恢复」。")
            return
        }
        guard systemAssertion.acquire() else {
            show(.warning, "系统拒绝创建防休眠断言，请重试")
            return
        }
        if keepDisplayOn { displayAssertion.acquire() }
        let start = Date()
        now = start
        startDate = start
        setTimer(from: start)
        isActive = true
        notice = nil
        startTicker()
        if lidMode { applyLid(true) }
    }

    func deactivate(_ reason: StopReason = .user) {
        guard isActive else { return }
        ticker?.cancel()
        ticker = nil
        systemAssertion.release()
        displayAssertion.release()
        if lidApplied { applyLid(false) }
        isActive = false
        startDate = nil
        endDate = nil
        timerTotal = nil
        switch reason {
        case .timerEnded: show(.info, "时间到了，已恢复正常休眠")
        case .lowBattery(let level): show(.warning, "电量降到 \(level)%，已自动恢复正常休眠")
        case .user, .quit: break
        }
    }

    // MARK: 偏好

    func setDuration(_ newValue: AwakeDuration) {
        duration = newValue
        defaults.set(newValue.rawValue, forKey: Keys.duration)
        if isActive { setTimer(from: Date()) }   // 开启中改时长：从现在重新计时
    }

    func setKeepDisplayOn(_ on: Bool) {
        keepDisplayOn = on
        defaults.set(on, forKey: Keys.keepDisplayOn)
        guard isActive else { return }
        if on {
            displayAssertion.acquire()
        } else {
            displayAssertion.release()
        }
    }

    func setLidMode(_ on: Bool) {
        guard on else {
            lidMode = false
            defaults.set(false, forKey: Keys.lidMode)
            if lidApplied { applyLid(false) }
            return
        }
        guard touchesSystem else { return }
        if LidSleep.isAuthorized() {
            lidAuthorized = true
            enableLidMode()
        } else {
            requestLidAuthorization()
        }
    }

    func setBatteryGuard(_ on: Bool) {
        batteryGuard = on
        defaults.set(on, forKey: Keys.batteryGuard)
        checkBattery()
    }

    func setShowCountdownInMenuBar(_ on: Bool) {
        showCountdownInMenuBar = on
        defaults.set(on, forKey: Keys.showCountdown)
    }

    func setLaunchAtLogin(_ on: Bool) {
        guard touchesSystem else { return }
        do {
            try LoginItem.setEnabled(on)
        } catch {
            show(.warning, "没能修改登录项：\(error.localizedDescription)")
        }
        launchAtLogin = LoginItem.isEnabled
        if on && LoginItem.needsApproval {
            show(.info, "请在「系统设置 › 通用 › 登录项」里允许「醒着」")
            LoginItem.openSystemSettings()
        }
    }

    // MARK: 系统睡眠（合盖）

    /// 打开面板时调用：刷新授权、系统睡眠、登录项与电源状态。
    func refreshSystemState() {
        power = PowerSourceMonitor.current()
        guard touchesSystem else { return }
        systemSleepDisabled = LidSleep.isSleepDisabled()
        lidAuthorized = LidSleep.isAuthorized()
        launchAtLogin = LoginItem.isEnabled
    }

    /// 横幅上的「恢复」：有免密规则就直接恢复，没有就弹一次管理员密码框。
    func restoreSystemSleep() {
        guard touchesSystem else { return }
        do {
            if LidSleep.isAuthorized() {
                try LidSleep.setSleepDisabled(false)
            } else {
                try LidSleep.restoreWithAdminPrompt()
            }
            show(.info, "已恢复系统睡眠")
        } catch LidSleep.Failure.cancelled {
        } catch {
            show(.warning, describe(error))
        }
        defaults.set(false, forKey: Keys.lidAppliedFlag)
        systemSleepDisabled = LidSleep.isSleepDisabled()
    }

    func revokeLidAuthorization() {
        guard touchesSystem else { return }
        if lidApplied { applyLid(false) }
        runInBackground({ try LidSleep.revoke() }) { [weak self] error in
            guard let self else { return }
            if let error {
                if case LidSleep.Failure.cancelled = error { return }
                self.show(.warning, self.describe(error))
                return
            }
            self.lidMode = false
            self.defaults.set(false, forKey: Keys.lidMode)
            self.refreshSystemState()
            self.show(.info, "已移除合盖授权")
        }
    }

    // MARK: 退出

    func shutdown() {
        deactivate(.quit)
        powerMonitor?.stop()
    }

    func dismissNotice() {
        notice = nil
    }

#if SELFTEST
    /// 自检用：把本次计时改成 seconds 秒后结束；total 是这段计时的总长（默认等于 seconds）
    func _testSetTimer(seconds: TimeInterval, total: TimeInterval? = nil) {
        timerTotal = total ?? seconds
        endDate = Date().addingTimeInterval(seconds)
    }

    /// 自检用：模拟一次电源变化
    func _testPowerChanged(_ status: PowerStatus) {
        powerChanged(status)
    }

    /// 界面预览用：直接设定合盖相关的状态（不碰系统）
    func _testSetLidState(mode: Bool, authorized: Bool, applied: Bool, systemDisabled: Bool) {
        lidMode = mode
        lidAuthorized = authorized
        lidApplied = applied
        systemSleepDisabled = systemDisabled
    }

    /// 界面预览用：把开启时刻往前挪，模拟「已持续」一段时间
    func _testShiftStart(by seconds: TimeInterval) {
        startDate = startDate?.addingTimeInterval(-seconds)
    }
#endif

    // MARK: - 内部实现

    private func setTimer(from start: Date) {
        timerTotal = duration.seconds
        endDate = duration.seconds.map { start.addingTimeInterval($0) }
        now = start
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.tick()
            }
        }
    }

    private func tick() {
        now = Date()
        if let endDate, now >= endDate { deactivate(.timerEnded) }
    }

    private func powerChanged(_ status: PowerStatus) {
        power = status
        checkBattery()
    }

    private func checkBattery() {
        guard batteryGuard, isActive, lowBattery else { return }
        deactivate(.lowBattery(power.level ?? 0))
    }

    private func enableLidMode() {
        lidMode = true
        defaults.set(true, forKey: Keys.lidMode)
        if isActive { applyLid(true) }
    }

    private func requestLidAuthorization() {
        isAuthorizing = true
        runInBackground({ try LidSleep.authorize() }) { [weak self] error in
            guard let self else { return }
            self.isAuthorizing = false
            if let error {
                if case LidSleep.Failure.cancelled = error { return }
                self.show(.warning, self.describe(error))
                return
            }
            self.lidAuthorized = true
            self.enableLidMode()
            if self.isActive {
                self.show(.info, "授权完成，「合盖不休眠」已生效，以后切换不再询问密码")
            } else {
                self.show(.info, "授权完成，点按上方杯子开启后「合盖不休眠」即会生效")
            }
        }
    }

    /// 打开或关闭 disablesleep。打开时同时启动看门进程，关闭时先停掉它。
    private func applyLid(_ on: Bool) {
        guard touchesSystem else { return }
        do {
            if on {
                try LidSleep.setSleepDisabled(true)
                lidApplied = true
                defaults.set(true, forKey: Keys.lidAppliedFlag)
                watchdog.start()
            } else {
                watchdog.stop()
                try LidSleep.setSleepDisabled(false)
                lidApplied = false
                defaults.set(false, forKey: Keys.lidAppliedFlag)
            }
        } catch {
            if on {
                lidApplied = false
            } else {
                watchdog.start()   // 没恢复成功：看门进程继续兜底
            }
            show(.warning, describe(error))
        }
        systemSleepDisabled = LidSleep.isSleepDisabled()
    }

    /// 上次被强制退出时若没恢复系统睡眠（看门进程也没来得及），启动时补上。
    private func recoverFromPreviousCrash() {
        guard defaults.bool(forKey: Keys.lidAppliedFlag) else { return }
        if LidSleep.isSleepDisabled() {
            if (try? LidSleep.setSleepDisabled(false)) != nil {
                show(.info, "上次退出时「合盖不休眠」没来得及关闭，已自动恢复系统睡眠")
                defaults.set(false, forKey: Keys.lidAppliedFlag)
            }
        } else {
            defaults.set(false, forKey: Keys.lidAppliedFlag)
        }
    }

    private func show(_ kind: Notice.Kind, _ text: String) {
        let newNotice = Notice(kind, text)
        notice = newNotice
        noticeTimer?.cancel()
        guard kind == .info else { return }   // 普通提示 8 秒后自动消失，警告留到用户关掉
        noticeTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self, self.notice?.id == newNotice.id else { return }
            self.notice = nil
        }
    }

    private func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    /// 在后台线程跑会阻塞的操作（例如等待管理员密码框），完成后回到主线程。
    private func runInBackground(_ work: @escaping @Sendable () throws -> Void,
                                 completion: @escaping @MainActor (Error?) -> Void) {
        Task.detached {
            var failure: Error?
            do { try work() } catch { failure = error }
            let result = failure
            await MainActor.run { completion(result) }
        }
    }
}
