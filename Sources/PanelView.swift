import AppKit
import SwiftUI

/// 点菜单栏图标弹出的面板。
struct PanelView: View {
    @Environment(AwakeController.self) private var c

    var body: some View {
        VStack(spacing: 0) {
            header
            HeroToggle()
                .padding(.top, 4)
            statusText
                .padding(.top, 12)
            DurationPicker()
                .padding(.top, 18)
            OptionsCard()
                .padding(.top, 14)
            if c.showsRestoreBanner {
                RestoreBanner()
                    .padding(.top, 10)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            if let notice = c.notice {
                NoticeRow(notice: notice)
                    .padding(.top, 10)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(width: 300)
        .animation(.snappy(duration: 0.28), value: c.isActive)
        .animation(.easeInOut(duration: 0.18), value: c.keepDisplayOn)
        .animation(.easeInOut(duration: 0.18), value: c.lidMode)
        .animation(.easeInOut(duration: 0.2), value: c.notice)
        .animation(.easeInOut(duration: 0.2), value: c.showsRestoreBanner)
        .onAppear { c.refreshSystemState() }
    }

    private var header: some View {
        HStack(alignment: .center) {
            Text("醒着")
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            SettingsMenu()
        }
    }

    private var statusText: some View {
        VStack(spacing: 4) {
            Text(c.isActive ? "保持唤醒中" : "未开启防休眠")
                .font(.system(size: 15, weight: .semibold))
                .contentTransition(.opacity)
            if c.isActive {
                Text(c.activeCapabilitiesText)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.accentText)
                    .contentTransition(.opacity)
                    .transition(.opacity)
            }
            Text(subtitle)
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
        }
    }

    private var subtitle: String {
        guard c.isActive else { return c.idleSubtitle }
        if let remaining = c.remaining, let end = c.endDate {
            return "还剩 \(TimeText.countdown(remaining)) · \(TimeText.clock(end, now: c.now)) 恢复休眠"
        }
        return "已持续 \(TimeText.elapsed(c.elapsed)) · 直到手动关闭"
    }
}

// MARK: - 大按钮

private struct HeroToggle: View {
    @Environment(AwakeController.self) private var c
    @State private var hovering = false

    private let ring: CGFloat = 122
    private let disc: CGFloat = 98

    var body: some View {
        Button { c.toggle() } label: {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.07), lineWidth: 4)
                    .frame(width: ring, height: ring)
                if c.isActive {
                    Circle()
                        .trim(from: 0, to: c.remainingFraction)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: ring, height: ring)
                        .animation(.linear(duration: 1), value: c.remainingFraction)
                        .transition(.opacity)
                }
                Circle()
                    .fill(c.isActive
                          ? AnyShapeStyle(Theme.gradient)
                          : AnyShapeStyle(hovering ? Theme.fillHover : Theme.fill))
                    .frame(width: disc, height: disc)
                    .shadow(color: c.isActive ? Theme.accent.opacity(0.38) : .clear, radius: 14, y: 6)
                Image(systemName: c.isActive ? "cup.and.heat.waves.fill" : "cup.and.saucer")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(c.isActive ? Color.white : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: ring + 8, height: ring + 8)
            .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .onHover { hovering = $0 }
        .help(c.isActive ? "点按关闭防休眠，恢复系统默认设置" : "点按开启防休眠（默认阻止系统空闲休眠）")
        .accessibilityLabel(c.isActive ? "关闭防休眠" : "开启防休眠")
    }
}

// MARK: - 时长

private struct DurationPicker: View {
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("持续时间")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.leading, 2)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(AwakeDuration.allCases) { DurationChip(duration: $0) }
            }
        }
    }
}

private struct DurationChip: View {
    @Environment(AwakeController.self) private var c
    let duration: AwakeDuration
    @State private var hovering = false

    private var selected: Bool { c.duration == duration }

    private var foregroundColor: Color {
        guard selected else { return Color.primary.opacity(0.85) }
        return c.isActive ? Theme.accentText : Color.primary
    }

    private var backgroundFill: Color {
        guard selected else { return hovering ? Theme.fillHover : Theme.fill }
        return c.isActive ? Theme.accent.opacity(0.15) : Color.primary.opacity(0.10)
    }

    private var borderColor: Color {
        guard selected else { return .clear }
        return c.isActive ? Theme.accent.opacity(0.5) : Color.primary.opacity(0.24)
    }

    var body: some View {
        Button { c.setDuration(duration) } label: {
            Text(duration.label)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(foregroundColor)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(backgroundFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: selected)
        .animation(.easeOut(duration: 0.2), value: c.isActive)
    }
}

// MARK: - 两个开关

private struct OptionsCard: View {
    @Environment(AwakeController.self) private var c

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text("唤醒选项")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if !c.isActive {
                    Text("开启后生效")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 2)

            VStack(spacing: 0) {
                OptionRow(
                    icon: "display",
                    title: "屏幕常亮",
                    subtitle: "开盖或外接屏时不自动熄灭",
                    isOn: Binding(get: { c.keepDisplayOn }, set: { c.setKeepDisplayOn($0) }),
                    active: c.isActive
                )
                Divider().padding(.leading, 40)
                OptionRow(
                    icon: "laptopcomputer",
                    title: "合盖不休眠",
                    subtitle: c.lidAuthorized ? "合盖后熄屏，后台继续运行" : "合盖后后台运行，首次需授权",
                    isOn: Binding(get: { c.lidMode }, set: { c.setLidMode($0) }),
                    active: c.isActive,
                    busy: c.isAuthorizing
                )
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.fill))
        }
    }
}

private struct OptionRow: View {
    let icon: String
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    var active = true
    var busy = false

    private var iconColor: Color {
        guard isOn else { return Color.secondary }
        return active ? Theme.accent : Color.primary.opacity(0.72)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(iconColor)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if busy {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 34)
            } else {
                Toggle(title, isOn: $isOn)
                    .toggleStyle(CapsuleSwitchStyle(active: active))
                    .labelsHidden()
                    .accessibilityLabel(title)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .onTapGesture { if !busy { isOn.toggle() } }   // 点整行文字也能切换
    }
}

// MARK: - 横幅与提示

private struct RestoreBanner: View {
    @Environment(AwakeController.self) private var c

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
            Text("系统睡眠目前处于禁用状态")
                .font(.system(size: 12))
            Spacer(minLength: 6)
            Button("恢复") { c.restoreSystemSleep() }
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.orange.opacity(0.12)))
    }
}

private struct NoticeRow: View {
    @Environment(AwakeController.self) private var c
    let notice: Notice

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: notice.kind == .warning ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(notice.kind == .warning ? Color.orange : Theme.accent)
                .padding(.top, 1)
            Text(notice.text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button { c.dismissNotice() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(.horizontal, 2)
    }
}

// MARK: - 设置菜单

private struct SettingsMenu: View {
    @Environment(AwakeController.self) private var c

    var body: some View {
        Menu {
            Toggle("低电量时自动恢复（\(AwakeController.lowBatteryThreshold)%）",
                   isOn: Binding(get: { c.batteryGuard }, set: { c.setBatteryGuard($0) }))
            Toggle("菜单栏显示剩余时间",
                   isOn: Binding(get: { c.showCountdownInMenuBar }, set: { c.setShowCountdownInMenuBar($0) }))
            Toggle("登录时自动打开",
                   isOn: Binding(get: { c.launchAtLogin }, set: { c.setLaunchAtLogin($0) }))
            Divider()
            if c.lidAuthorized {
                Button("移除合盖授权…") { c.revokeLidAuthorization() }
            }
            Button("关于「醒着」") { AboutPanel.show() }
            Divider()
            Button("退出") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("设置")
    }
}

// MARK: - 关于

enum AboutPanel {
    @MainActor
    static func show() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let body: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ]
        let credits = NSMutableAttributedString(string: "一键让 Mac 保持唤醒的菜单栏小工具。\n思路参考开源项目 ", attributes: body)
        var link = body
        link[.link] = URL(string: "https://github.com/ObservedObserver/Macchiato")!
        credits.append(NSAttributedString(string: "Macchiato", attributes: link))
        credits.append(NSAttributedString(string: "（Apache-2.0）。", attributes: body))
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}
