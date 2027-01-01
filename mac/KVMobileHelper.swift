import AppKit
import Carbon.HIToolbox
import CoreAudio
import CoreGraphics
import Foundation
import ServiceManagement
import SwiftUI

// MARK: - Protocol Decoder (matches KVMCore/Input/HIDTextTunnel.swift)

private enum TunnelDecoder {
    static let versionMask: UInt8 = 0xF0
    static let version: UInt8 = 0x10
    static let commandVersion: UInt8 = 0x20
    static let pressReturnFlag: UInt8 = 0x01

    enum Payload: Equatable {
        case text(String, pressesReturn: Bool)
        case command(String)
    }

    static func decode(_ encoded: String) -> Payload? {
        guard let packet = base32Decode(encoded), packet.count >= 3 else { return nil }
        let header = packet[0]
        let versionBits = header & versionMask
        guard versionBits == version || versionBits == commandVersion else { return nil }
        let body = packet.dropLast(2)
        let expected = (UInt16(packet[packet.count - 2]) << 8) | UInt16(packet[packet.count - 1])
        guard crc16(body) == expected else { return nil }
        let utf8Bytes = packet[1..<(packet.count - 2)]
        guard let text = String(bytes: utf8Bytes, encoding: .utf8) else { return nil }
        if versionBits == commandVersion {
            return .command(text)
        }
        return .text(text, pressesReturn: (header & pressReturnFlag) != 0)
    }

    static func crc16(_ bytes: some Sequence<UInt8>) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 {
                if (crc & 0x8000) != 0 {
                    crc = (crc << 1) ^ 0x1021
                } else {
                    crc <<= 1
                }
            }
        }
        return crc ^ 0xFFFF
    }

    private static func base32Decode(_ string: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity((string.count * 5) / 8)
        var buffer = 0
        var bitsLeft = 0
        for scalar in string.lowercased().unicodeScalars {
            let value: Int
            switch scalar.value {
            case 0x61...0x7A: value = Int(scalar.value - 0x61)
            case 0x32...0x37: value = Int(scalar.value - 0x32) + 26
            default: return nil
            }
            buffer = (buffer << 5) | value
            bitsLeft += 5
            if bitsLeft >= 8 {
                bitsLeft -= 8
                bytes.append(UInt8((buffer >> bitsLeft) & 0xFF))
            }
        }
        guard bitsLeft < 5 else { return nil }
        if bitsLeft > 0, (buffer & ((1 << bitsLeft) - 1)) != 0 {
            return nil
        }
        return bytes
    }
}

// MARK: - Pasteboard & Synthetic Key Injection

private enum PasteInjector {
    static let syntheticEventTag: Int64 = 0x4B56_4D50 // "KVMP"

    static func paste(_ text: String, pressReturn: Bool, verbose: Bool) {
        let pasteboard = NSPasteboard.general
        let savedItems = snapshot(pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let pasteChangeCount = pasteboard.changeCount

        // Wait briefly so the physical Hyper+] modifiers have fully settled before Cmd+V.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            postKey(CGKeyCode(kVK_ANSI_V), flags: .maskCommand)
            if verbose {
                log("Pasted \(text.count) chars (return=\(pressReturn))")
            }

            if pressReturn {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    postKey(CGKeyCode(kVK_Return), flags: [])
                }
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                if pasteboard.changeCount == pasteChangeCount {
                    restore(savedItems, to: pasteboard)
                }
            }
        }
    }

    private static func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags) {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else { return }
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
        up.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private static func snapshot(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.compactMap { item in
            var copy: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy[type] = data
                }
            }
            return copy.isEmpty ? nil : copy
        }
    }

    private static func restore(_ items: [[NSPasteboard.PasteboardType: Data]], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let restored: [NSPasteboardItem] = items.map { entry in
            let item = NSPasteboardItem()
            for (type, data) in entry {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(restored)
    }
}

// MARK: - CGEventTap Receiver

private final class TunnelTap {
    private static let hyperMask: CGEventFlags = [.maskControl, .maskShift, .maskAlternate, .maskCommand]
    private static let nonCapsModifierMask: CGEventFlags = [.maskControl, .maskShift, .maskAlternate, .maskCommand]
    private static let startKeyCode = CGKeyCode(kVK_ANSI_LeftBracket)
    private static let endKeyCode = CGKeyCode(kVK_ANSI_RightBracket)
    private static let timeoutSeconds: TimeInterval = 10.0

    private static let keyCodeToBase32: [CGKeyCode: Character] = [
        CGKeyCode(kVK_ANSI_A): "a", CGKeyCode(kVK_ANSI_B): "b", CGKeyCode(kVK_ANSI_C): "c",
        CGKeyCode(kVK_ANSI_D): "d", CGKeyCode(kVK_ANSI_E): "e", CGKeyCode(kVK_ANSI_F): "f",
        CGKeyCode(kVK_ANSI_G): "g", CGKeyCode(kVK_ANSI_H): "h", CGKeyCode(kVK_ANSI_I): "i",
        CGKeyCode(kVK_ANSI_J): "j", CGKeyCode(kVK_ANSI_K): "k", CGKeyCode(kVK_ANSI_L): "l",
        CGKeyCode(kVK_ANSI_M): "m", CGKeyCode(kVK_ANSI_N): "n", CGKeyCode(kVK_ANSI_O): "o",
        CGKeyCode(kVK_ANSI_P): "p", CGKeyCode(kVK_ANSI_Q): "q", CGKeyCode(kVK_ANSI_R): "r",
        CGKeyCode(kVK_ANSI_S): "s", CGKeyCode(kVK_ANSI_T): "t", CGKeyCode(kVK_ANSI_U): "u",
        CGKeyCode(kVK_ANSI_V): "v", CGKeyCode(kVK_ANSI_W): "w", CGKeyCode(kVK_ANSI_X): "x",
        CGKeyCode(kVK_ANSI_Y): "y", CGKeyCode(kVK_ANSI_Z): "z",
        CGKeyCode(kVK_ANSI_2): "2", CGKeyCode(kVK_ANSI_3): "3", CGKeyCode(kVK_ANSI_4): "4",
        CGKeyCode(kVK_ANSI_5): "5", CGKeyCode(kVK_ANSI_6): "6", CGKeyCode(kVK_ANSI_7): "7",
    ]

    private let verbose: Bool
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var isReceiving = false
    private var buffer = ""
    private var lastEventTime = Date.distantPast
    private var swallowStartKeyUp = false
    private var swallowEndKeyUp = false

    var isPaused = false {
        didSet { if isPaused { reset() } }
    }
    var clipboardEnabled = true
    var audioSwitchingEnabled = true
    var displayOptimizationEnabled = true
    var isRunning: Bool { tap != nil }

    init(verbose: Bool) {
        self.verbose = verbose
    }

    func start() -> Bool {
        guard tap == nil else { return true }
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let receiver = Unmanaged<TunnelTap>.fromOpaque(refcon).takeUnretainedValue()
                return receiver.handle(proxy: proxy, type: type, event: event)
            },
            userInfo: refcon
        ) else {
            return false
        }

        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        reset()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        runLoopSource = nil
        tap = nil
    }

    private func handle(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        if isPaused {
            return Unmanaged.passUnretained(event)
        }

        if event.getIntegerValueField(.eventSourceUserData) == PasteInjector.syntheticEventTag {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        let isHyper = flags.intersection(Self.hyperMask) == Self.hyperMask

        if isReceiving, Date().timeIntervalSince(lastEventTime) > Self.timeoutSeconds {
            log("Timed out waiting for tunnel end; resetting state.")
            reset()
        }

        if type == .keyDown {
            if isHyper && keyCode == Self.startKeyCode {
                isReceiving = true
                buffer.removeAll(keepingCapacity: true)
                lastEventTime = Date()
                swallowStartKeyUp = true
                return nil
            }

            if isReceiving {
                if isHyper && keyCode == Self.endKeyCode {
                    let payload = buffer
                    reset()
                    swallowEndKeyUp = true
                    let allowClipboard = clipboardEnabled
                    let allowAudio = audioSwitchingEnabled
                    let allowDisplay = displayOptimizationEnabled
                    DispatchQueue.main.async { [verbose] in
                        Self.deliver(payload, allowClipboard: allowClipboard, allowAudio: allowAudio, allowDisplay: allowDisplay, verbose: verbose)
                    }
                    return nil
                }

                if keyCode == CGKeyCode(kVK_Escape), flags.intersection(Self.nonCapsModifierMask).isEmpty {
                    log("Aborted tunnel on Escape.")
                    reset()
                    return nil
                }

                if flags.intersection(Self.nonCapsModifierMask).isEmpty, let char = Self.keyCodeToBase32[keyCode] {
                    buffer.append(char)
                    lastEventTime = Date()
                    return nil
                }
            }
        } else if type == .keyUp {
            if keyCode == Self.startKeyCode && swallowStartKeyUp {
                swallowStartKeyUp = false
                return nil
            }
            if keyCode == Self.endKeyCode && swallowEndKeyUp {
                swallowEndKeyUp = false
                return nil
            }
            if isReceiving && Self.keyCodeToBase32[keyCode] != nil {
                return nil
            }
        }

        return Unmanaged.passUnretained(event)
    }

    private func reset() {
        isReceiving = false
        buffer.removeAll(keepingCapacity: true)
        lastEventTime = Date.distantPast
    }

    private static func deliver(_ payload: String, allowClipboard: Bool, allowAudio: Bool, allowDisplay: Bool, verbose: Bool) {
        guard let decoded = TunnelDecoder.decode(payload) else {
            log("Dropped invalid tunnel payload (length=\(payload.count)).")
            return
        }
        switch decoded {
        case .text(let text, let pressesReturn):
            guard allowClipboard else { return }
            PasteInjector.paste(text, pressReturn: pressesReturn, verbose: verbose)
        case .command(let command):
            if command.hasPrefix("disp:") {
                guard allowDisplay else { return }
                DisplayOptimizer.handle(command, verbose: verbose)
            } else {
                guard allowAudio else { return }
                AudioDeviceSwitcher.handle(command, verbose: verbose)
            }
        }
    }
}

// MARK: - CoreAudio Device Switching (for KVMobile WebRTC Audio)

private enum AudioDeviceSwitcher {
    private static var previousInputID: AudioDeviceID?
    private static var previousOutputID: AudioDeviceID?
    static var onStateChange: (() -> Void)?

    static var isAudioRouted: Bool { previousInputID != nil || previousOutputID != nil }

    static func handle(_ command: String, verbose: Bool) {
        let parts = command.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 3, parts[0] == "mic", parts[1] == "on" {
            switchInput(kvm: parts[2], verbose: verbose)
        } else if parts == ["mic", "off"] {
            restoreInput(verbose: verbose)
        } else if parts.count == 3, parts[0] == "spk", parts[1] == "on" {
            switchOutput(kvm: parts[2], verbose: verbose)
        } else if parts == ["spk", "off"] {
            restoreOutput(verbose: verbose)
        } else if command == "audio:reset" {
            resetAll(verbose: verbose)
        } else if verbose {
            log("Ignored unknown command: \(command)")
        }
    }

    static func resetAll(verbose: Bool = false) {
        restoreInput(verbose: verbose)
        restoreOutput(verbose: verbose)
    }

    private static func switchInput(kvm: String, verbose: Bool) {
        let devices = listDevices(isInput: true)
        guard let target = findTargetDevice(in: devices, kvm: kvm, isInput: true) else {
            log("Audio: no matching KVM microphone found for '\(kvm)'.")
            return
        }
        let current = defaultDevice(isInput: true)
        if current == target.id { return }
        if previousInputID == nil, let current {
            previousInputID = current
        }
        if setDefaultDevice(target.id, isInput: true) {
            log("Audio: switched input to '\(target.name)' (saved previous=\(previousInputID.map(String.init) ?? "none")).")
            onStateChange?()
        } else if verbose {
            log("Audio: failed to switch input to '\(target.name)'.")
        }
    }

    private static func restoreInput(verbose: Bool) {
        guard let saved = previousInputID else { return }
        previousInputID = nil
        onStateChange?()
        guard listDevices(isInput: true).contains(where: { $0.id == saved }) else {
            if verbose { log("Audio: previous input device \(saved) is no longer available.") }
            return
        }
        if setDefaultDevice(saved, isInput: true) {
            log("Audio: restored previous input device (\(saved)).")
        }
    }

    private static func switchOutput(kvm: String, verbose: Bool) {
        let devices = listDevices(isInput: false)
        guard let target = findTargetDevice(in: devices, kvm: kvm, isInput: false) else {
            if verbose { log("Audio: no matching KVM speaker/HDMI output found for '\(kvm)'.") }
            return
        }
        let current = defaultDevice(isInput: false)
        if current == target.id { return }
        if previousOutputID == nil, let current {
            previousOutputID = current
        }
        if setDefaultDevice(target.id, isInput: false) {
            log("Audio: switched output to '\(target.name)' (saved previous=\(previousOutputID.map(String.init) ?? "none")).")
            onStateChange?()
        } else if verbose {
            log("Audio: failed to switch output to '\(target.name)'.")
        }
    }

    private static func restoreOutput(verbose: Bool) {
        guard let saved = previousOutputID else { return }
        previousOutputID = nil
        onStateChange?()
        guard listDevices(isInput: false).contains(where: { $0.id == saved }) else {
            if verbose { log("Audio: previous output device \(saved) is no longer available.") }
            return
        }
        if setDefaultDevice(saved, isInput: false) {
            log("Audio: restored previous output device (\(saved)).")
        }
    }

    private struct DeviceInfo {
        let id: AudioDeviceID
        let name: String
        let manufacturer: String
        let transport: UInt32

        var searchableText: String { "\(name) \(manufacturer)".lowercased() }
    }

    private static func findTargetDevice(in devices: [DeviceInfo], kvm: String, isInput: Bool) -> DeviceInfo? {
        let tag = kvm.lowercased()
        let specificKeywords: [String] = switch tag {
        case "nanokvm": ["nanokvm", "sipeed", "uac", "kvm", "capture inactive"]
        case "comet": ["comet", "glkvm", "gl.inet", "gl-rm", "uac", "kvm"]
        default: tag.isEmpty ? ["uac", "kvm", "capture inactive"] : [tag, "uac", "kvm", "capture inactive"]
        }
        for keyword in specificKeywords {
            if let match = devices.first(where: { $0.searchableText.contains(keyword) }) {
                return match
            }
        }
        if !isInput {
            // HDMI / DisplayPort audio output carries host sound into the KVM capture port.
            if let hdmi = devices.first(where: {
                $0.transport == kAudioDeviceTransportTypeHDMI || $0.transport == kAudioDeviceTransportTypeDisplayPort
            }) {
                return hdmi
            }
            if let namedHDMI = devices.first(where: { $0.searchableText.contains("hdmi") }) {
                return namedHDMI
            }
        }
        return nil
    }

    private static func listDevices(isInput: Bool) -> [DeviceInfo] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0
        else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return ids.compactMap { id in
            guard hasStreams(id, isInput: isInput), let name = deviceStringProperty(id, selector: kAudioDevicePropertyDeviceNameCFString) else { return nil }
            let manufacturer = deviceStringProperty(id, selector: kAudioDevicePropertyDeviceManufacturerCFString) ?? ""
            return DeviceInfo(id: id, name: name, manufacturer: manufacturer, transport: transportType(id))
        }
    }

    private static func hasStreams(_ id: AudioDeviceID, isInput: Bool) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: isInput ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func deviceStringProperty(_ id: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &cfName) == noErr,
              let name = cfName?.takeRetainedValue() as String?
        else { return nil }
        return name
    }

    private static func transportType(_ id: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return 0 }
        return value
    }

    private static func defaultDevice(isInput: Bool) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr else {
            return nil
        }
        return id
    }

    private static func setDefaultDevice(_ id: AudioDeviceID, isInput: Bool) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = id
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, size, &deviceID) == noErr
    }
}

// MARK: - Mirrored Display Optimization ("Optimize for" Master Swap)

private enum DisplayOptimizer {
    struct DisplayMirrorEntry {
        let id: CGDirectDisplayID
        let inMirrorSet: Bool
        let mirrors: CGDirectDisplayID
    }

    private typealias CreateInfoDictFn = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?

    private static let createInfoDictionary: CreateInfoDictFn? = {
        guard let handle = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY),
              let sym = dlsym(handle, "CoreDisplay_DisplayCreateInfoDictionary")
        else { return nil }
        return unsafeBitCast(sym, to: CreateInfoDictFn.self)
    }()

    enum SwapResult: Equatable {
        case switched
        case unchanged
        case leftUnmirrored
    }

    struct MirrorOperations {
        let singleTransactionSwap: (_ newMaster: CGDirectDisplayID, _ mirrorSet: [CGDirectDisplayID], _ verbose: Bool) -> Bool
        let unmirrorAll: (_ mirrorSet: [CGDirectDisplayID], _ verbose: Bool) -> Bool
        let applyMirror: (_ master: CGDirectDisplayID, _ mirrorSet: [CGDirectDisplayID]) -> Bool

        static let live = MirrorOperations(
            singleTransactionSwap: { newMaster, mirrorSet, verbose in
                var config: CGDisplayConfigRef?
                guard CGBeginDisplayConfiguration(&config) == .success, let cfg = config else {
                    return false
                }
                var err = CGConfigureDisplayMirrorOfDisplay(cfg, newMaster, kCGNullDirectDisplay)
                if err == .success {
                    for id in mirrorSet where id != newMaster {
                        err = CGConfigureDisplayMirrorOfDisplay(cfg, id, newMaster)
                        if err != .success { break }
                    }
                }
                if err == .success {
                    let completeErr = CGCompleteDisplayConfiguration(cfg, .forSession)
                    if completeErr == .success {
                        return true
                    }
                    if verbose { log("Display: single-transaction mirror swap failed (\(completeErr.rawValue)), trying 2-phase.") }
                    return false
                }
                CGCancelDisplayConfiguration(cfg)
                if verbose { log("Display: single-transaction mirror configure failed (\(err.rawValue)), trying 2-phase.") }
                return false
            },
            unmirrorAll: { mirrorSet, verbose in
                var unmirrorConfig: CGDisplayConfigRef?
                guard CGBeginDisplayConfiguration(&unmirrorConfig) == .success, let unmirrorCfg = unmirrorConfig else {
                    return false
                }
                var err: CGError = .success
                for id in mirrorSet {
                    err = CGConfigureDisplayMirrorOfDisplay(unmirrorCfg, id, kCGNullDirectDisplay)
                    if err != .success { break }
                }
                if err != .success {
                    CGCancelDisplayConfiguration(unmirrorCfg)
                    return false
                }
                let complete = CGCompleteDisplayConfiguration(unmirrorCfg, .forSession)
                if complete != .success, verbose {
                    log("Display: 2-phase unmirror failed (\(complete.rawValue)).")
                }
                return complete == .success
            },
            applyMirror: { master, mirrorSet in
                var config: CGDisplayConfigRef?
                guard CGBeginDisplayConfiguration(&config) == .success, let cfg = config else {
                    return false
                }
                var err: CGError = .success
                for id in mirrorSet where id != master {
                    err = CGConfigureDisplayMirrorOfDisplay(cfg, id, master)
                    if err != .success { break }
                }
                if err != .success {
                    CGCancelDisplayConfiguration(cfg)
                    return false
                }
                return CGCompleteDisplayConfiguration(cfg, .forSession) == .success
            }
        )
    }

    struct Restoration {
        let originalMaster: CGDirectDisplayID
        let members: [CGDirectDisplayID]
        let optimizedMaster: CGDirectDisplayID
        /// Only a failed two-phase rollback gives us permission to recreate a mirror set.
        var leftUnmirrored: Bool = false

        /// Return false only when the helper should keep the recovery state for another attempt.
        mutating func restore(in displays: [DisplayMirrorEntry], ops: MirrorOperations, verbose: Bool) -> Bool {
            if leftUnmirrored {
                guard members.allSatisfy({ id in displays.contains { $0.id == id && !$0.inMirrorSet } }) else { return true }
                return ops.applyMirror(originalMaster, members)
            }

            // Extend, a different mirror group, or a different master is the user's new layout.
            guard let group = groupMirrorSets(displays).first(where: { $0.contains(originalMaster) }),
                  Set(group) == Set(members),
                  displays.contains(where: { $0.id == originalMaster && $0.mirrors == optimizedMaster })
            else { return true }

            let result = setMirrorMaster(originalMaster, previousMaster: optimizedMaster, in: group, ops: ops, verbose: verbose)
            leftUnmirrored = result == .leftUnmirrored
            return result == .switched
        }
    }

    private static var restoration: Restoration?
    static var onStateChange: (() -> Void)?

    static var isDisplayOptimized: Bool { restoration != nil }

    static func handle(_ command: String, verbose: Bool) {
        let parts = command.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 3, parts[0] == "disp", parts[1] == "on" {
            optimize(kvm: parts[2], verbose: verbose)
        } else if parts == ["disp", "off"] {
            restore(verbose: verbose)
        } else if verbose {
            log("Ignored unknown display command: \(command)")
        }
    }

    static func restore(verbose: Bool = false) {
        guard var saved = restoration, let displays = onlineDisplays() else { return }
        if saved.restore(in: displays, ops: .live, verbose: verbose) {
            restoration = nil
            onStateChange?()
        } else {
            restoration = saved
            if verbose { log("Display: failed to restore mirror master; keeping recovery state.") }
        }
    }

    private static func optimize(kvm: String, verbose: Bool) {
        guard let displays = onlineDisplays() else { return }
        let groups = groupMirrorSets(displays)
        guard !groups.isEmpty else {
            if verbose { log("Display: no mirrored display sets found; leaving layout unchanged.") }
            return
        }

        guard let match = findKVMDisplay(in: groups, kvm: kvm) else {
            log("Display: no matching KVM display found in mirrored sets for '\(kvm)'.")
            return
        }

        guard let currentMaster = displays.first(where: { $0.id == match.displayID })?.mirrors,
              currentMaster != kCGNullDirectDisplay else { return }

        var saved = Restoration(
            originalMaster: currentMaster, members: match.mirrorSet, optimizedMaster: match.displayID
        )
        switch setMirrorMaster(match.displayID, previousMaster: currentMaster, in: match.mirrorSet, ops: .live, verbose: verbose) {
        case .switched:
            log("Display: optimized mirror master for '\(displayName(match.displayID))'.")
        case .unchanged:
            return
        case .leftUnmirrored:
            saved.leftUnmirrored = true
            log("Display: mirror swap and rollback failed; keeping recovery state.")
        }
        restoration = saved
        onStateChange?()
    }

    private static func findKVMDisplay(in groups: [[CGDirectDisplayID]], kvm: String) -> (displayID: CGDirectDisplayID, mirrorSet: [CGDirectDisplayID])? {
        let tag = kvm.lowercased()
        let keywords: [String] = switch tag {
        case "nanokvm": ["nanokvm", "sipeed", "kvm", "ms2109", "ms2130", "macrosilicon"]
        case "comet": ["comet", "glkvm", "gl.inet", "gl-rm", "kvm"]
        case "jetkvm": ["jetkvm", "kvm"]
        case "pikvm": ["pikvm", "toshiba", "tc358743", "kvm"]
        default: tag.isEmpty ? ["kvm", "glkvm", "nanokvm", "comet", "jetkvm", "pikvm"] : [tag, "kvm", "glkvm", "nanokvm", "comet", "jetkvm", "pikvm"]
        }

        // Pass 1: Match EDID product name against known KVM keywords.
        for keyword in keywords {
            for group in groups {
                if let match = group.first(where: { displayName($0).lowercased().contains(keyword) }) {
                    return (match, group)
                }
            }
        }

        // Pass 2: Fallback for a 2-display mirror set containing exactly one built-in display.
        for group in groups where group.count == 2 {
            let builtIn = group.filter { CGDisplayIsBuiltin($0) != 0 }
            let external = group.filter { CGDisplayIsBuiltin($0) == 0 }
            if builtIn.count == 1, let ext = external.first {
                return (ext, group)
            }
        }
        return nil
    }

    private static func onlineDisplays() -> [DisplayMirrorEntry]? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success, count > 0 else { return nil }
        return ids.prefix(Int(count)).map {
            DisplayMirrorEntry(id: $0, inMirrorSet: CGDisplayIsInMirrorSet($0) != 0, mirrors: CGDisplayMirrorsDisplay($0))
        }
    }

    static func groupMirrorSets(_ entries: [DisplayMirrorEntry]) -> [[CGDirectDisplayID]] {
        var byMaster: [CGDirectDisplayID: [CGDirectDisplayID]] = [:]
        for entry in entries where entry.inMirrorSet {
            let master = entry.mirrors == kCGNullDirectDisplay ? entry.id : entry.mirrors
            byMaster[master, default: []].append(entry.id)
        }
        return byMaster.values.filter { $0.count >= 2 }
    }

    private static func displayName(_ id: CGDirectDisplayID) -> String {
        guard let dict = createInfoDictionary?(id)?.takeRetainedValue() as? [String: Any],
              let names = dict["DisplayProductName"] as? [String: String]
        else { return "" }
        return names["en_US"] ?? names["en"] ?? names.values.sorted().first ?? ""
    }

    static func setMirrorMaster(
        _ newMaster: CGDirectDisplayID,
        previousMaster: CGDirectDisplayID,
        in mirrorSet: [CGDirectDisplayID],
        ops: MirrorOperations,
        verbose: Bool
    ) -> SwapResult {
        // Attempt 1: Single CoreGraphics transaction.
        if ops.singleTransactionSwap(newMaster, mirrorSet, verbose) {
            return .switched
        }

        // Attempt 2: 2-phase fallback (unmirror all, then mirror slaves onto newMaster, rolling back on failure).
        guard ops.unmirrorAll(mirrorSet, verbose) else {
            return .unchanged
        }

        if ops.applyMirror(newMaster, mirrorSet) {
            return .switched
        }
        if verbose { log("Display: 2-phase remirror failed; rolling back to previous master \(previousMaster).") }
        if ops.applyMirror(previousMaster, mirrorSet) {
            return .unchanged
        }
        if verbose {
            log("Display: rollback to previous master \(previousMaster) failed; display set left unmirrored.")
        }
        return .leftUnmirrored
    }
}

// MARK: - Localization

private enum L10n {
    private static var isChinese: Bool {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true
    }

    static var enableHelper: String {
        isChinese ? "启用助手" : "Enable Helper"
    }
    static var accessibilityRequired: String {
        isChinese ? "需要辅助功能权限" : "Enable Accessibility"
    }
    static var openSettings: String {
        isChinese ? "打开设置" : "Settings"
    }
    static var clipboardTitle: String {
        isChinese ? "剪贴板输入" : "Clipboard Input"
    }
    static var clipboardSubtitle: String {
        isChinese ? "粘贴文字和表情符号" : "Paste text and emoji"
    }
    static var audioTitle: String {
        isChinese ? "音频设备切换" : "Audio Switching"
    }
    static var audioSubtitle: String {
        isChinese ? "自动切换麦克风和扬声器" : "Switch mic and speakers"
    }
    static var audioRouted: String {
        isChinese ? "音频已切换至 KVM" : "Using KVM audio"
    }
    static var displayTitle: String {
        isChinese ? "显示优化" : "Display Optimization"
    }
    static var displaySubtitle: String {
        isChinese ? "优化镜像显示以适配 KVM" : "Optimize mirrored display for KVM"
    }
    static var displayOptimized: String {
        isChinese ? "显示已优化至 KVM" : "Optimized for KVM display"
    }
    static var restore: String {
        isChinese ? "还原" : "Restore"
    }
    static var launchAtLogin: String {
        isChinese ? "登录时启动" : "Launch at Login"
    }
    static var quit: String {
        isChinese ? "退出" : "Quit"
    }
}

// MARK: - Popover State & SwiftUI View

private final class HelperState: ObservableObject {
    @Published var isEnabled: Bool
    @Published var clipboardEnabled: Bool
    @Published var audioSwitchingEnabled: Bool
    @Published var displayOptimizationEnabled: Bool
    @Published var launchAtLogin: Bool
    @Published var needsAccessibility: Bool
    @Published var isAudioRouted: Bool
    @Published var isDisplayOptimized: Bool
    let versionText: String

    var onToggleEnabled: ((Bool) -> Void)?
    var onToggleClipboard: ((Bool) -> Void)?
    var onToggleAudio: ((Bool) -> Void)?
    var onToggleDisplay: ((Bool) -> Void)?
    var onToggleLaunchAtLogin: ((Bool) -> Void)?
    var onRestoreAudio: (() -> Void)?
    var onRestoreDisplay: (() -> Void)?
    var onOpenAccessibility: (() -> Void)?
    var onQuit: (() -> Void)?

    init(
        isEnabled: Bool,
        clipboardEnabled: Bool,
        audioSwitchingEnabled: Bool,
        displayOptimizationEnabled: Bool,
        launchAtLogin: Bool,
        needsAccessibility: Bool,
        isAudioRouted: Bool,
        isDisplayOptimized: Bool,
        versionText: String
    ) {
        self.isEnabled = isEnabled
        self.clipboardEnabled = clipboardEnabled
        self.audioSwitchingEnabled = audioSwitchingEnabled
        self.displayOptimizationEnabled = displayOptimizationEnabled
        self.launchAtLogin = launchAtLogin
        self.needsAccessibility = needsAccessibility
        self.isAudioRouted = isAudioRouted
        self.isDisplayOptimized = isDisplayOptimized
        self.versionText = versionText
    }
}

private struct HelperMenuView: View {
    @ObservedObject var state: HelperState
    @State private var hoveringQuit = false

    private var isActive: Bool { state.isEnabled && !state.needsAccessibility }

    var body: some View {
        VStack(spacing: 0) {
            // Header row: App title + master switch
            HStack(spacing: 10) {
                Text("KVMobile Helper")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if !state.needsAccessibility {
                    Toggle(L10n.enableHelper, isOn: Binding(
                        get: { state.isEnabled },
                        set: { state.onToggleEnabled?($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            if state.needsAccessibility {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    Text(L10n.accessibilityRequired)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button(L10n.openSettings) {
                        state.onOpenAccessibility?()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }

            Divider()
                .padding(.horizontal, 12)

            // Feature toggles
            VStack(spacing: 4) {
                FeatureToggleRow(
                    symbol: "doc.on.clipboard.fill",
                    tint: .blue,
                    title: L10n.clipboardTitle,
                    subtitle: L10n.clipboardSubtitle,
                    isOn: Binding(
                        get: { state.clipboardEnabled },
                        set: { state.onToggleClipboard?($0) }
                    ),
                    active: isActive
                )

                FeatureToggleRow(
                    symbol: "waveform",
                    tint: .green,
                    title: L10n.audioTitle,
                    subtitle: L10n.audioSubtitle,
                    isOn: Binding(
                        get: { state.audioSwitchingEnabled },
                        set: { state.onToggleAudio?($0) }
                    ),
                    active: isActive
                )

                FeatureToggleRow(
                    symbol: "display.2",
                    tint: .purple,
                    title: L10n.displayTitle,
                    subtitle: L10n.displaySubtitle,
                    isOn: Binding(
                        get: { state.displayOptimizationEnabled },
                        set: { state.onToggleDisplay?($0) }
                    ),
                    active: isActive
                )
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .opacity(isActive ? 1.0 : 0.45)
            .disabled(!isActive)
            .animation(.easeInOut(duration: 0.16), value: isActive)

            if state.isAudioRouted {
                HStack(spacing: 7) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 7, height: 7)
                    Text(L10n.audioRouted)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 4)
                    Button(L10n.restore) {
                        state.onRestoreAudio?()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.green.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if state.isDisplayOptimized {
                HStack(spacing: 7) {
                    Circle()
                        .fill(Color.purple)
                        .frame(width: 7, height: 7)
                    Text(L10n.displayOptimized)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 4)
                    Button(L10n.restore) {
                        state.onRestoreDisplay?()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.purple.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Divider()
                .padding(.horizontal, 12)

            // Launch at Login toggle
            HStack {
                Text(L10n.launchAtLogin)
                    .font(.system(size: 12.5))
                Spacer()
                Toggle(L10n.launchAtLogin, isOn: Binding(
                    get: { state.launchAtLogin },
                    set: { state.onToggleLaunchAtLogin?($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider()
                .padding(.horizontal, 12)

            // Footer: Quit & Version
            Button {
                state.onQuit?()
            } label: {
                HStack {
                    Text(L10n.quit)
                        .font(.system(size: 13))
                    if !state.versionText.isEmpty {
                        Text(state.versionText)
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text("⌘Q")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hoveringQuit ? Color.primary.opacity(0.1) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q", modifiers: .command)
            .onHover { hoveringQuit = $0 }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
        }
        .frame(width: 264)
        .animation(.easeInOut(duration: 0.18), value: state.isAudioRouted)
        .animation(.easeInOut(duration: 0.18), value: state.isDisplayOptimized)
        .animation(.easeInOut(duration: 0.18), value: state.needsAccessibility)
    }
}

private struct FeatureToggleRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    let active: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill((active && isOn) ? tint : Color.primary.opacity(0.1))
                    .frame(width: 28, height: 28)
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle((active && isOn) ? Color.white : Color.secondary)
            }
            .animation(.easeInOut(duration: 0.15), value: isOn)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
    }
}

// MARK: - Menu Bar Application

private final class HelperAppDelegate: NSObject, NSApplicationDelegate {
    private static let clipboardPrefKey = "feature.clipboardEnabled"
    private static let audioPrefKey = "feature.audioSwitchingEnabled"
    private static let displayPrefKey = "feature.displayOptimizationEnabled"

    private let receiver: TunnelTap
    private let state: HelperState
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var permissionTimer: Timer?
    private var eventMonitor: Any?

    init(verbose: Bool) {
        self.receiver = TunnelTap(verbose: verbose)
        let defaults = UserDefaults.standard
        let clipboard = defaults.object(forKey: Self.clipboardPrefKey) != nil ? defaults.bool(forKey: Self.clipboardPrefKey) : true
        let audio = defaults.object(forKey: Self.audioPrefKey) != nil ? defaults.bool(forKey: Self.audioPrefKey) : true
        let display = defaults.object(forKey: Self.displayPrefKey) != nil ? defaults.bool(forKey: Self.displayPrefKey) : true
        self.receiver.clipboardEnabled = clipboard
        self.receiver.audioSwitchingEnabled = audio
        self.receiver.displayOptimizationEnabled = display
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        self.state = HelperState(
            isEnabled: true,
            clipboardEnabled: clipboard,
            audioSwitchingEnabled: audio,
            displayOptimizationEnabled: display,
            launchAtLogin: SMAppService.mainApp.status == .enabled,
            needsAccessibility: true,
            isAudioRouted: false,
            isDisplayOptimized: false,
            versionText: shortVersion.isEmpty ? "" : "v\(shortVersion)"
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                NSApplication.shared.terminate(nil)
                return
            }
        }
        state.onToggleEnabled = { [weak self] enabled in
            guard let self else { return }
            self.receiver.isPaused = !enabled
            if !enabled {
                AudioDeviceSwitcher.resetAll(verbose: true)
                DisplayOptimizer.restore(verbose: true)
            }
            self.refreshUI()
        }
        state.onToggleClipboard = { [weak self] enabled in
            guard let self else { return }
            self.receiver.clipboardEnabled = enabled
            UserDefaults.standard.set(enabled, forKey: Self.clipboardPrefKey)
            self.refreshUI()
        }
        state.onToggleAudio = { [weak self] enabled in
            guard let self else { return }
            self.receiver.audioSwitchingEnabled = enabled
            UserDefaults.standard.set(enabled, forKey: Self.audioPrefKey)
            if !enabled { AudioDeviceSwitcher.resetAll(verbose: true) }
            self.refreshUI()
        }
        state.onToggleDisplay = { [weak self] enabled in
            guard let self else { return }
            self.receiver.displayOptimizationEnabled = enabled
            UserDefaults.standard.set(enabled, forKey: Self.displayPrefKey)
            if !enabled { DisplayOptimizer.restore(verbose: true) }
            self.refreshUI()
        }
        state.onToggleLaunchAtLogin = { [weak self] enabled in
            guard let self else { return }
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                log("Failed to update Launch at Login: \(error.localizedDescription)")
            }
            self.refreshUI()
        }
        state.onRestoreAudio = {
            AudioDeviceSwitcher.resetAll(verbose: true)
        }
        state.onRestoreDisplay = {
            DisplayOptimizer.restore(verbose: true)
        }
        state.onOpenAccessibility = { [weak self] in
            self?.popover.performClose(nil)
            self?.openAccessibilitySettings()
        }
        state.onQuit = { [weak self] in
            self?.quitApp()
        }

        AudioDeviceSwitcher.onStateChange = { [weak self] in
            DispatchQueue.main.async { self?.refreshUI() }
        }
        DisplayOptimizer.onStateChange = { [weak self] in
            DispatchQueue.main.async { self?.refreshUI() }
        }

        setupStatusBar()
        if AXIsProcessTrusted() {
            startListening()
        } else {
            requestAccessibilityPrompt()
            startPermissionPolling()
        }
        refreshUI()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AudioDeviceSwitcher.resetAll()
        DisplayOptimizer.restore()
        permissionTimer?.invalidate()
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        receiver.stop()
    }

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.toolTip = "KVMobile Helper"
        item.button?.target = self
        item.button?.action = #selector(togglePopover(_:))

        let hosting = NSHostingController(rootView: HelperMenuView(state: state))
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.animates = true

        statusItem = item
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            refreshUI()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func requestAccessibilityPrompt() {
        log("Waiting for Accessibility permission (System Settings > Privacy & Security > Accessibility)...")
        let promptKey = "AXTrustedCheckOptionPrompt" as CFString
        let options = [promptKey: kCFBooleanTrue!] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    private func startPermissionPolling() {
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            if AXIsProcessTrusted() {
                timer.invalidate()
                self.permissionTimer = nil
                log("Accessibility permission granted.")
                self.startListening()
                self.refreshUI()
            }
        }
    }

    private func startListening() {
        if receiver.start() {
            log("Listening for KVMobile HID tunnel (Hyper+[ ... Hyper+]).")
        } else {
            log("Failed to create CGEventTap. Verify Accessibility permission is enabled.")
        }
    }

    private func refreshUI() {
        let needsAccessibility = !receiver.isRunning
        state.needsAccessibility = needsAccessibility
        state.isEnabled = !receiver.isPaused
        state.clipboardEnabled = receiver.clipboardEnabled
        state.audioSwitchingEnabled = receiver.audioSwitchingEnabled
        state.displayOptimizationEnabled = receiver.displayOptimizationEnabled
        state.launchAtLogin = SMAppService.mainApp.status == .enabled
        state.isAudioRouted = AudioDeviceSwitcher.isAudioRouted
        state.isDisplayOptimized = DisplayOptimizer.isDisplayOptimized

        statusItem?.button?.image = Self.makeMenuBarIcon(paused: !needsAccessibility && receiver.isPaused, warning: needsAccessibility)
        statusItem?.button?.image?.accessibilityDescription = "KVMobile Helper"
    }

    /// Draws a crisp 18x18 template icon inspired by the KVMobile "K + cursor" app logo.
    private static func makeMenuBarIcon(paused: Bool, warning: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            let alpha: CGFloat = paused ? 0.45 : 1.0
            NSColor.labelColor.withAlphaComponent(alpha).setFill()

            // Left folded stem of the "K"
            let stem = NSBezierPath()
            stem.move(to: NSPoint(x: 2.2, y: 15.8))
            stem.line(to: NSPoint(x: 6.4, y: 13.8))
            stem.line(to: NSPoint(x: 6.4, y: 4.2))
            stem.line(to: NSPoint(x: 2.2, y: 2.2))
            stem.close()
            stem.fill()

            // Upper-right arm of the "K"
            let upperArm = NSBezierPath()
            upperArm.move(to: NSPoint(x: 6.6, y: 9.8))
            upperArm.line(to: NSPoint(x: 11.4, y: 15.6))
            upperArm.line(to: NSPoint(x: 15.6, y: 15.6))
            upperArm.line(to: NSPoint(x: 9.8, y: 9.0))
            upperArm.close()
            upperArm.fill()

            // Lower-right pointer arrow forming the bottom leg of the "K"
            let cursor = NSBezierPath()
            cursor.move(to: NSPoint(x: 7.4, y: 9.0))
            cursor.line(to: NSPoint(x: 15.8, y: 5.5))
            cursor.line(to: NSPoint(x: 12.7, y: 4.6))
            cursor.line(to: NSPoint(x: 14.3, y: 2.2))
            cursor.line(to: NSPoint(x: 12.7, y: 1.3))
            cursor.line(to: NSPoint(x: 11.1, y: 3.7))
            cursor.line(to: NSPoint(x: 9.6, y: 1.5))
            cursor.close()
            cursor.fill()

            if paused {
                // Diagonal slash when paused
                let slash = NSBezierPath()
                slash.move(to: NSPoint(x: 2.5, y: 2.5))
                slash.line(to: NSPoint(x: 15.5, y: 15.5))
                slash.lineWidth = 1.6
                slash.lineCapStyle = .round
                NSColor.labelColor.setStroke()
                slash.stroke()
            } else if warning {
                // Small indicator dot at top-right when awaiting permission
                let dot = NSBezierPath(ovalIn: NSRect(x: 13.5, y: 12.8, width: 3.6, height: 3.6))
                NSColor.labelColor.setFill()
                dot.fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quitApp() {
        AudioDeviceSwitcher.resetAll()
        DisplayOptimizer.restore()
        NSApplication.shared.terminate(nil)
    }
}

// MARK: - Logging & Entry Point

private func log(_ message: String) {
    let formatter = ISO8601DateFormatter()
    let line = "[\(formatter.string(from: Date()))] KVMobileHelper: \(message)\n"
    FileHandle.standardError.write(Data(line.utf8))
}

private func runSelfTest() -> Int32 {
    func encodePacket(_ bytes: [UInt8]) -> String {
        let crc = TunnelDecoder.crc16(bytes)
        let packet = bytes + [UInt8(crc >> 8), UInt8(crc & 0xFF)]
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
        var encoded = ""
        var buffer = 0
        var bitsLeft = 0
        for byte in packet {
            buffer = (buffer << 8) | Int(byte)
            bitsLeft += 8
            while bitsLeft >= 5 {
                bitsLeft -= 5
                encoded.append(alphabet[(buffer >> bitsLeft) & 0x1F])
            }
        }
        if bitsLeft > 0 {
            encoded.append(alphabet[(buffer << (5 - bitsLeft)) & 0x1F])
        }
        return encoded
    }

    let textEncoded = encodePacket([0x11] + Array("你好世界 🚀".utf8))
    let cmdEncoded = encodePacket([0x20] + Array("mic:on:nanokvm".utf8))
    let dispOnEncoded = encodePacket([0x20] + Array("disp:on:comet".utf8))
    let dispOffEncoded = encodePacket([0x20] + Array("disp:off".utf8))

    let mirrorSets = DisplayOptimizer.groupMirrorSets([
        DisplayOptimizer.DisplayMirrorEntry(id: 1, inMirrorSet: true, mirrors: kCGNullDirectDisplay),
        DisplayOptimizer.DisplayMirrorEntry(id: 2, inMirrorSet: true, mirrors: 1),
        DisplayOptimizer.DisplayMirrorEntry(id: 3, inMirrorSet: false, mirrors: kCGNullDirectDisplay),
        DisplayOptimizer.DisplayMirrorEntry(id: 10, inMirrorSet: true, mirrors: kCGNullDirectDisplay),
        DisplayOptimizer.DisplayMirrorEntry(id: 11, inMirrorSet: true, mirrors: 10),
    ])
    let sortedSets = mirrorSets.map { $0.sorted() }.sorted { ($0.first ?? 0) < ($1.first ?? 0) }

    let rollbackSucceeded = DisplayOptimizer.setMirrorMaster(
        2,
        previousMaster: 1,
        in: [1, 2],
        ops: DisplayOptimizer.MirrorOperations(
            singleTransactionSwap: { _, _, _ in false },
            unmirrorAll: { _, _ in true },
            applyMirror: { master, _ in master == 1 }
        ),
        verbose: false
    )
    let failingOperations = DisplayOptimizer.MirrorOperations(
        singleTransactionSwap: { _, _, _ in false },
        unmirrorAll: { _, _ in true },
        applyMirror: { _, _ in false }
    )

    let extended = [1, 2].map {
        DisplayOptimizer.DisplayMirrorEntry(id: UInt32($0), inMirrorSet: false, mirrors: kCGNullDirectDisplay)
    }
    let optimized = [
        DisplayOptimizer.DisplayMirrorEntry(id: 1, inMirrorSet: true, mirrors: 2),
        DisplayOptimizer.DisplayMirrorEntry(id: 2, inMirrorSet: true, mirrors: kCGNullDirectDisplay),
    ]
    var swaps: [CGDirectDisplayID] = []
    var repairs: [CGDirectDisplayID] = []
    let operations = DisplayOptimizer.MirrorOperations(
        singleTransactionSwap: { master, _, _ in swaps.append(master); return true },
        unmirrorAll: { _, _ in false },
        applyMirror: { master, _ in repairs.append(master); return true }
    )
    var saved = DisplayOptimizer.Restoration(originalMaster: 1, members: [1, 2], optimizedMaster: 2)
    guard saved.restore(in: extended, ops: operations, verbose: false), swaps.isEmpty, repairs.isEmpty,
          saved.restore(in: optimized, ops: operations, verbose: false), swaps == [1], repairs.isEmpty
    else {
        fputs("Self-test failed: a manual display change must take precedence.\n", stderr)
        return 1
    }
    guard !saved.restore(in: optimized, ops: failingOperations, verbose: false),
          saved.leftUnmirrored,
          saved.restore(in: extended, ops: operations, verbose: false), repairs == [1] else {
        fputs("Self-test failed: failed rollback must remain recoverable.\n", stderr)
        return 1
    }

    guard TunnelDecoder.decode(textEncoded) == .text("你好世界 🚀", pressesReturn: true),
          TunnelDecoder.decode(cmdEncoded) == .command("mic:on:nanokvm"),
          TunnelDecoder.decode(dispOnEncoded) == .command("disp:on:comet"),
          TunnelDecoder.decode(dispOffEncoded) == .command("disp:off"),
          TunnelDecoder.decode(textEncoded + "a") == nil,
          sortedSets == [[1, 2], [10, 11]],
          rollbackSucceeded == .unchanged
    else {
        fputs("Self-test failed.\n", stderr)
        return 1
    }
    print("Self-test passed. Text and commands decoded successfully.")
    return 0
}

let args = Set(CommandLine.arguments.dropFirst())
if args.contains("--self-test") {
    exit(runSelfTest())
}

private let app = NSApplication.shared
app.setActivationPolicy(.accessory)
private let delegate = HelperAppDelegate(verbose: args.contains("--verbose"))
app.delegate = delegate
app.run()
