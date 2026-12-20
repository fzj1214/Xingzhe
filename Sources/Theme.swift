import AppKit
import SwiftUI

/// 配色：中性底色 + 一种暖橙强调色（像一杯刚冲好的咖啡），深浅色模式各取一档。
enum Theme {
    static let accent = dynamic(light: (0.93, 0.53, 0.20), dark: (0.98, 0.64, 0.30))
    /// 强调色上的文字：浅色模式下要更深一点才读得清
    static let accentText = dynamic(light: (0.72, 0.36, 0.08), dark: (1.00, 0.72, 0.40))
    static let gradient = LinearGradient(
        colors: [Color(.sRGB, red: 1.00, green: 0.75, blue: 0.39), Color(.sRGB, red: 0.93, green: 0.52, blue: 0.19)],
        startPoint: .top, endPoint: .bottom
    )
    /// 卡片、未选中按钮的底色
    static let fill = Color.primary.opacity(0.045)
    static let fillHover = Color.primary.opacity(0.085)

    private static func dynamic(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let (r, g, b) = isDark ? dark : light
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        })
    }
}

/// 胶囊开关：开启且总开关生效时为强调色，未生效的预选态为中性深灰，关闭为浅灰，白色圆点滑动。
/// 不用系统开关，是因为它在面板失去焦点的瞬间会褪成灰色，颜色也不跟强调色走。
struct CapsuleSwitchStyle: ToggleStyle {
    var active = true

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(trackColor(isOn: configuration.isOn))
                Circle()
                    .fill(Color.white.opacity(configuration.isOn && !active ? 0.92 : 1))
                    .shadow(color: .black.opacity(0.22), radius: 1.5, y: 1)
                    .padding(2)
            }
            .frame(width: 34, height: 20)
            .animation(.spring(response: 0.28, dampingFraction: 0.78), value: configuration.isOn)
            .animation(.easeInOut(duration: 0.2), value: active)
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? (active ? "开" : "已预选，未生效") : "关")
    }

    private func trackColor(isOn: Bool) -> AnyShapeStyle {
        guard isOn else { return AnyShapeStyle(Color.primary.opacity(0.16)) }
        return active ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(0.36))
    }
}

/// 按下时轻微缩小的按钮样式。
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
