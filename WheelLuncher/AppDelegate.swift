import AppKit
import Carbon.HIToolbox
import SwiftUI
import ApplicationServices

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = SettingsStore()
    private lazy var model = WheelModel(store: store)
    private(set) lazy var settings = SettingsModel(
        store: store,
        registerHotKey: { [weak self] in self?.registerHotKey($0) ?? false },
        unregisterHotKey: { [weak self] in self?.unregisterHotKey() },
        enableTrackpad: { [weak self] in self?.enableTrackpad($0) ?? false }
    )
    private var panel: NSPanel!
    private var center: NSPoint = .zero
    private var mouseMonitors: [Any] = []
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let trackpad = TrackpadMonitor()
    private enum Trigger { case hotKey, trackpad }
    private var activeTrigger: Trigger?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // パネルは起動時に作って使い回す（表示遅延ゼロのため）
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 360),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true // クリックを奪わず、マウス位置だけ読む
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: WheelView(model: model))

        installHotKeyHandler()
        settings.activateHotKey()

        trackpad.onBegan = { [weak self] in self?.showWheel(by: .trackpad) }
        trackpad.onEnded = { [weak self] in self?.hideWheel(by: .trackpad, runsSelection: true) }
        settings.activateTrackpad()
        // スリープするとトラックパッドとの接続が切れることがある
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil
        )

        // キー送信・メニュー操作にはアクセシビリティ権限が要るので、未許可ならダイアログを出す
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    // 設定ウィンドウを閉じても常駐を続ける
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // ホットキーの押下／解放を拾う
    private func installHotKeyHandler() {
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                          eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                          eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(-9874) } // eventNotHandledErr
                let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
                let kind = GetEventKind(event)
                MainActor.assumeIsolated {
                    if kind == UInt32(kEventHotKeyPressed) {
                        delegate.showWheel(by: .hotKey)
                    } else {
                        delegate.hideWheel(by: .hotKey, runsSelection: true)
                    }
                }
                return noErr
            },
            eventTypes.count, &eventTypes,
            Unmanaged.passUnretained(self).toOpaque(), &eventHandlerRef
        )
        if handlerStatus != noErr {
            print("Wheel: InstallEventHandler failed (\(handlerStatus))")
        }
    }

    private func registerHotKey(_ hotKey: HotKey) -> Bool {
        unregisterHotKey()
        let flags = NSEvent.ModifierFlags(rawValue: UInt(hotKey.modifiers))
        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.shift) { modifiers |= shiftKey }

        let hotKeyID = EventHotKeyID(signature: OSType(0x57484C31), id: 1) // "WHL1"
        let registerStatus = RegisterEventHotKey(
            UInt32(hotKey.keyCode), UInt32(modifiers), hotKeyID,
            GetApplicationEventTarget(), 0, &hotKeyRef
        )
        if registerStatus != noErr {
            print("Wheel: RegisterEventHotKey failed (\(registerStatus))")
        }
        return registerStatus == noErr
    }

    private func unregisterHotKey() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    private func enableTrackpad(_ isOn: Bool) -> Bool {
        // 触れている途中で止めると、離した通知が来ずに開いたままになる
        hideWheel(by: .trackpad, runsSelection: false)
        guard isOn else {
            trackpad.stop()
            return true
        }
        return trackpad.start()
    }

    @objc private func didWake() {
        settings.activateTrackpad()
    }

    private func showWheel(by trigger: Trigger) {
        guard activeTrigger == nil else { return }
        activeTrigger = trigger
        // 3本指ドラッグはボタンを押した扱いになるので、下のウィンドウに渡さずパネルで受ける
        panel.ignoresMouseEvents = trigger != .trackpad
        center = NSEvent.mouseLocation
        // 設定を読み直し、前面アプリ用プロファイルがあれば切り替える
        model.prepare(frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)

        var origin = NSPoint(x: center.x - 180, y: center.y - 180)
        // 画面端ではパネルが画面内に収まるようクランプする
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            let visible = screen.visibleFrame
            origin.x = min(max(origin.x, visible.minX), visible.maxX - 360)
            origin.y = min(max(origin.y, visible.minY), visible.maxY - 360)
        }
        panel.setFrameOrigin(origin)
        // クランプでパネルがずれた場合、判定の中心も見た目の中心に合わせる
        center = NSPoint(x: origin.x + 180, y: origin.y + 180)
        panel.orderFrontRegardless()

        let update: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.updateSelection() }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: update) {
            mouseMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { event in
            update(event)
            return event
        }) {
            mouseMonitors.append(local)
        }
    }

    private func updateSelection() {
        let location = NSEvent.mouseLocation
        let dx = location.x - center.x
        let dy = location.y - center.y
        guard hypot(dx, dy) > 40 else { model.selectedIndex = nil; return } // デッドゾーン

        let count = model.slots.count
        guard count > 0 else { model.selectedIndex = nil; return }
        var angle = atan2(dy, dx)              // 画面座標は y 上向き
        angle = Double.pi / 2 - angle          // 上を 0 度に
        if angle < 0 { angle += 2 * Double.pi }
        model.selectedIndex = Int(angle / (2 * Double.pi / Double(count)) + 0.5) % count
    }

    private func hideWheel(by trigger: Trigger, runsSelection: Bool) {
        guard activeTrigger == trigger else { return }
        activeTrigger = nil
        panel.orderOut(nil)
        panel.ignoresMouseEvents = true
        mouseMonitors.forEach { NSEvent.removeMonitor($0) }
        mouseMonitors.removeAll()
        if runsSelection { model.runSelected() }
        model.selectedIndex = nil
    }
}
