import AppKit
import SwiftUI

@main
struct XingzheApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var controller = AwakeController.shared

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environment(controller)
        } label: {
            MenuBarLabel(controller: controller)
        }
        .menuBarExtraStyle(.window)
    }
}

/// 菜单栏上的图标：关闭时是一只空杯子，开启时杯子冒热气；限时模式下可在旁边显示剩余时间。
struct MenuBarLabel: View {
    let controller: AwakeController

    var body: some View {
        if controller.isActive, controller.showCountdownInMenuBar, let remaining = controller.remaining {
            HStack(spacing: 3) {
                Image(systemName: "cup.and.heat.waves.fill")
                Text(TimeText.compact(remaining))
                    .monospacedDigit()
            }
        } else {
            Image(systemName: controller.isActive ? "cup.and.heat.waves.fill" : "cup.and.saucer")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var terminateSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `kill`（SIGTERM）也走正常退出流程，从而恢复系统睡眠、结束看门进程
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        terminateSource = source
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AwakeController.shared.shutdown() }
    }
}
