import Foundation
import IOKit.pwr_mgt

/// 一个 IOKit 电源断言。持有期间，系统按断言类型阻止相应的空闲睡眠；
/// 进程退出（包括崩溃）时内核会自动释放，不会残留。
final class PowerAssertion {
    /// 阻止系统因空闲而睡眠（屏幕仍可按设置熄灭）
    static let systemIdle = kIOPMAssertPreventUserIdleSystemSleep as String
    /// 阻止显示器因空闲而熄灭
    static let displayIdle = kIOPMAssertPreventUserIdleDisplaySleep as String

    let type: String
    let name: String
    private var id: IOPMAssertionID = 0

    init(type: String, name: String) {
        self.type = type
        self.name = name
    }

    var isHeld: Bool { id != 0 }

    @discardableResult
    func acquire() -> Bool {
        guard id == 0 else { return true }
        var newID: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            type as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            name as CFString,
            &newID
        )
        guard result == kIOReturnSuccess else { return false }
        id = newID
        return true
    }

    func release() {
        guard id != 0 else { return }
        IOPMAssertionRelease(id)
        id = 0
    }

    deinit { release() }
}
