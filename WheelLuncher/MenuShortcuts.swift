import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Observation
import SwiftUI

struct MenuShortcut: Identifiable {
    let id: Int
    let path: [String]
    let hotKey: HotKey

    var title: String { path.last ?? "" }
    var slot: Slot {
        Slot(label: title.trimmingCharacters(in: CharacterSet(charactersIn: "…. ")), symbol: symbol,
             action: .keystroke(keyCode: hotKey.keyCode, modifiers: hotKey.modifiers))
    }
}

// MARK: - メニューの読み取り

nonisolated struct RawMenuItem: Sendable {
    let path: [String]
    let character: String
    let virtualKey: Int?
    let modifiers: Int
}

/// メニュー項目に書かれたキーとの照合。⇧ 付きの記号は「⇧=」とも「+」とも書かれる
nonisolated struct MenuKeyPattern: Sendable {
    let keyCode: Int
    let modifiers: Int
    let plain: String
    let shifted: String?

    @MainActor init(_ hotKey: HotKey) {
        let flags = CGEventFlags(rawValue: hotKey.modifiers)
        keyCode = Int(hotKey.keyCode)
        modifiers = (flags.contains(.maskShift) ? 0x01 : 0) | (flags.contains(.maskAlternate) ? 0x02 : 0)
            | (flags.contains(.maskControl) ? 0x04 : 0) | (flags.contains(.maskCommand) ? 0 : 0x08)
        plain = KeyNames.describe(HotKey(keyCode: hotKey.keyCode, modifiers: 0))
        shifted = flags.contains(.maskShift)
            ? CGEvent(keyboardEventSource: nil, virtualKey: hotKey.keyCode, keyDown: true)
                .flatMap(NSEvent.init(cgEvent:))?.characters(byApplyingModifiers: .shift)
            : nil
    }

    func matches(character: String, virtualKey: Int?, modifiers: Int) -> Bool {
        let isPrintable = character.unicodeScalars.first.map { $0.value > 0x20 && $0.value < 0x7F } ?? false
        guard isPrintable else { return virtualKey == keyCode && modifiers == self.modifiers }
        if modifiers == self.modifiers { return character.uppercased() == plain }
        return modifiers == self.modifiers & ~0x01 && character == shifted
    }
}

/// 項目数だけプロセス間通信が走るので、メインスレッドでは呼ばない
nonisolated enum MenuReader {
    private static let maxDepth = 4

    static func read(processID: pid_t) -> [RawMenuItem] {
        let app = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(app, 1)
        var menuBar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &menuBar) == .success,
              let menuBar else { return [] }
        // 先頭はどのアプリでも共通のアップルメニュー
        let menus = item(menuBar as! AXUIElement).children.dropFirst()
        return menus.flatMap { walk($0, path: [], depth: 0) }
    }

    /// よく使う項目は浅い所にあるので、浅い順に探す
    static func press(_ pattern: MenuKeyPattern, processID: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(app, 1)
        var menuBar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &menuBar) == .success,
              let menuBar else { return false }
        var level = Array(item(menuBar as! AXUIElement).children.dropFirst())
        for _ in 0...maxDepth {
            var next: [AXUIElement] = []
            for element in level {
                let current = item(element)
                if !current.character.isEmpty || current.virtualKey != nil,
                   pattern.matches(character: current.character, virtualKey: current.virtualKey, modifiers: current.modifiers) {
                    let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
                    // 応答待ちの時間切れでも、メニュー自体は実行されている
                    return result == .success || result == .cannotComplete
                }
                next += current.children.flatMap { item($0).children }
            }
            level = next
        }
        return false
    }

    private struct Item {
        var title = ""
        var character = ""
        var virtualKey: Int?
        var modifiers = 0
        var children: [AXUIElement] = []
    }

    private static func item(_ element: AXUIElement) -> Item {
        let names = [kAXTitleAttribute, kAXMenuItemCmdCharAttribute, kAXMenuItemCmdVirtualKeyAttribute,
                     kAXMenuItemCmdModifiersAttribute, kAXChildrenAttribute]
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &values) == .success,
              let list = values as? [AnyObject], list.count == names.count else { return Item() }
        return Item(title: list[0] as? String ?? "", character: list[1] as? String ?? "",
                    virtualKey: list[2] as? Int, modifiers: list[3] as? Int ?? 0,
                    children: list[4] as? [AXUIElement] ?? [])
    }

    private static func walk(_ element: AXUIElement, path: [String], depth: Int) -> [RawMenuItem] {
        let current = item(element)
        guard !current.title.isEmpty else { return [] }
        let path = path + [current.title]
        // 項目 → メニュー → 項目 と1段挟まる
        let submenuItems = current.children.flatMap { item($0).children }
        if !submenuItems.isEmpty {
            guard depth < maxDepth else { return [] }
            return submenuItems.flatMap { walk($0, path: path, depth: depth + 1) }
        }
        guard depth > 0, !current.character.isEmpty || current.virtualKey != nil else { return [] }
        return [RawMenuItem(path: path, character: current.character,
                            virtualKey: current.virtualKey, modifiers: current.modifiers)]
    }
}

// MARK: - キーと記号への変換

extension MenuShortcut {
    init?(id: Int, raw: RawMenuItem) {
        // 地球儀キーとの組み合わせは送信できない
        guard raw.modifiers & 0x10 == 0 else { return nil }
        var flags: CGEventFlags = raw.modifiers & 0x08 == 0 ? .maskCommand : []
        if raw.modifiers & 0x01 != 0 { flags.insert(.maskShift) }
        if raw.modifiers & 0x02 != 0 { flags.insert(.maskAlternate) }
        if raw.modifiers & 0x04 != 0 { flags.insert(.maskControl) }

        let keyCode: UInt16
        if let key = Self.keyCode(for: raw.character) {
            keyCode = key.code
            if key.needsShift { flags.insert(.maskShift) }
        } else if let virtualKey = raw.virtualKey, (0..<128).contains(virtualKey) {
            keyCode = UInt16(virtualKey)
        } else {
            return nil
        }
        self.init(id: id, path: raw.path, hotKey: HotKey(keyCode: keyCode, modifiers: flags.rawValue))
    }

    private static let keypad: ClosedRange<UInt16> = 65...92

    static func keyCode(for character: String) -> (code: UInt16, needsShift: Bool)? {
        guard let scalar = character.unicodeScalars.first, scalar.value > 0x20, scalar.value < 0x7F else { return nil }
        let target = character.uppercased()
        let codes = (0..<UInt16(128)).filter { !keypad.contains($0) }
        if let code = codes.first(where: { KeyNames.describe(HotKey(keyCode: $0, modifiers: 0)) == target }) {
            return (code, false)
        }
        let shifted = codes.first {
            CGEvent(keyboardEventSource: nil, virtualKey: $0, keyDown: true)
                .flatMap(NSEvent.init(cgEvent:))?.characters(byApplyingModifiers: .shift) == character
        }
        return shifted.map { ($0, true) }
    }

    /// どのアプリでも意味が同じキーと、項目名から分かるものだけ記号を選ぶ
    private var symbol: String {
        let byKey = [
            "⌘C": "doc.on.doc", "⌘V": "doc.on.clipboard", "⌘X": "scissors", "⌘Z": "arrow.uturn.backward",
            "⇧⌘Z": "arrow.uturn.forward", "⌘S": "square.and.arrow.down", "⌘W": "xmark", "⌘F": "magnifyingglass",
            "⌘P": "printer", "⌘O": "folder", "⌘,": "gearshape", "⌘Q": "power",
        ]
        if let symbol = byKey[KeyNames.describe(hotKey)] { return symbol }
        let byName: [(words: [String], symbol: String)] = [
            (["再読み込み", "reload", "refresh"], "arrow.clockwise"),
            (["返信", "reply"], "arrowshape.turn.up.left"),
            (["送信", "send"], "paperplane"),
            (["拡大", "zoom in"], "plus.magnifyingglass"),
            (["縮小", "zoom out"], "minus.magnifyingglass"),
            (["ブックマーク", "bookmark"], "bookmark"),
            (["サイドバー", "sidebar"], "sidebar.left"),
            (["新規", "new "], "plus"),
        ]
        let name = title.lowercased()
        return byName.first { $0.words.contains(where: name.contains) }?.symbol ?? "command"
    }
}

// MARK: - 一覧画面

@Observable
final class ShortcutPickerModel {
    enum State { case loading, notTrusted, loaded }

    /// WheelLuncher 自身を除いて、最後に前面だったアプリ
    private(set) var recentApp: NSRunningApplication?
    private(set) var target: NSRunningApplication?
    private(set) var state = State.loading
    private(set) var shortcuts: [MenuShortcut] = []
    var selection: Set<Int> = []

    func noteActivated(_ app: NSRunningApplication?) {
        guard let app, app != .current, app.activationPolicy == .regular, app.bundleIdentifier != nil else { return }
        recentApp = app
    }

    func start() {
        target = recentApp
        load()
    }

    func load() {
        shortcuts = []
        selection = []
        guard let target else { return }
        guard AppAccess.isAllowed(target.bundleIdentifier, prompts: true) else {
            state = .notTrusted
            return
        }
        state = .loading
        let processID = target.processIdentifier
        Task {
            let raw = await Task.detached { MenuReader.read(processID: processID) }.value
            // 読んでいる間に別のアプリへ切り替わった結果は捨てる
            guard self.target?.processIdentifier == processID else { return }
            show(raw)
        }
    }

    func show(_ raw: [RawMenuItem]) {
        shortcuts = raw.enumerated().compactMap { MenuShortcut(id: $0.offset, raw: $0.element) }
        state = .loaded
    }
}

struct ShortcutPickerView: View {
    @Bindable var picker: ShortcutPickerModel
    let settings: SettingsModel
    @Environment(\.openWindow) private var openWindow
    @State private var query = ""
    @State private var folderID: UUID?
    @State private var message: String?

    var body: some View {
        Group {
            if let app = picker.target, let bundleID = app.bundleIdentifier {
                switch picker.state {
                case .loading:
                    ProgressView("メニューを読み取っています…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .notTrusted:
                    notTrusted
                case .loaded where picker.shortcuts.isEmpty:
                    ContentUnavailableView {
                        Label("ショートカットが見つかりません", systemImage: "keyboard")
                    } description: {
                        Text("\(app.localizedName ?? bundleID) が起動しているか確かめて、読み直してください。")
                    } actions: {
                        Button("読み直す") { picker.load() }
                    }
                case .loaded:
                    list(bundleID: bundleID)
                }
            } else {
                ContentUnavailableView("対象のアプリがありません", systemImage: "app.dashed",
                                       description: Text("使いたいアプリを一度前面に出してから、開き直してください。"))
            }
        }
        .frame(minWidth: 460, minHeight: 520)
        .navigationTitle("\(picker.target?.localizedName ?? "") のショートカット")
        .onChange(of: picker.target) {
            query = ""
            folderID = nil
            message = nil
        }
    }

    private var notTrusted: some View {
        ContentUnavailableView {
            Label("アクセシビリティの許可が必要です", systemImage: "lock")
        } description: {
            Text("メニューを読み取るために、このアプリの操作を WheelLuncher に許可してから、読み直してください。")
        } actions: {
            Button("システム設定を開く") {
                PrivacyPane.accessibility.open()
            }
            Button("読み直す") { picker.load() }
        }
    }

    private var groups: [(menu: String, items: [MenuShortcut])] {
        let matched = picker.shortcuts.filter {
            query.isEmpty || $0.path.joined(separator: " ").localizedCaseInsensitiveContains(query)
        }
        var order: [String] = []
        for item in matched where !order.contains(item.path[0]) { order.append(item.path[0]) }
        return order.map { menu in (menu, matched.filter { $0.path[0] == menu }) }
    }

    private func list(bundleID: String) -> some View {
        VStack(spacing: 0) {
            List {
                ForEach(groups, id: \.menu) { group in
                    Section(group.menu) {
                        ForEach(group.items) { row($0, bundleID: bundleID) }
                    }
                }
            }
            .searchable(text: $query, prompt: "項目名で検索")
            Divider()
            footer(bundleID: bundleID)
        }
    }

    private func row(_ item: MenuShortcut, bundleID: String) -> some View {
        let isPlaced = settings.hasShortcut(item.hotKey, bundleID: bundleID)
        return Toggle(isOn: Binding(
            get: { isPlaced || picker.selection.contains(item.id) },
            set: { isOn in
                message = nil
                if isOn { picker.selection.insert(item.id) } else { picker.selection.remove(item.id) }
            }
        )) {
            HStack {
                Text(item.path.dropFirst().joined(separator: " > ")).lineLimit(1)
                Spacer()
                if isPlaced { Text("配置済み").font(.caption).foregroundStyle(.secondary) }
                Text(KeyNames.describe(item.hotKey)).monospaced().foregroundStyle(.secondary)
            }
        }
        .disabled(isPlaced)
    }

    private func footer(bundleID: String) -> some View {
        let count = picker.selection.count
        let range = settings.addableCount(bundleID: bundleID, folderID: folderID)
        let folders = settings.folders(bundleID: bundleID)
        return HStack {
            if !folders.isEmpty {
                Picker("追加先", selection: $folderID) {
                    Text("ホイール").tag(UUID?.none)
                    ForEach(folders) { Text($0.label).tag(Optional($0.id)) }
                }
                .fixedSize()
            }
            Text(message ?? hint(count: count, range: range))
                .font(.callout)
                .foregroundStyle(count > range.upperBound ? .red : .secondary)
            Spacer()
            Button("設定で並べ替え…") {
                settings.selectProfile(bundleID: bundleID)
                openWindow(id: "settings")
            }
            .disabled(!settings.hasProfile(bundleID: bundleID))
            Button("追加") {
                let slots = picker.shortcuts.filter { picker.selection.contains($0.id) }.map(\.slot)
                if settings.addShortcuts(slots, bundleID: bundleID, folderID: folderID) {
                    picker.selection = []
                    message = "\(slots.count) 個を追加しました"
                } else {
                    message = "保存できませんでした。設定画面を確認してください"
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(count == 0 || !range.contains(count))
        }
        .padding(12)
    }

    private func hint(count: Int, range: ClosedRange<Int>) -> String {
        if range.upperBound == 0 { return "いっぱいです。設定で項目を減らしてください" }
        if count > range.upperBound { return "\(count) 個選択中（あと \(range.upperBound) 個まで）" }
        if range.lowerBound > 1, count < range.lowerBound { return "\(range.lowerBound) 個以上選んでください" }
        return "\(count) 個選択中（\(range.upperBound) 個まで）"
    }
}
