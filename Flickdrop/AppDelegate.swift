import AppKit
import Carbon.HIToolbox
import SwiftUI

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
    let shortcuts = ShortcutPickerModel()
    /// ウインドウは SwiftUI からしか開けないので、メニューバーのアイコンが表示されたときに受け取る
    var openSettings: (() -> Void)?
    private var panel: NSPanel!
    private var center: NSPoint = .zero
    private var mouseMonitors: [Any] = []
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let trackpad = TrackpadMonitor()
    private enum Trigger: String { case hotKey, trackpad }
    private var activeTrigger: Trigger?
    private var pendingClose: DispatchWorkItem?
    private var dialTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // パネルは起動時に作って使い回す（表示遅延ゼロのため）
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: WheelGeometry.panelSize, height: WheelGeometry.panelSize),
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
        shortcuts.noteActivated(NSWorkspace.shared.frontmostApplication)
        ActivityLog.shared.load()
        ActivityLog.shared.noteApp(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didActivateApp), name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowWillClose), name: NSWindow.willCloseNotification, object: nil
        )
        // スリープするとトラックパッドとの接続が切れることがある
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil
        )
        // キーを離したことが伝わらないまま残ると、戻ってきたときの操作で誤って実行してしまう
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(cancelWheel), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(cancelWheel), name: Notification.Name("com.apple.screenIsLocked"), object: nil
        )
    }

    // 設定ウィンドウを閉じても常駐を続ける
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // メニューバーのアイコンが隠れていても設定を開けるように、もう一度起動されたら設定を出す
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openSettings?()
        return false
    }

    // MARK: Dock

    private static func isDocumentLike(_ window: NSWindow) -> Bool {
        window.styleMask.contains(.titled) && !(window is NSPanel)
    }

    // ウインドウを開くときに Dock へ出しているので、すべて閉じたら戻す
    @objc private func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, Self.isDocumentLike(window) else { return }
        let hasOthers = NSApp.windows.contains {
            $0 !== window && Self.isDocumentLike($0) && ($0.isVisible || $0.isMiniaturized)
        }
        if !hasOthers { NSApp.setActivationPolicy(.accessory) }
    }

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
            print("Flickdrop: InstallEventHandler failed (\(handlerStatus))")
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
            print("Flickdrop: RegisterEventHotKey failed (\(registerStatus))")
        }
        return registerStatus == noErr
    }

    private func unregisterHotKey() {
        hideWheel(by: .hotKey, runsSelection: false)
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

    @objc private func didActivateApp(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        shortcuts.noteActivated(app)
        ActivityLog.shared.noteApp(app)
    }

    @objc private func cancelWheel() {
        if let activeTrigger { hideWheel(by: activeTrigger, runsSelection: false) }
    }

    @objc private func didWake() {
        settings.activateTrackpad()
    }

    private func showWheel(by trigger: Trigger) {
        guard activeTrigger == nil else { return }
        activeTrigger = trigger
        pendingClose?.cancel()
        // 3本指ドラッグはボタンを押した扱いになるので、下のウィンドウに渡さずパネルで受ける
        panel.ignoresMouseEvents = trigger != .trackpad
        center = NSEvent.mouseLocation
        // 設定を読み直し、前面アプリ用プロファイルがあれば切り替える
        model.prepare(frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier, trigger: trigger.rawValue)

        // 画面端ではホイールが画面内に収まるように中心をずらす。外側のリングの分はフォルダがあるときだけ空ける
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(center, $0.frame, false) }) ?? NSScreen.main {
            let margin = model.hasFolder ? WheelGeometry.panelSize / 2 : WheelGeometry.innerRingRadius + 20
            let area = screen.visibleFrame.insetBy(dx: margin, dy: margin)
            let clamped = NSPoint(x: min(max(center.x, area.minX), area.maxX),
                                  y: min(max(center.y, area.minY), area.maxY))
            if clamped != center {
                center = clamped
                moveCursor(to: clamped)
            }
        }
        panel.setFrameOrigin(NSPoint(x: center.x - WheelGeometry.panelSize / 2,
                                     y: center.y - WheelGeometry.panelSize / 2))
        panel.orderFrontRegardless()
        // 閉じた状態を一度描いてから開かないと、アニメーションにならない
        DispatchQueue.main.async { [weak self] in
            guard let self, activeTrigger != nil else { return }
            model.isPresented = true
        }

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
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            MainActor.assumeIsolated { _ = self?.scrollDial(event) }
        }) {
            mouseMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.scrollDial(event) == true } ? nil : event
        }) {
            mouseMonitors.append(local)
        }
    }

    /// ダイヤルが開いていれば回して true を返す
    private func scrollDial(_ event: NSEvent) -> Bool {
        guard let dial = model.dial else { return false }
        // 惰性で動き続けると、離したときに狙った項目からずれる
        guard event.momentumPhase.isEmpty, event.scrollingDeltaY != 0 else { return true }
        let previous = dial.index
        // 向きは、macOS のスクロール方向の設定で一覧を送るときと同じにする
        let delta = -event.scrollingDeltaY
        if event.hasPreciseScrollingDeltas {
            dial.scroll(by: delta / 18 * model.dialScrollSpeed, isStepped: false)
        } else {
            dial.scroll(by: (delta < 0 ? -1 : 1) * min(max(abs(delta).rounded(), 1), 8) * model.dialScrollSpeed, isStepped: true)
        }
        if dial.index != previous { giveHapticFeedback() }
        return true
    }

    private func giveHapticFeedback() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func updateDialTimer() {
        guard model.dial != nil else {
            guard dialTimer != nil else { return }
            dialTimer?.invalidate()
            dialTimer = nil
            panel.ignoresMouseEvents = activeTrigger != .trackpad
            return
        }
        guard dialTimer == nil else { return }
        // スクロールが下のウインドウに渡らないようにパネルで受ける。
        // その間はマウスの移動が通知されないことがあるので、位置を自分で見に行く
        panel.ignoresMouseEvents = false
        var last = NSEvent.mouseLocation
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.model.dial?.advance()
                let location = NSEvent.mouseLocation
                guard location != last else { return }
                last = location
                self.updateSelection()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        dialTimer = timer
    }

    private func moveCursor(to point: NSPoint) {
        // Core Graphics の座標は、主画面の左上が原点で y が下向き
        CGWarpMouseCursorPosition(CGPoint(x: point.x, y: NSScreen.screens[0].frame.maxY - point.y))
        // 移動直後にマウスの動きが一瞬無視されるのを防ぐ
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    private func updateSelection() {
        let location = NSEvent.mouseLocation
        let previous = (model.selectedSlot?.id, model.dial?.index)
        model.select(dx: location.x - center.x, dy: location.y - center.y)
        if let current = model.selectedSlot?.id, (current, model.dial?.index) != previous {
            giveHapticFeedback()
        }
        updateDialTimer()
    }

    private func hideWheel(by trigger: Trigger, runsSelection: Bool) {
        guard activeTrigger == trigger else { return }
        activeTrigger = nil
        dialTimer?.invalidate()
        dialTimer = nil
        panel.ignoresMouseEvents = true
        mouseMonitors.forEach { NSEvent.removeMonitor($0) }
        mouseMonitors.removeAll()
        model.close()
        if runsSelection { model.runSelected() }

        let finish = DispatchWorkItem { [weak self] in
            self?.panel.orderOut(nil)
            self?.model.clearSelection()
        }
        pendingClose = finish
        let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : WheelView.closeDuration
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: finish)
    }
}
