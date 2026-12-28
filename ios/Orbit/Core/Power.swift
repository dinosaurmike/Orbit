import Observation
import UIKit

/// Heat, battery and the screen: what keeps a phone that's on all day healthy.
@Observable final class Power {
    /// 0 = fine, 1 = warm (does less), 2 = hot (rests until it has cooled).
    private(set) var heat = 0
    private(set) var battery = 1.0
    private(set) var charging = true
    var lowBattery: Bool { !charging && battery < 0.15 }
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private var ownBrightness: CGFloat?      // yours, given back when Orbit leaves the screen
    @ObservationIgnored private var shown: CGFloat = -1

    init(settings: Settings) {
        self.settings = settings
        UIDevice.current.isBatteryMonitoringEnabled = true
        check()
    }

    func check() {
        let device = UIDevice.current
        battery = device.batteryLevel < 0 ? 1 : Double(device.batteryLevel)   // the Simulator has none
        charging = device.batteryState != .unplugged
        heat = Self.heat(ProcessInfo.processInfo.thermalState, was: heat)
    }

    /// Hot rests at "critical" and stays resting until it's back to "fair", so it doesn't switch back and forth.
    static func heat(_ state: ProcessInfo.ThermalState, was: Int) -> Int {
        switch state {
        case .critical: 2
        case .serious: was == 2 ? 2 : 1
        default: 0
        }
    }

    var words: String {
        switch heat { case 2: tr("Hot: resting until it cools down", "Heiß: ruht, bis es abkühlt"); case 1: tr("Warm: doing a little less", "Warm: macht etwas weniger"); default: tr("Comfortable", "Angenehm") }
    }

    private var screen: UIScreen? { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first }

    /// The screen stays on while Orbit is showing, if you want it to.
    func keepAwake(_ on: Bool) { UIApplication.shared.isIdleTimerDisabled = on && settings.applianceOn && !lowBattery }

    /// Bright enough to see, no brighter: dim when it dozes, very dim asleep and at night.
    func light(asleep: Bool, dozing: Bool) {
        guard settings.smartBrightness, let screen else { giveBack(); return }
        if ownBrightness == nil { ownBrightness = screen.brightness }
        var goal = settings.brightnessMax
        if asleep { goal *= 0.1 } else if dozing { goal *= 0.3 }
        if settings.isNight() { goal *= 0.4 }
        if heat > 0 { goal *= 0.7 }
        let next = CGFloat(goal.clamped(to: 0.02...1))
        guard abs(next - shown) > 0.01 else { return }
        shown = next
        screen.brightness = next
    }

    func giveBack() {
        guard let own = ownBrightness else { return }
        screen?.brightness = own
        ownBrightness = nil
        shown = -1
    }
}
