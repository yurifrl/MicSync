import Combine
import Foundation
import IOKit.hid

// Gamepad monitor reading the pad's HID stream directly.
//
// GCController is deliberately not used. macOS maps a D-Input gamepad — the
// mode 8BitDo tells Apple users to pick — onto a synthetic Xbox profile that
// forwards only three of this pad's twenty buttons: B, X, Y and the rest are
// dropped before any app sees them, so no binding UI could ever reach them.
// IOHIDManager delivers every declared button by HID usage, which is stable
// across sessions.
//
// Button ids: "b<usage>" for Usage Page 9 (Button) elements, and "dpadUp" /
// "dpadDown" / "dpadLeft" / "dpadRight" for the hat switch or the hat-like
// X/Y axis pair. Each engine action owns at most one id. Storage:
// `padShortcut.<action>` = id, or "none" when explicitly unbound. A missing
// key falls back to `defaultButtons`.
final class GamePadMonitor: ObservableObject {
    static let shared = GamePadMonitor()

    static let actionKeys: Set<String> = ["toggle", "mute", "unmute", "ptt"]

    // Positional defaults, by the order the pad declares its buttons: the
    // bottom face button toggles, right face is push-to-talk (hold), left and
    // top face are the direct mute/unmute pair. Everything else ships unbound.
    static let defaultButtons: [String: String] = [
        "toggle": "b1",
        "mute": "b4",
        "unmute": "b5",
        "ptt": "b2",
    ]

    // Badge labels. Only ids confirmed against the physical pad are named;
    // every other button shows its usage number, so a badge never claims a
    // label the app cannot prove.
    static let buttonLabels: [String: String] = [
        "b1": "A", "b7": "L", "b8": "R",
        "dpadUp": "D-pad ↑", "dpadDown": "D-pad ↓",
        "dpadLeft": "D-pad ←", "dpadRight": "D-pad →",
    ]

    // Ids written by the earlier GCController build, mapped onto the HID ids
    // macOS actually delivered for them.
    private static let legacyAliases: [String: String] = [
        "buttonY": "b1",          // GC named the bottom face button Y
        "leftShoulder": "b7",
        "rightShoulder": "b8",
    ]

    private static let unboundValue = "none"
    private static let keyPrefix = "padShortcut."

    // HID usage pages and ids the monitor understands.
    private static let pageGenericDesktop = 1
    private static let pageButton = 9
    private static let usageX = 0x30
    private static let usageY = 0x31
    private static let usageHatSwitch = 0x39
    private static let hatNull = 0x0F

    /// Name of the connected pad(s); nil when none is attached.
    @Published private(set) var connectedName: String?
    /// Action being recorded by Settings. While set, the next press binds
    /// that action instead of reaching the engine.
    @Published private(set) var capturingAction: String?

    // Fires on the main thread when a recording session ends in a button,
    // so the recorder that armed it can retire its keyboard listener.
    var onCapture: ((_ action: String, _ button: String) -> Void)?

    /// Per-device scratch state, so a disconnect can release a held
    /// push-to-talk and drop stale press edges.
    private final class PadState {
        let name: String
        var pressed: Set<String> = []
        /// Ids whose press was consumed by a recording; their release is
        /// swallowed too.
        var captured: Set<String> = []
        var axis: [Int: (value: Int, min: Int, max: Int)] = [:]
        var hat = 0x0F
        var directions: Set<String> = []

        init(name: String) { self.name = name }
    }

    private var started = false
    private var manager: IOHIDManager?
    private var states: [String: PadState] = [:]

    private init() {}

    // MARK: - Bindings (shared by dispatch and Settings)

    /// The button driving `action`, nil when unbound or unknown.
    static func button(for action: String) -> String? {
        guard actionKeys.contains(action) else { return nil }
        let defaults = UserDefaults.standard
        guard let stored = defaults.string(forKey: keyPrefix + action) else {
            return defaultButtons[action]
        }
        if stored == unboundValue { return nil }
        let id = legacyAliases[stored] ?? stored
        return isValid(id) ? id : defaultButtons[action]
    }

    /// Badge text for `action`: "A", "D-pad ↑", "P12", …; nil when unbound.
    static func label(for action: String) -> String? {
        button(for: action).map { label(forButton: $0) }
    }

    static func label(forButton id: String) -> String {
        if let named = buttonLabels[id] { return named }
        return id.hasPrefix("b") ? "P" + id.dropFirst() : id
    }

    /// Binds `button` to `action` (nil unbinds), first releasing it from any
    /// action that held it: one button drives one action.
    static func bind(_ button: String?, for action: String) {
        guard actionKeys.contains(action) else { return }
        let defaults = UserDefaults.standard
        guard let button, isValid(button) else {
            defaults.set(unboundValue, forKey: keyPrefix + action)
            return
        }
        for other in actionKeys where other != action && self.button(for: other) == button {
            defaults.set(unboundValue, forKey: keyPrefix + other)
        }
        defaults.set(button, forKey: keyPrefix + action)
    }

    /// The action a physical button drives, if any.
    private static func action(for button: String) -> String? {
        actionKeys.first { self.button(for: $0) == button }
    }

    private static func isValid(_ id: String) -> Bool {
        if id.count > 1, id.hasPrefix("b"), Int(id.dropFirst()) != nil { return true }
        return buttonLabels[id] != nil
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerSetDeviceMatching(manager, nil)
        IOHIDManagerRegisterDeviceMatchingCallback(manager, Self.deviceAddedCallback, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, Self.deviceRemovedCallback, context)
        IOHIDManagerRegisterInputValueCallback(manager, Self.inputValueCallback, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        // Gamepad button elements are readable without TCC approval; only
        // keyboards are gated, and those devices are ignored below.
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    func stop() {
        guard started else { return }
        started = false
        capturingAction = nil
        if let manager {
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        }
        manager = nil
        for state in states.values { detach(state) }
        states.removeAll()
        connectedName = nil
    }

    // MARK: - Recording (Settings)

    func beginCapture(_ action: String) {
        guard Self.actionKeys.contains(action) else { return }
        capturingAction = action
    }

    func cancelCapture() {
        capturingAction = nil
    }

    // MARK: - Device wiring

    private static let deviceAddedCallback: IOHIDDeviceCallback = { context, _, _, device in
        guard let context else { return }
        Unmanaged<GamePadMonitor>.fromOpaque(context).takeUnretainedValue().receive(deviceAdded: device)
    }

    private static let deviceRemovedCallback: IOHIDDeviceCallback = { context, _, _, device in
        guard let context else { return }
        Unmanaged<GamePadMonitor>.fromOpaque(context).takeUnretainedValue().receive(deviceRemoved: device)
    }

    private static let inputValueCallback: IOHIDValueCallback = { context, _, _, value in
        guard let context else { return }
        Unmanaged<GamePadMonitor>.fromOpaque(context).takeUnretainedValue().receive(value: value)
    }

    private func receive(deviceAdded device: IOHIDDevice) {
        onMain { self.attach(device) }
    }

    private func receive(deviceRemoved device: IOHIDDevice) {
        onMain { self.detach(device) }
    }

    private func receive(value: IOHIDValue) {
        onMain { self.handle(value) }
    }

    private func attach(_ device: IOHIDDevice) {
        guard accepts(device) else { return }
        let key = Self.key(for: device)
        guard states[key] == nil else { return }
        states[key] = PadState(name: Self.name(for: device))
        publishConnectedName()
    }

    private func detach(_ device: IOHIDDevice) {
        detach(states.removeValue(forKey: Self.key(for: device)))
        if states.isEmpty { capturingAction = nil }
        publishConnectedName()
    }

    private func detach(_ state: PadState?) {
        guard let state else { return }
        // Release any held push-to-talk on this pad so the engine never
        // sticks live after an unplug mid-hold.
        for id in state.pressed where Self.action(for: id) == "ptt" {
            SyncEngine.shared.pushToTalk(down: false)
        }
    }

    private func publishConnectedName() {
        let names = states.values.map(\.name)
        connectedName = names.isEmpty ? nil : names.sorted().joined(separator: " + ")
    }

    /// Gamepads and joysticks only: keyboard interfaces are skipped so the
    /// monitor never touches keystrokes, and Apple's own devices (trackpads,
    /// keyboards) are skipped so their synthetic usages stay out.
    private func accepts(_ device: IOHIDDevice) -> Bool {
        func property(_ key: String) -> Int? {
            IOHIDDeviceGetProperty(device, key as CFString) as? Int
        }
        guard property(kIOHIDPrimaryUsagePageKey) == Self.pageGenericDesktop else { return false }
        guard let usage = property(kIOHIDPrimaryUsageKey), usage == 4 || usage == 5 else { return false }
        return property(kIOHIDVendorIDKey) != 0x05AC
    }

    private static func key(for device: IOHIDDevice) -> String {
        let location = IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? Int ?? 0
        return "\(name(for: device))#\(location)"
    }

    private static func name(for device: IOHIDDevice) -> String {
        IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Gamepad"
    }

    // MARK: - Input handling

    private func handle(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let device = IOHIDElementGetDevice(element)
        guard let state = states[Self.key(for: device)] else { return }

        let page = Int(IOHIDElementGetUsagePage(element))
        let usage = Int(IOHIDElementGetUsage(element))
        let intValue = Int(IOHIDValueGetIntegerValue(value))

        if page == Self.pageButton {
            handle(id: "b\(usage)", in: state, down: intValue != 0)
        } else if page == Self.pageGenericDesktop {
            switch usage {
            case Self.usageHatSwitch:
                state.hat = intValue
                refreshDirections(state)
            case Self.usageX, Self.usageY:
                // A hat reports 0…255; a stick reports a signed range and is
                // left alone so moving a stick never fakes a d-pad press.
                let min = Int(IOHIDElementGetLogicalMin(element))
                let max = Int(IOHIDElementGetLogicalMax(element))
                guard min >= 0, max <= 255, max > min else { return }
                state.axis[usage] = (intValue, min, max)
                refreshDirections(state)
            default:
                break
            }
        }
    }

    /// Emits the d-pad edges implied by the hat switch and the hat-like axes.
    private func refreshDirections(_ state: PadState) {
        var directions: Set<String> = []

        if state.hat <= 7 {
            switch state.hat {
            case 0: directions = ["dpadUp"]
            case 1: directions = ["dpadUp", "dpadRight"]
            case 2: directions = ["dpadRight"]
            case 3: directions = ["dpadDown", "dpadRight"]
            case 4: directions = ["dpadDown"]
            case 5: directions = ["dpadDown", "dpadLeft"]
            case 6: directions = ["dpadLeft"]
            case 7: directions = ["dpadUp", "dpadLeft"]
            default: break
            }
        }

        if let x = state.axis[Self.usageX] {
            let span = x.max - x.min
            if x.value <= x.min + span / 4 { directions.insert("dpadLeft") }
            if x.value >= x.max - span / 4 { directions.insert("dpadRight") }
        }
        if let y = state.axis[Self.usageY] {
            let span = y.max - y.min
            if y.value <= y.min + span / 4 { directions.insert("dpadUp") }
            if y.value >= y.max - span / 4 { directions.insert("dpadDown") }
        }

        let added = directions.subtracting(state.directions).sorted()
        let removed = state.directions.subtracting(directions).sorted()
        state.directions = directions
        for id in added { handle(id: id, in: state, down: true) }
        for id in removed { handle(id: id, in: state, down: false) }
    }

    private func handle(id: String, in state: PadState, down: Bool) {
        // HID repeats a held button in every report; only true edges count.
        guard state.pressed.contains(id) != down else { return }
        if down { state.pressed.insert(id) } else { state.pressed.remove(id) }

        // A recording session swallows the whole press/release pair so the
        // button's previous action never fires mid-rebind.
        if let action = capturingAction {
            state.captured.insert(id)
            if down {
                capturingAction = nil
                // Stealing push-to-talk from a button that is held right now
                // would leave the mic live: its release would reach no action.
                let previousPTT = Self.button(for: "ptt")
                Self.bind(id, for: action)
                onCapture?(action, id)
                if action == "ptt", let previousPTT, previousPTT != id {
                    releaseHeld(previousPTT, besides: id)
                }
            }
            return
        }
        if !down, state.captured.remove(id) != nil { return }

        guard let action = Self.action(for: id) else { return }
        dispatch(action: action, down: down)
    }

    /// Releases a held button whose binding was just taken away, so the mic
    /// cannot stay live on a release that now matches no action.
    private func releaseHeld(_ id: String, besides capturedID: String) {
        for state in states.values where id != capturedID && state.pressed.contains(id) {
            SyncEngine.shared.pushToTalk(down: false)
            state.pressed.remove(id)
            return
        }
    }

    private func dispatch(action: String, down: Bool) {
        let engine = SyncEngine.shared
        switch action {
        case "toggle" where down: engine.toggle()
        case "mute" where down: engine.mute()
        case "unmute" where down: engine.unmute()
        case "ptt": engine.pushToTalk(down: down) // fires on press AND release edge
        default: break // release edge of a momentary action is a no-op
        }
    }

    // HID callbacks arrive on the run loop the manager was scheduled on, but
    // all state and engine calls stay on the main actor regardless.
    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}
