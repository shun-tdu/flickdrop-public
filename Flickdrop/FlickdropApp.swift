import SwiftUI

@main
struct WheelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(settings: appDelegate.settings, shortcuts: appDelegate.shortcuts)
        } label: {
            MenuBarIcon { appDelegate.openSettings = $0 }
        }

        Window("Flickdrop 設定", id: "settings") {
            SettingsView(model: appDelegate.settings)
        }
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .appSettings) { OpenSettingsButton() }
            CommandGroup(replacing: .undoRedo) {
                Button("取り消す") { undoOrRedo(#selector(UndoManager.undo), \.canUndo, appDelegate.settings.undo) }
                    .keyboardShortcut("z")
                Button("やり直す") { undoOrRedo(#selector(UndoManager.redo), \.canRedo, appDelegate.settings.redo) }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
        }

        Window("ショートカットを配置", id: "shortcuts") {
            ShortcutPickerView(picker: appDelegate.shortcuts, settings: appDelegate.settings)
        }
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

/// 文字の入力中は、その欄の取り消しを優先する
@MainActor
private func undoOrRedo(_ selector: Selector, _ isPossible: KeyPath<UndoManager, Bool>, _ fallback: () -> Void) {
    if let text = NSApp.keyWindow?.firstResponder as? NSTextView, let manager = text.undoManager, manager[keyPath: isPossible] {
        manager.perform(selector)
    } else {
        fallback()
    }
}

private extension OpenWindowAction {
    /// Dock に出ない状態のままだと、ウインドウが他のアプリの後ろに開くことがある
    func inFront(id: String) {
        NSApp.setActivationPolicy(.regular)
        callAsFunction(id: id)
        NSApp.activate()
    }
}

private struct MenuBarIcon: View {
    let onReady: (@escaping () -> Void) -> Void
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: "circle.circle")
            .accessibilityLabel("Flickdrop")
            .onAppear {
                onReady {
                    openWindow.inFront(id: "settings")
                }
            }
    }
}

private struct MenuContent: View {
    let settings: SettingsModel
    let shortcuts: ShortcutPickerModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let name = shortcuts.recentApp?.localizedName {
            Button("\(name) のショートカットを配置…") {
                shortcuts.start()
                openWindow.inFront(id: "shortcuts")
            }
            Divider()
        }
        OpenSettingsButton()
        Button("設定ファイルを開く") { settings.openConfigFile() }
        Divider()
        Button("終了") { NSApp.terminate(nil) }
    }
}

private struct OpenSettingsButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("設定…") {
            openWindow.inFront(id: "settings")
        }
        .keyboardShortcut(",")
    }
}
