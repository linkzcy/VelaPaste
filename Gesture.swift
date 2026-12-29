import Foundation

// All transitions are on the main run loop. Physical repeats never count as taps.
struct Gesture {
    enum Action: Equatable {
        case pass, eat, arm, ordinaryPaste, open, next(Int), mark, paste, cancel, search, pin, remove, preview, copy, transform, filter(Int), plain
    }
    enum Phase { case idle, waiting, openingHeld, browsing, choosing, markedHeld }
    private(set) var phase: Phase = .idle
    private var consumed = Set<Int>()
    private var direction = 1
    func isConsumed(_ key:Int) -> Bool { consumed.contains(key) }
    var visible: Bool { phase != .idle && phase != .waiting }
    mutating func reset(clearKeys: Bool = false) {
        phase = .idle
        if clearKeys { consumed.removeAll() }
    }
    mutating func timeout() -> Action {
        switch phase {
        case .waiting: phase = .openingHeld; return .open
        case .choosing: phase = .markedHeld; return .mark
        default: return .eat
        }
    }
    mutating func releaseCommand() -> Action {
        defer { reset() }
        switch phase {
        case .idle: return .pass
        case .waiting: return .ordinaryPaste
        case .choosing: return .paste // the pending step is applied on V-up or before release
        default: return .paste
        }
    }
    var pendingStep: Int? { phase == .choosing ? direction : nil }
    mutating func down(_ key: Int, cmd: Bool, shift: Bool = false, other: Bool = false, repeated: Bool = false) -> Action {
        if repeated && consumed.contains(key) { return .eat }
        if !repeated { consumed.remove(key) }
        guard cmd else { return .pass }
        if phase == .idle {
            guard key == 9, !shift, !other, !repeated else { return .pass }
            consumed.insert(key)
            phase = .waiting
            return .arm
        }
        if key == 53 {
            consumed.insert(key)
            reset()
            return .cancel
        }
        if other || key == 48 || key == 12 || key == 13 || key == 4 || key == 46 {
            reset()
            return .cancel // caller lets system shortcuts other than Escape through
        }
        guard visible else { reset(); return .cancel }
        consumed.insert(key)
        switch key {
        case 9:
            guard phase == .browsing else { return .eat }
            direction = shift ? -1 : 1
            phase = .choosing
            return .arm
        case 125,124: return .next(1)
        case 126,123,11: return .next(-1)
        case 3: reset(); return .search
        case 35: return .pin
        case 51,117: return .remove
        case 49: return .preview
        case 8: reset(); return .copy
        case 7: return .transform
        case 50: return .filter(shift ? -1 : 1)
        case 36,76: reset(); return shift ? .plain : .paste
        default: return .eat
        }
    }
    mutating func up(_ key: Int) -> Action {
        guard consumed.remove(key) != nil else { return .pass }
        if key == 9 && visible {
            defer { phase = .browsing }
            if phase == .choosing { return .next(direction) }
        }
        return .eat
    }
}
