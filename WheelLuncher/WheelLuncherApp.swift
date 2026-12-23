import SwiftUI

@main
struct WheelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        MenuBarExtra("Wheel", systemImage: "circle.circle") {
            MenuContent(settings: appDelegate.settings)
        }

        Window("WheelLuncher 設定", id: "settings") {
            SettingsView(model: appDelegate.settings)
        }
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .appSettings) { OpenSettingsButton() }
        }
    }
}

private struct MenuContent: View {
    let settings: SettingsModel

    var body: some View {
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
            openWindow(id: "settings")
            NSApp.activate()
        }
        .keyboardShortcut(",")
    }
}
