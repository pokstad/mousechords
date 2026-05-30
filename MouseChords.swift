// MouseChords.swift
// Build: swiftc -O MouseChords.swift -o /usr/local/bin/mousechords
//
// Requires Accessibility permission for the compiled binary:
//   System Settings -> Privacy & Security -> Accessibility -> add /usr/local/bin/mousechords
//
// Subcommands:
//   mousechords translate   intercept mouse buttons and emit keyboard shortcuts
//   mousechords monitor     print button numbers on each click (use to discover button IDs)
//
// Configure translate mode via ~/.mousey.json:
//
//   {
//     "mappings": [
//       { "button": 3, "key": "[", "modifiers": ["cmd"] },
//       { "button": 4, "key": "]", "modifiers": ["cmd"] }
//     ],
//     "chords": [
//       { "hold": 6, "press": 0, "key": "left",  "modifiers": ["cmd", "shift"] },
//       { "hold": 6, "press": 1, "key": "right", "modifiers": ["cmd", "shift"] }
//     ]
//   }
//
// mappings: press a single button to emit a key.
// chords: hold one button and press another to emit a key.
//   A button used as "hold" cannot also appear as "button" in mappings.
//
// key: a name from the table below or a raw numeric virtual keycode as a string.
// modifiers: any of "cmd", "shift", "alt", "ctrl". Omit for no modifiers.
// Mouse button numbers: 0=left, 1=right, 2=middle, 3=back, 4=forward, ...

import Cocoa
import CoreGraphics
import Foundation

// MARK: - Config

struct MappingEntry: Decodable {
    let button: Int64
    let key: String
    let modifiers: [String]?
}

struct ChordEntry: Decodable {
    let hold: Int64
    let press: Int64
    let key: String
    let modifiers: [String]?
}

struct Config: Decodable {
    let mappings: [MappingEntry]
    let chords: [ChordEntry]?
}

let namedKeys: [String: CGKeyCode] = [
    "a": 0,  "s": 1,  "d": 2,  "f": 3,  "h": 4,  "g": 5,  "z": 6,  "x": 7,
    "c": 8,  "v": 9,  "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16,
    "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24,
    "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32,
    "[": 33, "i": 34, "p": 35, "return": 36, "l": 37, "j": 38, "'": 39,
    "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
    "tab": 48, "space": 49, "`": 50, "delete": 51, "escape": 53,
    "left": 123, "right": 124, "down": 125, "up": 126,
    "f1": 122, "f2": 120, "f3": 99,  "f4": 118, "f5": 96,  "f6": 97,
    "f7": 98,  "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
]

func resolveKey(_ s: String) -> CGKeyCode? {
    if let code = namedKeys[s.lowercased()] { return code }
    if let n = UInt16(s) { return CGKeyCode(n) }
    return nil
}

func resolveModifiers(_ names: [String]?) -> CGEventFlags {
    var flags: CGEventFlags = []
    for name in names ?? [] {
        switch name.lowercased() {
        case "cmd", "command":    flags.insert(.maskCommand)
        case "shift":             flags.insert(.maskShift)
        case "alt", "option":     flags.insert(.maskAlternate)
        case "ctrl", "control":   flags.insert(.maskControl)
        default:
            fputs("mousechords: unknown modifier '\(name)' ignored\n", stderr)
        }
    }
    return flags
}

typealias KeyAction = (CGKeyCode, CGEventFlags)

func loadConfig() -> (
    mappings: [Int64: KeyAction],
    chordHolds: Set<Int64>,
    chordMap: [Int64: [Int64: KeyAction]]
) {
    let path = ("~/.mousey.json" as NSString).expandingTildeInPath
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
        fputs("mousechords: no config file found at ~/.mousey.json — no buttons will be remapped\n", stderr)
        return ([:], [], [:])
    }

    let config: Config
    do {
        config = try JSONDecoder().decode(Config.self, from: data)
    } catch {
        fputs("mousechords: failed to parse ~/.mousey.json: \(error)\n", stderr)
        exit(1)
    }

    var mappings: [Int64: KeyAction] = [:]
    for entry in config.mappings {
        guard let key = resolveKey(entry.key) else {
            fputs("mousechords: unknown key '\(entry.key)' for button \(entry.button), skipping\n", stderr)
            continue
        }
        mappings[entry.button] = (key, resolveModifiers(entry.modifiers))
    }

    var chordHolds = Set<Int64>()
    var chordMap: [Int64: [Int64: KeyAction]] = [:]
    for entry in config.chords ?? [] {
        if mappings[entry.hold] != nil {
            fputs("mousechords: button \(entry.hold) appears in both mappings and chords.hold — this is not allowed\n", stderr)
            exit(1)
        }
        guard let key = resolveKey(entry.key) else {
            fputs("mousechords: unknown key '\(entry.key)' for chord \(entry.hold)+\(entry.press), skipping\n", stderr)
            continue
        }
        chordHolds.insert(entry.hold)
        chordMap[entry.hold, default: [:]][entry.press] = (key, resolveModifiers(entry.modifiers))
    }

    if mappings.isEmpty && chordMap.isEmpty {
        fputs("mousechords: no valid mappings or chords in ~/.mousey.json — no buttons will be remapped\n", stderr)
    }
    return (mappings, chordHolds, chordMap)
}

// MARK: - Shared tap infrastructure

func startTap(options: CGEventTapOptions, mask: CGEventMask, callback: CGEventTapCallBack) {
    let refconHolder = UnsafeMutablePointer<Unmanaged<CFMachPort>?>.allocate(capacity: 1)
    refconHolder.initialize(to: nil)

    guard let tap = CGEvent.tapCreate(tap: .cghidEventTap,
                                      place: .headInsertEventTap,
                                      options: options,
                                      eventsOfInterest: mask,
                                      callback: callback,
                                      userInfo: UnsafeMutableRawPointer(refconHolder)) else {
        fputs("mousechords: event tap failed — is Accessibility permission granted?\n", stderr)
        exit(1)
    }
    refconHolder.pointee = Unmanaged.passUnretained(tap)

    let src = CFMachPortCreateRunLoopSource(nil, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    CFRunLoopRun()
}

func reenableIfNeeded(type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Bool {
    guard type == .tapDisabledByTimeout || type == .tapDisabledByUserInput else { return false }
    if let ptr = refcon {
        let tap = Unmanaged<CFMachPort>.fromOpaque(ptr).takeUnretainedValue()
        CGEvent.tapEnable(tap: tap, enable: true)
    }
    return true
}

// MARK: - Translate mode

let (mapping, chordHolds, chordMap) = loadConfig()
var heldChordModifiers = Set<Int64>()

func buttonNumber(type: CGEventType, event: CGEvent) -> Int64? {
    switch type {
    case .leftMouseDown, .leftMouseUp:   return 0
    case .rightMouseDown, .rightMouseUp: return 1
    case .otherMouseDown, .otherMouseUp: return event.getIntegerValueField(.mouseEventButtonNumber)
    default: return nil
    }
}

func isMouseDown(_ type: CGEventType) -> Bool {
    type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
}

func isMouseUp(_ type: CGEventType) -> Bool {
    type == .leftMouseUp || type == .rightMouseUp || type == .otherMouseUp
}

let arrowKeyCodes: Set<CGKeyCode> = [123, 124, 125, 126]

// Modifier flag → physical key code pairs, used to update HID state before
// posting the main key. System shortcuts (e.g. Spaces) check the HID keyboard
// state, not just the event's flags field; without explicit modifier key events
// the shortcut handler ignores synthetic key events.
let modifierKeyCodes: [(CGEventFlags, CGKeyCode)] = [
    (.maskCommand,   55),
    (.maskShift,     56),
    (.maskAlternate, 58),
    (.maskControl,   59),
]

func emitKey(_ action: KeyAction) {
    let src = CGEventSource(stateID: .hidSystemState)
    var flags = action.1
    if arrowKeyCodes.contains(action.0) { flags.insert(.maskNumericPad) }

    var activeFlags: CGEventFlags = []
    for (flag, code) in modifierKeyCodes where flags.contains(flag) {
        activeFlags.insert(flag)
        let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)
        e?.flags = activeFlags
        e?.post(tap: .cghidEventTap)
    }

    let down = CGEvent(keyboardEventSource: src, virtualKey: action.0, keyDown: true)
    let up   = CGEvent(keyboardEventSource: src, virtualKey: action.0, keyDown: false)
    down?.flags = flags
    up?.flags   = flags
    down?.post(tap: .cghidEventTap)
    up?.post(tap: .cghidEventTap)

    for (flag, code) in modifierKeyCodes.reversed() where flags.contains(flag) {
        activeFlags.remove(flag)
        let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)
        e?.flags = activeFlags
        e?.post(tap: .cghidEventTap)
    }
}

func translateCallback(proxy: CGEventTapProxy, type: CGEventType,
                       event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if reenableIfNeeded(type: type, event: event, refcon: refcon) {
        return Unmanaged.passUnretained(event)
    }

    guard let button = buttonNumber(type: type, event: event) else {
        return Unmanaged.passUnretained(event)
    }

    if isMouseUp(type) {
        heldChordModifiers.remove(button)
        // Swallow the up event for chord-hold buttons (the down was already swallowed)
        return chordHolds.contains(button) ? nil : Unmanaged.passUnretained(event)
    }

    guard isMouseDown(type) else { return Unmanaged.passUnretained(event) }

    // Chord-hold button pressed: begin tracking, swallow the click
    if chordHolds.contains(button) {
        heldChordModifiers.insert(button)
        return nil
    }

    // Chord trigger: check if any held modifier has a binding for this button
    for mod in heldChordModifiers {
        if let action = chordMap[mod]?[button] {
            emitKey(action)
            return nil
        }
    }

    // Regular mapping (buttons 2+ only, matching original behaviour)
    if type == .otherMouseDown, let action = mapping[button] {
        emitKey(action)
        return nil
    }

    return Unmanaged.passUnretained(event)
}

func runTranslate() {
    let mask: CGEventMask =
        (1 << CGEventType.leftMouseDown.rawValue)  |
        (1 << CGEventType.leftMouseUp.rawValue)    |
        (1 << CGEventType.rightMouseDown.rawValue) |
        (1 << CGEventType.rightMouseUp.rawValue)   |
        (1 << CGEventType.otherMouseDown.rawValue) |
        (1 << CGEventType.otherMouseUp.rawValue)   |
        (1 << CGEventType.tapDisabledByTimeout.rawValue) |
        (1 << CGEventType.tapDisabledByUserInput.rawValue)
    startTap(options: .defaultTap, mask: mask, callback: translateCallback)
}

// MARK: - Monitor mode

func monitorCallback(proxy: CGEventTapProxy, type: CGEventType,
                     event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if reenableIfNeeded(type: type, event: event, refcon: refcon) {
        return Unmanaged.passUnretained(event)
    }

    let button: Int64
    switch type {
    case .leftMouseDown:  button = 0
    case .rightMouseDown: button = 1
    case .otherMouseDown: button = event.getIntegerValueField(.mouseEventButtonNumber)
    default: return Unmanaged.passUnretained(event)
    }

    print("button \(button)")
    return Unmanaged.passUnretained(event)
}

func runMonitor() {
    let mask: CGEventMask =
        (1 << CGEventType.leftMouseDown.rawValue) |
        (1 << CGEventType.rightMouseDown.rawValue) |
        (1 << CGEventType.otherMouseDown.rawValue) |
        (1 << CGEventType.tapDisabledByTimeout.rawValue) |
        (1 << CGEventType.tapDisabledByUserInput.rawValue)
    fputs("Listening for mouse clicks — press Ctrl-C to stop.\n", stderr)
    startTap(options: .listenOnly, mask: mask, callback: monitorCallback)
}

// MARK: - Entry point

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: mousechords <translate|monitor>\n", stderr)
    exit(1)
}

switch args[1] {
case "translate": runTranslate()
case "monitor":   runMonitor()
default:
    fputs("mousechords: unknown subcommand '\(args[1])'\nUsage: mousechords <translate|monitor>\n", stderr)
    exit(1)
}
