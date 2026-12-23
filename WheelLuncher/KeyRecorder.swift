import AppKit
import Carbon.HIToolbox
import SwiftUI

/// クリックすると次のキー入力を記録するボタン。Esc で取り消す。
struct KeyRecorder: View {
    let hotKey: HotKey
    var requiresModifier = false
    let onRecordingChange: (Bool) -> Void
    let onRecord: (HotKey) -> Void

    @State private var monitor: Any?
    @State private var needsModifier = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { monitor == nil ? start() : stop() } label: {
                Text(monitor == nil ? KeyNames.describe(hotKey) : "キーを押してください（Esc で取消）")
                    .frame(minWidth: 200)
            }
            if needsModifier {
                Text("⌘・⌥・⌃ のいずれかと組み合わせてください")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .onDisappear(perform: stop)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func start() {
        needsModifier = false
        onRecordingChange(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { record(event) }
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        onRecordingChange(false)
    }

    private func record(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == UInt16(kVK_Escape), flags.isEmpty {
            stop()
            return
        }
        // Shift だけだと大文字入力を奪ってしまうので、修飾キーとして数えない
        if requiresModifier, flags.subtracting(.shift).isEmpty {
            needsModifier = true
            return
        }
        needsModifier = false
        stop()
        onRecord(HotKey(keyCode: event.keyCode, modifiers: UInt64(flags.rawValue)))
    }
}

enum KeyNames {
    private static let special: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "Esc", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "PageUp", kVK_PageDown: "PageDown",
        kVK_JIS_Eisu: "英数", kVK_JIS_Kana: "かな", kVK_ANSI_KeypadEnter: "Enter",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    static func describe(_ hotKey: HotKey) -> String {
        let flags = NSEvent.ModifierFlags(rawValue: UInt(hotKey.modifiers))
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        return text + (special[Int(hotKey.keyCode)] ?? character(for: hotKey.keyCode) ?? "キー \(hotKey.keyCode)")
    }

    private static func character(for keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { buffer in
            UCKeyTranslate(buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress,
                           keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState,
                           characters.count, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }
}
