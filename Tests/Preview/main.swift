// 界面预览：把菜单栏面板放进普通窗口，按几种典型状态各截一张图，检查设计用。
// 用法：./preview.sh  → build/preview/*.png
// 窗口放在桌面层（压在所有窗口后面），基本不打扰桌面；screencapture -l 截的是窗口自身内容，被遮住也能截到。
import AppKit
import SwiftUI

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/preview")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

struct Scenario {
    let name: String
    let dark: Bool
    let setup: @MainActor (AwakeController) -> Void
}

let scenarios: [Scenario] = [
    Scenario(name: "1-off-light", dark: false) { c in
        c._testPowerChanged(PowerStatus(onBattery: false, level: 76))
    },
    Scenario(name: "2-timer-light", dark: false) { c in
        c._testPowerChanged(PowerStatus(onBattery: false, level: 76))
        c.setDuration(.hours2)
        c.setKeepDisplayOn(true)
        c.activate()
        c._testSetTimer(seconds: 5025, total: 7200)
        c._testSetLidState(mode: false, authorized: false, applied: false, systemDisabled: false)
    },
    Scenario(name: "3-lid-dark", dark: true) { c in
        c._testPowerChanged(PowerStatus(onBattery: false, level: 76))
        c.setDuration(.unlimited)
        c.activate()
        c._testShiftStart(by: 47 * 60)
        c._testSetLidState(mode: true, authorized: true, applied: true, systemDisabled: true)
    },
    Scenario(name: "4-notice-dark", dark: true) { c in
        c._testPowerChanged(PowerStatus(onBattery: false, level: 76))
        c.setDuration(.hour1)
        c._testSetLidState(mode: false, authorized: false, applied: false, systemDisabled: true)
        c.notice = Notice(.info, "时间到了，已恢复正常休眠")
    },
    Scenario(name: "5-timer-dark", dark: true) { c in
        c._testPowerChanged(PowerStatus(onBattery: true, level: 64))
        c.setDuration(.minutes30)
        c.activate()
        c._testSetTimer(seconds: 412, total: 1800)
        c._testSetLidState(mode: false, authorized: true, applied: false, systemDisabled: false)
    },
    Scenario(name: "6-off-preset-dark", dark: true) { c in
        c._testPowerChanged(PowerStatus(onBattery: false, level: 76))
        c.setDuration(.unlimited)
        c.setKeepDisplayOn(true)
        c._testSetLidState(mode: true, authorized: true, applied: false, systemDisabled: false)
    },
]

var windows: [(NSWindow, String)] = []
var controllers: [AwakeController] = []

MainActor.assumeIsolated {
    for (k, scenario) in scenarios.enumerated() {
        let suite = "xingzhe.preview.\(k)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let controller = AwakeController(defaults: defaults, touchesSystem: false)
        scenario.setup(controller)
        controllers.append(controller)

        let hosting = NSHostingView(rootView: PanelView().environment(controller))
        let size = hosting.fittingSize
        // 背后垫一层和菜单栏面板相同的毛玻璃材质
        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .menu
        effect.blendingMode = .behindWindow
        effect.state = .active
        hosting.frame = effect.bounds
        effect.addSubview(hosting)

        let col = k % 3, row = k / 3
        let window = NSWindow(contentRect: NSRect(x: 40 + CGFloat(col) * 330, y: 60 + CGFloat(row) * 460,
                                                  width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.appearance = NSAppearance(named: scenario.dark ? .darkAqua : .aqua)
        window.contentView = effect
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.orderFrontRegardless()
        windows.append((window, scenario.name))
    }
}

// 等 SwiftUI 布局、动画与毛玻璃都渲染完，再逐个截图
RunLoop.main.run(until: Date().addingTimeInterval(1.5))
for (window, name) in windows {
    let path = outDir.appendingPathComponent("\(name).png").path
    let shot = Process()
    shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    shot.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", path]
    try? shot.run()
    shot.waitUntilExit()
    print("预览：\(path)")
}
exit(0)
