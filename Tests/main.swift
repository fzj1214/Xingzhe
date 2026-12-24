// 「醒着」自检：把核心逻辑真实跑一遍（不改系统睡眠设置、不碰 sudoers、不弹密码框）。
// 用法：./test.sh（多文件编译时只有 main.swift 能写顶层代码，所以文件叫这个名字）
import AppKit
import Foundation

var failures = 0
var passes = 0

func check(_ condition: Bool, _ label: String, _ detail: @autoclosure () -> String = "") {
    if condition {
        passes += 1
        print("  ✓ \(label)")
    } else {
        failures += 1
        print("  ✗ \(label)  \(detail())")
    }
}

func assertionNames() -> String {
    (try? Shell.run("/usr/bin/pmset", ["-g", "assertions"]).output) ?? ""
}

func spin(_ seconds: TimeInterval) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

print("== 时间文字")
check(TimeText.countdown(3725) == "1:02:05", "countdown 3725 秒", TimeText.countdown(3725))
check(TimeText.countdown(59.2) == "1:00", "countdown 向上取整", TimeText.countdown(59.2))
check(TimeText.countdown(0.4) == "0:01", "countdown 最后一秒", TimeText.countdown(0.4))
check(TimeText.countdown(-3) == "0:00", "countdown 负数归零", TimeText.countdown(-3))
check(TimeText.compact(3725) == "1:03", "compact 1 小时 2 分 5 秒 → 1:03", TimeText.compact(3725))
check(TimeText.compact(3600) == "1:00", "compact 整 1 小时", TimeText.compact(3600))
check(TimeText.compact(1500) == "25分", "compact 25 分钟", TimeText.compact(1500))
check(TimeText.compact(61) == "2分", "compact 61 秒 → 2分", TimeText.compact(61))
check(TimeText.compact(42) == "42秒", "compact 42 秒", TimeText.compact(42))
check(TimeText.elapsed(30) == "不到 1 分钟", "elapsed 30 秒", TimeText.elapsed(30))
check(TimeText.elapsed(720) == "12 分钟", "elapsed 12 分钟", TimeText.elapsed(720))
check(TimeText.elapsed(3600) == "1 小时", "elapsed 1 小时", TimeText.elapsed(3600))
check(TimeText.elapsed(7500) == "2 小时 5 分钟", "elapsed 2 小时 5 分钟", TimeText.elapsed(7500))
var shanghai = Calendar(identifier: .gregorian)
shanghai.timeZone = TimeZone(identifier: "Asia/Shanghai")!
let base = shanghai.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 22, minute: 10))!
check(TimeText.clock(base.addingTimeInterval(3600), now: base, calendar: shanghai) == "23:10", "clock 今天")
check(TimeText.clock(base.addingTimeInterval(4 * 3600), now: base, calendar: shanghai) == "明天 02:10", "clock 明天",
      TimeText.clock(base.addingTimeInterval(4 * 3600), now: base, calendar: shanghai))
check(TimeText.clock(base.addingTimeInterval(50 * 3600), now: base, calendar: shanghai) == "11月12日 00:10", "clock 更远",
      TimeText.clock(base.addingTimeInterval(50 * 3600), now: base, calendar: shanghai))

print("== pmset 输出解析与免密规则")
check(LidSleep.parseSleepDisabled("System-wide power settings:\n SleepDisabled\t\t1\n sleep 0"), "识别 SleepDisabled 1")
check(!LidSleep.parseSleepDisabled(" SleepDisabled\t\t0\n"), "识别 SleepDisabled 0")
check(!LidSleep.parseSleepDisabled(" sleep 1\n displaysleep 10\n"), "没有该行视为未禁用")
check(!LidSleep.parseSleepDisabled(" SleepDisabled 10"), "不把 10 误认成 1")
let draft = FileManager.default.temporaryDirectory.appendingPathComponent("xingzhe-selftest-sudoers")
try LidSleep.ruleText(user: NSUserName()).write(to: draft, atomically: true, encoding: .utf8)
let visudo = try Shell.run("/usr/sbin/visudo", ["-cf", draft.path])
check(visudo.status == 0, "规则文本通过 visudo 语法检查", visudo.output)
try? FileManager.default.removeItem(at: draft)
check(LidSleep.appleScriptEscaped(#"a "b" \c"#) == #"a \"b\" \\c"#, "AppleScript 字符串转义")
// 授权脚本：只编译、不执行（不会弹密码框）
let scpt = FileManager.default.temporaryDirectory.appendingPathComponent("xingzhe-selftest.scpt")
let script = LidSleep.adminScript(LidSleep.installCommand(draftPath: "/tmp/草稿 \"引号\".txt"), prompt: "「醒着」需要一次授权")
let compiled = try Shell.run("/usr/bin/osacompile", ["-o", scpt.path, "-e", script])
check(compiled.status == 0, "管理员授权脚本能通过 AppleScript 编译", compiled.output)
try? FileManager.default.removeItem(at: scpt)

// 安装命令：装到临时位置（不改属主），检查结果；语法错误的规则必须被 visudo 拦下
let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("xingzhe-install-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
let good = tmpDir.appendingPathComponent("draft-good"), bad = tmpDir.appendingPathComponent("draft-bad")
try LidSleep.ruleText(user: NSUserName()).write(to: good, atomically: true, encoding: .utf8)
try "这不是 sudoers 语法 ALL=(\n".write(to: bad, atomically: true, encoding: .utf8)
let target1 = tmpDir.appendingPathComponent("rule-good"), target2 = tmpDir.appendingPathComponent("rule-bad")
let r1 = try Shell.run("/bin/sh", ["-c", LidSleep.installCommand(draftPath: good.path, target: target1.path, asRoot: false)])
let mode = (try? FileManager.default.attributesOfItem(atPath: target1.path)[.posixPermissions] as? Int) ?? -1
check(r1.status == 0 && mode == 0o440, "安装命令：合法规则装好，权限 0440", "status \(r1.status) mode \(String(mode, radix: 8)) \(r1.output)")
let r2 = try Shell.run("/bin/sh", ["-c", LidSleep.installCommand(draftPath: bad.path, target: target2.path, asRoot: false)])
check(r2.status != 0 && !FileManager.default.fileExists(atPath: target2.path), "安装命令：语法错误的规则被 visudo 拦下，什么都不装")
try? FileManager.default.removeItem(at: tmpDir)

let realState = LidSleep.isSleepDisabled()
let hasPasswordlessPmset = (try? Shell.run(LidSleep.sudo, ["-n", "-l", LidSleep.pmset, "-a", "disablesleep", "1"]).status == 0) ?? false
if !LidSleep.isAuthorized() && !hasPasswordlessPmset {
    // 没有授权时：sudo -n 直接失败、不弹密码框，系统设置不变
    var thrownNotAuthorized = false
    do { try LidSleep.setSleepDisabled(true) } catch LidSleep.Failure.notAuthorized { thrownNotAuthorized = true } catch {}
    check(thrownNotAuthorized && LidSleep.isSleepDisabled() == realState, "未授权时切换会安全失败，系统睡眠设置不变")
}
print("    （当前系统：睡眠\(realState ? "已禁用" : "正常")；免密规则\(LidSleep.isAuthorized() ? "已生效" : "未安装")）")

print("== 电源断言")
let probe = PowerAssertion(type: PowerAssertion.systemIdle, name: "Xingzhe selftest: system")
check(probe.acquire() && probe.isHeld, "创建断言")
check(assertionNames().contains("Xingzhe selftest: system"), "pmset -g assertions 里能看到它")
probe.release()
check(!probe.isHeld && !assertionNames().contains("Xingzhe selftest: system"), "释放后消失")

print("== 电源状态")
let status = PowerSourceMonitor.current()
check(status.level.map { (0...100).contains($0) } ?? true, "电量在 0–100 之间", "\(String(describing: status.level))")
print("    （当前：\(status.onBattery ? "电池供电" : "接通电源")，电量 \(status.level.map { "\($0)%" } ?? "无电池")）")

print("== 看门进程")
let marker = FileManager.default.temporaryDirectory.appendingPathComponent("xingzhe-watchdog-\(UUID().uuidString)")
let shortLived = Process()
shortLived.executableURL = URL(fileURLWithPath: "/bin/sleep")
shortLived.arguments = ["1"]
try shortLived.run()
let dog = LidWatchdog(watchedPID: shortLived.processIdentifier, restoreCommand: "/usr/bin/touch '\(marker.path)'")
dog.start()
check(dog.isRunning, "看门进程已启动")
spin(4.5)
check(FileManager.default.fileExists(atPath: marker.path), "被盯的进程退出后 2 秒内执行了恢复命令")
try? FileManager.default.removeItem(at: marker)

let longLived = Process()
longLived.executableURL = URL(fileURLWithPath: "/bin/sleep")
longLived.arguments = ["30"]
try longLived.run()
let dog2 = LidWatchdog(watchedPID: longLived.processIdentifier, restoreCommand: "/usr/bin/touch '\(marker.path)'")
dog2.start()
spin(0.5)
dog2.stop()
longLived.terminate()
spin(3.5)
check(!FileManager.default.fileExists(atPath: marker.path), "正常 stop() 之后不会再执行恢复命令")
try? FileManager.default.removeItem(at: marker)

print("== 控制器")
MainActor.assumeIsolated {
    let suite = "xingzhe.selftest.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let c = AwakeController(defaults: defaults, touchesSystem: false)
    check(!c.isActive && c.duration == .unlimited && c.batteryGuard && c.showCountdownInMenuBar, "默认值：未开启、不限时、低电量保护开、菜单栏倒计时开")
    c._testPowerChanged(PowerStatus(onBattery: false, level: 80))

    c.activate()
    check(c.isActive && c.endDate == nil, "开启（不限时）")
    check(c.activeCapabilitiesText == "后台不休眠 · 屏幕可自动熄灭", "开启默认范围文案", c.activeCapabilitiesText)
    check(assertionNames().contains("Xingzhe: keeping Mac awake"), "系统断言已创建")
    check(!assertionNames().contains("Xingzhe: keeping display on"), "屏幕常亮默认不开")
    c.setKeepDisplayOn(true)
    check(c.activeCapabilitiesText == "后台不休眠 · 屏幕常亮", "开启屏幕常亮范围文案", c.activeCapabilitiesText)
    check(assertionNames().contains("Xingzhe: keeping display on"), "打开屏幕常亮：显示器断言已创建")
    c._testSetLidState(mode: true, authorized: true, applied: true, systemDisabled: true)
    check(c.activeCapabilitiesText == "后台不休眠 · 屏幕常亮 · 合盖不休眠", "常亮与合盖同开范围文案", c.activeCapabilitiesText)
    c.setKeepDisplayOn(false)
    check(c.activeCapabilitiesText == "后台不休眠 · 合盖不休眠", "仅开合盖范围文案", c.activeCapabilitiesText)
    check(!assertionNames().contains("Xingzhe: keeping display on"), "关闭屏幕常亮：显示器断言已释放")
    c._testSetLidState(mode: false, authorized: false, applied: false, systemDisabled: false)

    c.setDuration(.hour1)
    let left = c.remaining ?? -1
    check(abs(left - 3600) < 2 && c.remainingFraction > 0.99, "开启中改成 1 小时：从现在重新计时", "\(left)")
    c.deactivate()
    check(!c.isActive && !assertionNames().contains("Xingzhe: keeping Mac awake"), "关闭后断言全部释放")
    check(c.idleSubtitle == "点按杯子开启 · 默认仅保后台不休眠", "未开启默认说明", c.idleSubtitle)
    c.setKeepDisplayOn(true)
    check(c.idleSubtitle == "点按杯子开启 · 同时启用屏幕常亮", "未开启预选常亮说明", c.idleSubtitle)
    c._testSetLidState(mode: true, authorized: true, applied: false, systemDisabled: false)
    check(c.idleSubtitle == "点按杯子开启 · 含屏幕常亮与合盖不休眠", "未开启预选双项说明", c.idleSubtitle)
    c.setKeepDisplayOn(false)
    check(c.idleSubtitle == "点按杯子开启 · 同时启用合盖不休眠", "未开启预选合盖说明", c.idleSubtitle)
    c._testSetLidState(mode: false, authorized: false, applied: false, systemDisabled: false)

    c.activate()
    c._testSetTimer(seconds: 2)
    spin(3.5)
    check(!c.isActive, "计时到点自动关闭")
    check(c.notice?.text.contains("时间到了") == true, "并给出提示", c.notice?.text ?? "无提示")
    check(!assertionNames().contains("Xingzhe: keeping Mac awake"), "到点后断言已释放")

    c._testPowerChanged(PowerStatus(onBattery: true, level: 15))
    c.activate()
    check(!c.isActive && c.notice?.kind == .warning, "电池 15% 时拒绝开启", c.notice?.text ?? "")
    c._testPowerChanged(PowerStatus(onBattery: true, level: 60))
    c.activate()
    check(c.isActive, "电池 60% 时可以开启")
    c._testPowerChanged(PowerStatus(onBattery: true, level: 19))
    check(!c.isActive && c.notice?.text.contains("19%") == true, "开启中电量降到 19%：自动关闭", c.notice?.text ?? "")
    c.setBatteryGuard(false)
    c.activate()
    check(c.isActive, "关掉低电量保护后，低电量也能开启")
    c.deactivate()

    c.setDuration(.hours2)
    c.setShowCountdownInMenuBar(false)
    let reloaded = AwakeController(defaults: defaults, touchesSystem: false)
    check(reloaded.duration == .hours2 && !reloaded.showCountdownInMenuBar && !reloaded.batteryGuard,
          "偏好写入 UserDefaults，重新启动后还在")
}

print("")
print(failures == 0 ? "全部通过（\(passes) 项）" : "\(failures) 项未通过（共 \(passes + failures) 项）")
exit(failures == 0 ? 0 : 1)
