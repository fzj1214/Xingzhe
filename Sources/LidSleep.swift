import Foundation

/// 合盖不休眠。
///
/// IOKit 断言只能阻止「空闲睡眠」，合上屏幕仍会睡。真正关掉睡眠要靠 `pmset -a disablesleep 1`，
/// 而它必须以 root 运行。原版 Macchiato 为此装一个经 SMAppService 注册的特权助手，那要求开发者签名；
/// 这里改为请用户授权一次：在 /etc/sudoers.d/xingzhe 写一条只放行
/// `pmset -a disablesleep 0` 与 `pmset -a disablesleep 1` 的免密规则，之后用 `sudo -n` 切换。
enum LidSleep {
    static let rulePath = "/etc/sudoers.d/xingzhe"
    static let pmset = "/usr/bin/pmset"
    static let sudo = "/usr/bin/sudo"

    enum Failure: LocalizedError {
        case cancelled
        case notAuthorized
        case unsupportedUserName(String)
        case commandFailed(String)
        case verifyFailed(expectDisabled: Bool)

        var errorDescription: String? {
            switch self {
            case .cancelled:
                return "已取消授权"
            case .notAuthorized:
                return "还没有合盖授权，请重新打开「合盖不休眠」完成授权"
            case .unsupportedUserName(let name):
                return "用户名「\(name)」含有无法写入规则的字符"
            case .commandFailed(let message):
                return message.isEmpty ? "命令执行失败" : message
            case .verifyFailed(let expectDisabled):
                return expectDisabled ? "已发出指令，但系统睡眠仍未禁用" : "已发出指令，但系统睡眠仍处于禁用状态"
            }
        }
    }

    // MARK: 查询

    /// 系统当前是否禁用了睡眠：`pmset -g` 里出现「SleepDisabled 1」。
    static func isSleepDisabled() -> Bool {
        guard let result = try? Shell.run(pmset, ["-g"]) else { return false }
        return parseSleepDisabled(result.output)
    }

    static func parseSleepDisabled(_ pmsetOutput: String) -> Bool {
        pmsetOutput.range(of: #"SleepDisabled\s+1\b"#, options: .regularExpression) != nil
    }

    /// 免密规则是否已经生效：`sudo -n -l <命令>` 能直接通过即为生效。
    static func isAuthorized() -> Bool {
        guard FileManager.default.fileExists(atPath: rulePath) else { return false }
        guard let result = try? Shell.run(sudo, ["-n", "-l", pmset, "-a", "disablesleep", "1"]) else { return false }
        return result.status == 0
    }

    // MARK: 切换

    /// 用免密规则切换，并回读 `pmset -g` 确认已经生效。
    static func setSleepDisabled(_ disabled: Bool) throws {
        let result = try Shell.run(sudo, ["-n", pmset, "-a", "disablesleep", disabled ? "1" : "0"])
        guard result.status == 0 else {
            if result.output.localizedCaseInsensitiveContains("password") { throw Failure.notAuthorized }
            throw Failure.commandFailed(result.output)
        }
        guard isSleepDisabled() == disabled else { throw Failure.verifyFailed(expectDisabled: disabled) }
    }

    /// 没有免密规则时的兜底：弹一次管理员密码框，直接恢复系统睡眠。
    static func restoreWithAdminPrompt() throws {
        try runAsAdmin("\(pmset) -a disablesleep 0", prompt: "「醒着」要恢复系统睡眠（pmset -a disablesleep 0）。")
        guard !isSleepDisabled() else { throw Failure.verifyFailed(expectDisabled: false) }
    }

    // MARK: 授权

    static func ruleText(user: String) -> String {
        """
        # 由「醒着」写入：允许 \(user) 不输入密码切换合盖休眠，只放行下面两条命令。
        # 删除本文件即可撤销，也可以在「醒着」的设置菜单里选「移除合盖授权」。
        \(user) ALL=(root) NOPASSWD: \(pmset) -a disablesleep 0, \(pmset) -a disablesleep 1

        """
    }

    /// 弹出管理员密码框，校验规则语法后安装到 /etc/sudoers.d。会阻塞到对话框关闭，请在后台调用。
    static func authorize() throws {
        let user = NSUserName()
        guard user.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.-]*$"#, options: .regularExpression) != nil else {
            throw Failure.unsupportedUserName(user)
        }
        let draft = FileManager.default.temporaryDirectory
            .appendingPathComponent("xingzhe-sudoers-\(UUID().uuidString)")
        try ruleText(user: user).write(to: draft, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: draft) }

        try runAsAdmin(installCommand(draftPath: draft.path),
                       prompt: "「醒着」需要一次授权：之后开关「合盖不休眠」不再询问密码。只放行 pmset disablesleep 这一条命令，可随时在设置菜单里移除。")
        guard isAuthorized() else { throw Failure.commandFailed("规则已写入，但没有生效") }
    }

    /// 恢复系统睡眠并删除免密规则。
    static func revoke() throws {
        try runAsAdmin("\(pmset) -a disablesleep 0; /bin/rm -f '\(rulePath)'",
                       prompt: "「醒着」将移除合盖授权，并恢复系统睡眠。")
    }

    /// visudo 先检查语法，通过了才以 0440（root:wheel）装进 sudoers.d；语法有误则什么都不改。
    /// asRoot 为 false 只在自检里用：把规则装到临时位置、不改属主。
    static func installCommand(draftPath: String, target: String = rulePath, asRoot: Bool = true) -> String {
        let owner = asRoot ? " -o root -g wheel" : ""
        return "/usr/sbin/visudo -cf '\(draftPath)' >/dev/null"
            + " && /usr/bin/install -m 0440\(owner) '\(draftPath)' '\(target)'"
    }

    /// 以管理员身份执行一条 shell 命令的 AppleScript（系统会弹出密码框）。
    static func adminScript(_ shellCommand: String, prompt: String) -> String {
        "do shell script \"\(appleScriptEscaped(shellCommand))\""
            + " with prompt \"\(appleScriptEscaped(prompt))\" with administrator privileges"
    }

    private static func runAsAdmin(_ shellCommand: String, prompt: String) throws {
        let result = try Shell.run("/usr/bin/osascript", ["-e", adminScript(shellCommand, prompt: prompt)])
        guard result.status == 0 else {
            if result.output.contains("-128") { throw Failure.cancelled }   // 用户点了「取消」
            throw Failure.commandFailed(result.output)
        }
    }

    static func appleScriptEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}

/// 看门进程：开启「合盖不休眠」时启动一个很小的 sh 进程盯住本程序。
/// 本程序若被强制退出或崩溃，它在 2 秒内发现，并用免密规则恢复系统睡眠，
/// 免得 Mac 装进包里还一直醒着。正常关闭时由本程序先恢复、再把它结束掉。
final class LidWatchdog {
    private var process: Process?
    private let watchedPID: Int32
    private let restoreCommand: String

    init(watchedPID: Int32 = ProcessInfo.processInfo.processIdentifier,
         restoreCommand: String = "\(LidSleep.sudo) -n \(LidSleep.pmset) -a disablesleep 0") {
        self.watchedPID = watchedPID
        self.restoreCommand = restoreCommand
    }

    var isRunning: Bool { process?.isRunning ?? false }

    func start() {
        stop()
        let script = "while /bin/kill -0 \(watchedPID) 2>/dev/null; do /bin/sleep 2; done; \(restoreCommand)"
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", script]
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        do {
            try child.run()
            process = child
        } catch {
            process = nil
        }
    }

    func stop() {
        guard let child = process else { return }
        // 本程序忽略了 SIGTERM（改由信号源优雅退出），子进程继承了「忽略」，所以要用 SIGKILL
        if child.isRunning { kill(child.processIdentifier, SIGKILL) }
        process = nil
    }
}
