//
//  WheelModel.swift
//  Flickdrop
//
//

import AppKit
import ApplicationServices
import Observation

enum ActionKind: Codable{
    case launchApp(bundleID: String)
    case openURL(String)
    case keystroke(keyCode: UInt16, modifiers: UInt64)
    case menuItem (path: [String])
    case pasteText(String)
    case folder(slots: [Slot])
    case openFile(path: String)
    case runShortcut(id: String, name: String)
    /// 開くときに、共通ホイールの項目を中身とするフォルダに置き換わる
    case commonWheel
    case clipboardHistory
    /// 使い方の記録から選んだ候補を、ダイヤルに並べる
    case suggestions
    /// menuTitles は Chrome の「プロファイル」メニューに出うる名前。手動で指定したときは nil
    case chromeProfile(directory: String, name: String, menuTitles: [String]?)
}

struct Slot: Codable, Identifiable{
    var id = UUID()
    var label: String
    var symbol: String
    /// "#RRGGBB"。nil なら記号だけを出す
    var color: String?
    /// フォルダをダイヤルで開いたときの並び。false なら新しい順
    var sortsByName = false
    var action: ActionKind
    
    init(label: String, symbol: String, action: ActionKind){
        self.label = label
        self.symbol = symbol
        self.action = action
    }
    
    init(from decoder: Decoder) throws{
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        label = try c.decode(String.self, forKey: .label)
        symbol = try c.decode(String.self, forKey: .symbol)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        sortsByName = try c.decodeIfPresent(Bool.self, forKey: .sortsByName) ?? false
        action = try c.decode(ActionKind.self, forKey: .action)
    }
}

extension Slot {
    /// フォルダの中身。フォルダでなければ nil
    var children: [Slot]? {
        get {
            if case .folder(let slots) = action { return slots }
            return nil
        }
        set {
            if let newValue { action = .folder(slots: newValue) }
        }
    }

    /// 前面のアプリを操作するので、そのアプリへの許可が要る
    var controlsFrontApp: Bool {
        switch action {
        case .keystroke, .menuItem, .pasteText, .clipboardHistory: true
        case .folder(let slots): slots.contains(where: \.controlsFrontApp)
        default: false
        }
    }

    /// 階層は2段までなので、外側に開くものはフォルダに入れられない
    var fitsInFolder: Bool {
        switch action {
        case .folder, .commonWheel, .clipboardHistory, .suggestions: false
        default: true
        }
    }

    func duplicated() -> Slot {
        var copy = Slot(label: label, symbol: symbol, action: action)
        copy.color = color
        copy.sortsByName = sortsByName
        copy.children = children?.map { $0.duplicated() }
        return copy
    }
}

struct Profile: Codable, Identifiable{
    var id = UUID()
    var appBundleID: String?
    var slots:[Slot]
    
    init(appBundleID: String?, slots:[Slot]){
        self.appBundleID = appBundleID
        self.slots = slots
    }
    
    init(from decoder: Decoder) throws{
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        appBundleID = try c.decodeIfPresent(String.self, forKey: .appBundleID)
                slots = try c.decode([Slot].self, forKey: .slots)
    }
}

/// modifiers は CGEventFlags / NSEvent.ModifierFlags 共通の生値
struct HotKey: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt64

    // Ctrl+Space は入力ソース切替と競合するので Option+Space にする
    static let `default` = HotKey(keyCode: 49, modifiers: CGEventFlags.maskAlternate.rawValue)
}

/// 好みで切り替えられる見た目
struct Appearance: Codable, Equatable {
    var waterLight = true
    var ripple = true
    var jelly = true
    var iconsFollowFinger = false
    var dialNameList = true
    var dialFolderColors = true
    var dialFolderInitials = true
}

extension Appearance {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        waterLight = try c.decodeIfPresent(Bool.self, forKey: .waterLight) ?? waterLight
        ripple = try c.decodeIfPresent(Bool.self, forKey: .ripple) ?? ripple
        jelly = try c.decodeIfPresent(Bool.self, forKey: .jelly) ?? jelly
        iconsFollowFinger = try c.decodeIfPresent(Bool.self, forKey: .iconsFollowFinger) ?? iconsFollowFinger
        dialNameList = try c.decodeIfPresent(Bool.self, forKey: .dialNameList) ?? dialNameList
        dialFolderColors = try c.decodeIfPresent(Bool.self, forKey: .dialFolderColors) ?? dialFolderColors
        dialFolderInitials = try c.decodeIfPresent(Bool.self, forKey: .dialFolderInitials) ?? dialFolderInitials
    }
}

struct WheelConfig: Codable {
    var profiles: [Profile]
    var hotKey: HotKey = .default
    var opensWithTrackpad = true
    /// ダイヤルを、マウスの1段で何件進めるか
    var dialScrollSpeed = 1.0
    var recordsClipboard = true
    var recordsActivity = true
    var appearance = Appearance()

    static let `default` = WheelConfig(profiles: [
        Profile(appBundleID: nil, slots: [
            .init(label: "Finder", symbol: "folder", action: .launchApp(bundleID: "com.apple.finder")),
            .init(label: "Safari", symbol: "safari", action: .launchApp(bundleID: "com.apple.Safari")),
            .init(label: "Terminal", symbol: "terminal", action: .launchApp(bundleID: "com.apple.Terminal")),
            .init(label: "メモ", symbol: "note.text", action: .launchApp(bundleID: "com.apple.Notes")),
            .init(label: "カレンダー", symbol: "calendar", action: .launchApp(bundleID: "com.apple.iCal")),
            .init(label: "ミュージック", symbol: "music.note", action: .launchApp(bundleID: "com.apple.Music")),
            .init(label: "メール", symbol: "envelope", action: .launchApp(bundleID: "com.apple.mail")),
            .init(label: "システム設定", symbol: "gearshape", action: .launchApp(bundleID: "com.apple.systempreferences")),
        ]),
    ])
}

extension WheelConfig {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profiles = try c.decode([Profile].self, forKey: .profiles)
        hotKey = try c.decodeIfPresent(HotKey.self, forKey: .hotKey) ?? .default
        opensWithTrackpad = try c.decodeIfPresent(Bool.self, forKey: .opensWithTrackpad) ?? true
        dialScrollSpeed = min(max(try c.decodeIfPresent(Double.self, forKey: .dialScrollSpeed) ?? 1, 0.1), 4)
        recordsClipboard = try c.decodeIfPresent(Bool.self, forKey: .recordsClipboard) ?? true
        recordsActivity = try c.decodeIfPresent(Bool.self, forKey: .recordsActivity) ?? true
        appearance = try c.decodeIfPresent(Appearance.self, forKey: .appearance) ?? Appearance()
        if profiles.isEmpty {
            throw DecodingError.dataCorruptedError(forKey: .profiles, in: c, debugDescription: "profiles が空です")
        }
    }
}

/// 設定は ~/Library/Application Support/Wheel/config.json。
/// ホイールを開くたびに読み直すので、編集したら保存するだけで反映される。
final class SettingsStore {
    let fileURL: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Wheel", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("config.json")
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try? save(.default)
        }
    }

    func load() -> WheelConfig {
        guard let config = try? read() else {
            print("Flickdrop: config.json を読めなかったのでデフォルトを使います")
            return .default
        }
        return config
    }

    func read() throws -> WheelConfig {
        try JSONDecoder().decode(WheelConfig.self, from: Data(contentsOf: fileURL))
    }

    func save(_ config: WheelConfig) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(config).write(to: fileURL, options: .atomic)
    }

    /// 読めなくなった設定ファイルを別名で残してから、デフォルトを書き込む
    func resetToDefault() throws {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let backup = fileURL.deletingLastPathComponent()
                .appendingPathComponent("config.broken-\(Int(Date().timeIntervalSince1970)).json")
            try FileManager.default.moveItem(at: fileURL, to: backup)
        }
        try save(.default)
    }
}

// MARK: - 実行部（ストラテジー）

@MainActor
protocol ActionExecuting {
    func execute()
}

struct LaunchAppAction: ActionExecuting {
    let bundleID: String
    func execute() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            print("Flickdrop: app not found for bundle ID \(bundleID)")
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

struct ChromeProfileAction: ActionExecuting {
    static let bundleID = "com.google.Chrome"

    let directory: String
    let menuTitles: [String]

    /// chrome://version のパスを丸ごと貼り付けた場合も、Chrome が受け付けるフォルダ名にする
    static func folderName(_ directory: String) -> String {
        (directory.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).lastPathComponent
    }

    func execute() {
        // Chrome の応答を待つ間に、ホイールの閉じる動きが止まらないようにする
        Task {
            // 引数で起動すると毎回ウインドウが増えるので、まずメニューで切り替える
            let menuTitles = menuTitles
            if await Task.detached(operation: { ChromeProfileMenu.select(menuTitles) }).value { return }
            launch()
        }
    }

    private func launch() {
        let folderName = Self.folderName(directory)
        guard !folderName.isEmpty,
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        // 起動中の Chrome には引数が渡らないので、別プロセスとして起動し、本体へ引き継がせる
        configuration.createsNewApplicationInstance = true
        configuration.arguments = ["--profile-directory=\(folderName)"]
        NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }
}

/// プロフィール画像の控え。Chrome への許可が外れてもアイコンを出せるように、自分のフォルダに置く
@Observable
final class ChromeProfileIcons {
    static let shared = ChromeProfileIcons()

    private let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Wheel/ChromeIcons", isDirectory: true)
    private var icons: [String: NSImage] = [:]
    @ObservationIgnored private var missing: Set<String> = []

    func icon(directory: String) -> NSImage? {
        let name = ChromeProfileAction.folderName(directory)
        if let icon = icons[name] { return icon }
        guard !name.isEmpty, !missing.contains(name) else { return nil }
        guard let picture = NSImage(contentsOf: file(name)) else {
            missing.insert(name)
            return nil
        }
        let icon = Self.badged(picture)
        // 描画中に監視対象を書き換えない
        Task { icons[name] = icon }
        return icon
    }

    /// nil を渡すと控えを消し、Chrome のアイコンに戻す
    func update(directory: String, data: Data?) throws {
        let name = ChromeProfileAction.folderName(directory)
        guard !name.isEmpty else { return }
        if let data, let picture = NSImage(data: data) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file(name), options: .atomic)
            icons[name] = Self.badged(picture)
        } else {
            try? FileManager.default.removeItem(at: file(name))
            missing.insert(name)
            icons[name] = nil
        }
    }

    private func file(_ name: String) -> URL { folder.appendingPathComponent("\(name).png") }

    /// 写真だけでは何が開くか分からないので、右下に Chrome のアイコンを重ねる
    private static func badged(_ picture: NSImage) -> NSImage {
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ChromeProfileAction.bundleID)
        let badge = app.map { NSWorkspace.shared.icon(forFile: $0.path) }
        return NSImage(size: NSSize(width: 128, height: 128), flipped: false) { rect in
            let circle = rect.insetBy(dx: 6, dy: 6)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(ovalIn: circle).addClip()
            let side = min(picture.size.width, picture.size.height)
            picture.draw(in: circle, from: NSRect(x: (picture.size.width - side) / 2, y: (picture.size.height - side) / 2,
                                                  width: side, height: side), operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            badge?.draw(in: NSRect(x: 70, y: 0, width: 58, height: 58))
            return true
        }
    }
}

/// Chrome の「プロファイル」メニュー。選ぶと、開いているウインドウがあれば前に出る
nonisolated enum ChromeProfileMenu {
    private static let titles = ["プロファイル", "Profiles"]

    /// 候補は具体的な順に並んでいる。プロファイルの後ろの「編集…」などは区切り線で除く
    static func index(of candidates: [String], in titles: [String]) -> Int? {
        let titles = titles.prefix { !$0.isEmpty }.map(normalized)
        return candidates.lazy.filter { !$0.isEmpty }.compactMap { titles.firstIndex(of: normalized($0)) }.first
    }

    /// 括弧の全角・半角と空白は、Chrome の表示言語で変わる
    private static func normalized(_ title: String) -> String {
        title.replacingOccurrences(of: "（", with: "(").replacingOccurrences(of: "）", with: ")")
            .filter { !$0.isWhitespace }
    }

    static func select(_ candidates: [String]) -> Bool {
        guard candidates.contains(where: { !$0.isEmpty }), isRunning,
              AppAccess.isAllowed("com.google.Chrome", prompts: true), let (app, items) = open(),
              let index = index(of: candidates, in: items.map { axValue($0, kAXTitleAttribute) as? String ?? "" })
        else { return false }
        let result = AXUIElementPerformAction(items[index], kAXPressAction as CFString)
        // 応答待ちの時間切れでも、メニュー自体は実行されている
        guard result == .success || result == .cannotComplete else { return false }
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        return true
    }

    private static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").isEmpty
    }

    private static func open() -> (app: AXUIElement, items: [AXUIElement])? {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome")
        guard let process = running.first else { return nil }
        let app = AXUIElementCreateApplication(process.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1)
        guard let menuBar = axValue(app, kAXMenuBarAttribute) else { return nil }
        let menu = axChildren(menuBar as! AXUIElement).first {
            titles.contains(axValue($0, kAXTitleAttribute) as? String ?? "")
        }
        guard let menu else { return nil }
        return (app, axChildren(menu).flatMap(axChildren))
    }
}

struct OpenURLAction: ActionExecuting {
    let urlString: String
    func execute() {
        guard let url = Self.url(urlString), NSWorkspace.shared.open(url) else { return NSSound.beep() }
    }

    /// 「example.com」のような、https:// を省いた書き方も受け付ける
    static func url(_ string: String) -> URL? {
        let string = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !string.isEmpty else { return nil }
        if let url = URL(string: string), url.scheme != nil,
           string.contains("://") || NSWorkspace.shared.urlForApplication(toOpen: url) != nil { return url }
        return URL(string: "https://\(string)")
    }
}

struct OpenFileAction: ActionExecuting {
    let path: String
    func execute() {
        guard !path.isEmpty, NSWorkspace.shared.open(URL(fileURLWithPath: path)) else { return NSSound.beep() }
    }
}

struct RunShortcutAction: ActionExecuting {
    let id: String
    func execute() {
        guard !id.isEmpty else { return }
        let process = Process()
        process.executableURL = ShortcutsLibrary.command
        process.arguments = ["run", id]
        process.terminationHandler = { finished in
            if finished.terminationStatus != 0 { DispatchQueue.main.async { NSSound.beep() } }
        }
        do { try process.run() } catch { NSSound.beep() }
    }
}

/// macOS の「ショートカット」App に登録されているもの
nonisolated enum ShortcutsLibrary {
    static let command = URL(fileURLWithPath: "/usr/bin/shortcuts")

    struct Entry: Hashable, Sendable {
        let id: String
        let name: String
    }

    static func load() throws -> [Entry] {
        let process = Process()
        let output = Pipe()
        process.executableURL = command
        process.arguments = ["list", "--show-identifiers"]
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return parse(String(decoding: data, as: UTF8.self))
    }

    /// 1行に「名前 (識別子)」の形で並ぶ。名前にも括弧が入りうる
    static func parse(_ text: String) -> [Entry] {
        text.split(separator: "\n").compactMap { line in
            guard line.hasSuffix(")"), let open = line.range(of: " (", options: .backwards) else { return nil }
            let id = String(line[open.upperBound...].dropLast())
            return UUID(uuidString: id) == nil ? nil : Entry(id: id, name: String(line[..<open.lowerBound]))
        }
    }
}

nonisolated enum AppAccess {
    static var allowsAllApps: Bool { check(kAXTrustedCheckTargetAllApplications, prompts: false) }

    /// prompts が true なら、未許可のときに macOS の確認を出す。結果を待たずに false を返す
    static func isAllowed(_ bundleID: String?, prompts: Bool) -> Bool {
        guard let bundleID else { return AXIsProcessTrusted() }
        return check(bundleID as CFString, prompts: prompts)
    }

    private static func check(_ target: CFString, prompts: Bool) -> Bool {
        AXIsProcessTrustedWithOptions([
            kAXTrustedCheckOptionPrompt.takeUnretainedValue(): prompts as CFBoolean,
            kAXTrustedCheckOptionTargetBundleIdentifier: target,
        ] as CFDictionary)
    }
}

enum FrontApp {
    /// アプリごとの許可ではキーを送れないので、同じショートカットのメニュー項目を押す
    static func perform(_ hotKey: HotKey) async -> Bool {
        if CGPreflightPostEventAccess() {
            sendKeystroke(keyCode: hotKey.keyCode, modifiers: CGEventFlags(rawValue: hotKey.modifiers))
            return true
        }
        guard let app = NSWorkspace.shared.frontmostApplication,
              AppAccess.isAllowed(app.bundleIdentifier, prompts: true) else {
            NSSound.beep()
            return false
        }
        let processID = app.processIdentifier
        let pattern = MenuKeyPattern(hotKey)
        let isPressed = await Task.detached { MenuReader.press(pattern, processID: processID) }.value
        if !isPressed { NSSound.beep() }
        return isPressed
    }
}

struct KeystrokeAction: ActionExecuting {
    let keyCode: UInt16
    let modifiers: CGEventFlags
    func execute() {
        Task { _ = await FrontApp.perform(HotKey(keyCode: keyCode, modifiers: modifiers.rawValue)) }
    }
}

struct PasteTextAction: ActionExecuting {
    let text: String
    func execute() {
        guard !text.isEmpty else { return }
        PasteAction(contents: ClipboardContents(text: text)).execute()
    }
}

struct PasteAction: ActionExecuting {
    private static var last: Task<Void, Never>?

    let contents: ClipboardContents
    func execute() {
        // 前の貼り付けが元の内容を戻す前に始めると、一時的な内容を元の内容と取り違える
        let previous = Self.last
        Self.last = Task {
            await previous?.value
            await paste()
        }
    }

    private func paste() async {
        let pasteboard = NSPasteboard.general
        let saved = Self.saved(pasteboard)
        let changeCount = Self.place(contents, on: pasteboard)
        // 貼り付けられなかったときは、手で貼れるように内容を残す
        guard await FrontApp.perform(HotKey(keyCode: 9, modifiers: CGEventFlags.maskCommand.rawValue)) else { return } // ⌘V
        // 貼り付けの完了は分からないので、アプリが読み終わるまで待つ
        try? await Task.sleep(for: .seconds(0.6))
        saved?.restore(to: pasteboard, ifUnchangedSince: changeCount)
    }

    /// 読めなかったときは nil。空の内容で「復元」してしまわないように、空と区別する
    private static func saved(_ pasteboard: NSPasteboard) -> ClipboardContents? {
        guard ![.ask, .alwaysDeny].contains(pasteboard.accessBehavior) else { return nil }
        let saved = ClipboardContents(pasteboard)
        return saved.firstType == nil && pasteboard.types?.isEmpty == false ? nil : saved
    }

    static func place(_ contents: ClipboardContents, on pasteboard: NSPasteboard) -> Int {
        let items = contents.pasteboardItems
        // クリップボード履歴アプリに、一時的な内容だと伝える慣習の印
        items.first?.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pasteboard.clearContents()
        pasteboard.writeObjects(items)
        return pasteboard.changeCount
    }
}

struct ClipboardContents: Equatable {
    private var items: [[NSPasteboard.PasteboardType: Data]]
    /// コピー元が一番に勧める形式
    private(set) var firstType: NSPasteboard.PasteboardType?

    init(text: String) {
        items = [[.string: Data(text.utf8)]]
        firstType = .string
    }

    init(_ pasteboard: NSPasteboard, maxBytes: Int = .max) {
        items = []
        var bytes = 0
        for item in pasteboard.pasteboardItems ?? [] {
            var contents: [NSPasteboard.PasteboardType: Data] = [:]
            // promised は受け取った時点で書き出しが始まる、ドラッグ用の形式
            for type in item.types where contents[type] == nil && !type.rawValue.contains("promised") {
                guard let data = item.data(forType: type), bytes + data.count <= maxBytes else { continue }
                bytes += data.count
                contents[type] = data
                if firstType == nil { firstType = type }
            }
            if !contents.isEmpty { items.append(contents) }
        }
    }

    var byteCount: Int { items.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } } }

    func values(of type: NSPasteboard.PasteboardType) -> [Data] { items.compactMap { $0[type] } }

    mutating func remove(_ types: [NSPasteboard.PasteboardType]) {
        for i in items.indices { types.forEach { items[i][$0] = nil } }
    }

    /// TIFF は圧縮されておらず大きいので、同じ絵の PNG で持つ
    mutating func replaceTIFF(with png: Data) {
        guard let i = items.firstIndex(where: { $0[.tiff] != nil }) else { return }
        items[i][.tiff] = nil
        if items[i][.png] == nil { items[i][.png] = png }
    }

    var pasteboardItems: [NSPasteboardItem] {
        items.map { contents in
            let item = NSPasteboardItem()
            contents.forEach { item.setData($0.value, forType: $0.key) }
            return item
        }
    }

    /// 待っている間に別のものがコピーされていたら、そちらを優先する
    func restore(to pasteboard: NSPasteboard, ifUnchangedSince changeCount: Int) {
        guard pasteboard.changeCount == changeCount else { return }
        pasteboard.clearContents()
        pasteboard.writeObjects(pasteboardItems)
    }
}

/// ショートカットが無いメニュー項目用。前面アプリのメニューを名前で辿って AXPress する。
struct MenuItemAction: ActionExecuting {
    let path: [String]
    func execute() {
        guard !path.isEmpty,
              let app = NSWorkspace.shared.frontmostApplication,
              AppAccess.isAllowed(app.bundleIdentifier, prompts: true) else { return NSSound.beep() }
        let processID = app.processIdentifier, path = path
        // 相手のアプリの応答を待つ間に、ホイールが画面に残ったまま止まらないようにする
        Task {
            if await !Task.detached(operation: { Self.press(path, processID: processID) }).value { NSSound.beep() }
        }
    }

    nonisolated private static func press(_ path: [String], processID: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(app, 1)
        guard let menuBar = axValue(app, kAXMenuBarAttribute),
              let item = findMenuItem(in: menuBar as! AXUIElement, path: path) else { return false }
        let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
        // 応答待ちの時間切れでも、メニュー自体は実行されている
        return result == .success || result == .cannotComplete
    }
}

@MainActor
private func sendKeystroke(keyCode: UInt16, modifiers: CGEventFlags) {
    // キー送信にはアクセシビリティ権限が必要（初回起動時に許可ダイアログが出る）
    for keyDown in [true, false] {
        guard let event = CGEvent(keyboardEventSource: nil,
                                  virtualKey: CGKeyCode(keyCode),
                                  keyDown: keyDown) else { continue }
        event.flags = modifiers
        event.post(tap: .cghidEventTap)
    }
}

private nonisolated func axValue(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    return value
}

private nonisolated func axChildren(_ element: AXUIElement) -> [AXUIElement] {
    (axValue(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
}

private nonisolated func findMenuItem(in element: AXUIElement, path: [String]) -> AXUIElement? {
    guard let head = path.first else { return element }
    // メニューバー項目 → メニュー → 項目、と1段挟まるので子と孫の両方を見る
    let candidates = axChildren(element) + axChildren(element).flatMap(axChildren)
    for child in candidates where (axValue(child, kAXTitleAttribute) as? String) == head {
        if path.count == 1 { return child }
        if let found = findMenuItem(in: child, path: Array(path.dropFirst())) { return found }
    }
    return nil
}

// enum → ストラテジーへの変換はここ1箇所だけ（switch の網羅性チェックはここで効く）
extension ActionKind {
    /// フォルダや候補には、それ自体に実行するものがないので nil
    @MainActor var executor: ActionExecuting? {
        switch self {
        case .launchApp(let bundleID): return LaunchAppAction(bundleID: bundleID)
        case .openURL(let url): return OpenURLAction(urlString: url)
        case .keystroke(let keyCode, let modifiers):
            return KeystrokeAction(keyCode: keyCode, modifiers: CGEventFlags(rawValue: modifiers))
        case .menuItem(let path): return MenuItemAction(path: path)
        case .pasteText(let text): return PasteTextAction(text: text)
        case .folder, .commonWheel, .suggestions: return nil
        case .clipboardHistory: return PasteLatestAction()
        case .openFile(let path): return OpenFileAction(path: path)
        case .runShortcut(let id, _): return RunShortcutAction(id: id)
        case .chromeProfile(let directory, let name, let menuTitles):
            return ChromeProfileAction(directory: directory, menuTitles: menuTitles ?? [name])
        }
    }
}

// MARK: - モデル

/// 角度はすべて、上を 0 とする時計回りのラジアン
enum WheelGeometry {
    // 境目での手ぶれで選択が振動しないよう、入る側と出る側の境界をずらす
    static let deadZoneExit = 44.0
    static let deadZoneEnter = 36.0
    static let outerRingEnter = 170.0
    static let outerRingExit = 150.0
    static let boundaryMargin = 6.0

    static let holeRadius = 56.0
    static let dialHoleRadius = 104.0
    static let innerRingRadius = 160.0
    static let outerRingInnerRadius = 176.0
    static let outerRingRadius = 260.0
    static let panelSize = 560.0

    static func childStep(count: Int) -> Double {
        min(24 * .pi / 180, 2 * .pi / Double(count))
    }

    static func childAngle(index: Int, count: Int, folderAngle: Double) -> Double {
        folderAngle + (Double(index) - Double(count - 1) / 2) * childStep(count: count)
    }
}

@MainActor
@Observable
final class WheelModel {
    /// 開くアニメーションの開始に使う
    var isPresented = false
    /// 選んだ項目へ吸い込まれる間は、選択を残したまま閉じる
    private(set) var isClosing = false
    private(set) var selectedIndex: Int?
    private(set) var selectedChildIndex: Int?
    /// 未選択の範囲より外にある指の位置。角度は上を 0 とする時計回り
    private(set) var pointer: Pointer?
    /// フォルダや履歴の項目から外へ押し出すと、中身を選ぶダイヤルになる
    private(set) var dial: Dial?
    private(set) var appearance = Appearance()
    private(set) var dialScrollSpeed = 1.0
    private(set) var slots: [Slot] = WheelConfig.default.profiles[0].slots

    let store: SettingsStore

    /// 開いてから離すまでの、行動ログに残す材料
    private struct Session {
        let openedAt: TimeInterval
        let front: String?
        let trigger: String?
        let isAppWheel: Bool
        var changes = 0
        var changedAt: TimeInterval?
        var dialKind: String?
        var candidates: [ActivityEvent.Candidate]?
    }
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private var suggestionSlots: [Slot] = []

    struct Pointer: Equatable {
        var angle: Double
        var distance: Double
    }

    init(store: SettingsStore) {
        self.store = store
    }

    func close(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        dial?.settle(at: time)
        isClosing = true
        isPresented = false
    }

    /// ホイールを開く直前に呼ぶ。設定を読み直し、前面アプリ用プロファイルがあれば切り替える。
    func prepare(frontmostBundleID: String?, trigger: String? = nil) {
        let config = store.load()
        appearance = config.appearance
        dialScrollSpeed = config.dialScrollSpeed
        let profile = config.profiles.first { $0.appBundleID == frontmostBundleID }
            ?? config.profiles.first { $0.appBundleID == nil }
            ?? config.profiles[0]
        slots = profile.slots.isEmpty ? WheelConfig.default.profiles[0].slots : profile.slots
        let common = config.profiles.first { $0.appBundleID == nil }?.slots ?? []
        for i in slots.indices {
            if case .commonWheel = slots[i].action { slots[i].children = common.filter(\.fitsInFolder) }
        }
        suggestionSlots = slots + common
        isClosing = false
        isPresented = false
        clearSelection()
        session = Session(openedAt: ProcessInfo.processInfo.systemUptime, front: frontmostBundleID, trigger: trigger,
                          isAppWheel: profile.appBundleID != nil)
    }

    var hasFolder: Bool { slots.contains { $0.children?.isEmpty == false } }

    /// 選択中のフォルダの中身
    var openChildren: [Slot] { selectedIndex.flatMap { slots[$0].children } ?? [] }

    var selectedSlot: Slot? {
        if let selectedChildIndex { return openChildren[selectedChildIndex] }
        return selectedIndex.map { slots[$0] }
    }

    func slotAngle(_ index: Int) -> Double {
        2 * .pi * Double(index) / Double(slots.count)
    }

    func clearSelection() {
        selectedIndex = nil
        selectedChildIndex = nil
        pointer = nil
        dial = nil
    }

    /// ホイール中心からの距離で選択を更新する（y は上向き）
    func select(dx: Double, dy: Double, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let previous = (selectedIndex, selectedChildIndex)
        defer {
            if previous != (selectedIndex, selectedChildIndex) {
                session?.changes += 1
                session?.changedAt = time
            }
        }
        let distance = hypot(dx, dy)
        let deadZone = selectedIndex == nil ? WheelGeometry.deadZoneExit : WheelGeometry.deadZoneEnter
        guard distance > deadZone, !slots.isEmpty else { return clearSelection() }
        let angle = atan2(dx, dy)
        pointer = Pointer(angle: angle, distance: distance)
        if let dial { return dial.turn(to: angle, at: time) }
        let margin = WheelGeometry.boundaryMargin / distance
        let isOutside = distance > (selectedChildIndex == nil
            ? WheelGeometry.outerRingEnter : WheelGeometry.outerRingExit)

        // 外側のリングにいる間は、角度が隣の項目にかかってもフォルダを切り替えない
        if !(isOutside && !openChildren.isEmpty) {
            let step = 2 * .pi / Double(slots.count)
            let keepsCurrent = selectedIndex.map {
                abs(remainder(angle - slotAngle($0), 2 * .pi)) <= step / 2 + margin
            } ?? false
            if !keepsCurrent {
                selectedIndex = (Int((angle / step).rounded()) + slots.count) % slots.count
            }
        }

        if isOutside, let selectedIndex {
            switch slots[selectedIndex].action {
            case .openFile(let path) where Dial.isBrowsable(path):
                let dial = Dial(angle: angle, at: time)
                dial.load(folder: path, sortsByName: slots[selectedIndex].sortsByName)
                self.dial = dial
                session?.dialKind = "folder"
                return
            case .clipboardHistory:
                let dial = Dial(angle: angle, at: time)
                dial.show(ClipboardHistory.shared.dialItems, emptyMessage: ClipboardHistory.shared.emptyMessage)
                self.dial = dial
                session?.dialKind = "clipboard"
                return
            case .suggestions:
                let dial = Dial(angle: angle, at: time)
                let (candidates, bySlot) = Suggestions.current(slots: suggestionSlots, front: session?.front)
                dial.show(Suggestions.dialItems(candidates, slots: bySlot), emptyMessage: "まだ候補がありません")
                self.dial = dial
                session?.dialKind = "suggestions"
                session?.candidates = candidates
                return
            default: break
            }
        }

        guard isOutside, let selectedIndex, !openChildren.isEmpty else {
            selectedChildIndex = nil
            return
        }
        let count = openChildren.count
        let difference = remainder(angle - slotAngle(selectedIndex), 2 * .pi)
        let step = WheelGeometry.childStep(count: count)
        let position = difference / step + Double(count - 1) / 2
        if let current = selectedChildIndex, abs(position - Double(current)) <= 0.5 + margin / step { return }
        selectedChildIndex = min(max(Int(position.rounded()), 0), count - 1)
    }

    func runSelected(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        var ran: String?
        if let dial, dial.isIntentional(at: time), let item = dial.selected {
            item.run()
            ran = session?.dialKind == "suggestions" ? item.id : selectedSlot?.logKey
        } else if let slot = selectedSlot, let executor = slot.action.executor {
            executor.execute()
            ran = slot.logKey
        }
        record(ran: ran, at: time)
    }

    private func record(ran: String?, at time: TimeInterval) {
        guard ActivityLog.shared.isRecording, let session else { return }
        self.session = nil
        let candidates = session.candidates ?? Suggestions.current(slots: suggestionSlots, front: session.front).candidates
        ActivityLog.shared.add(ActivityEvent(time: .now, app: session.front, wheel: .init(
            trigger: session.trigger, isAppWheel: session.isAppWheel, slotCount: slots.count,
            slot: selectedIndex, slotKey: selectedIndex.map { slots[$0].logKey }, child: selectedChildIndex,
            outcome: ran != nil ? .run : selectedIndex == nil ? .cancel : .nothing, ran: ran,
            totalMs: Int((time - session.openedAt) * 1000),
            lastChangeMs: session.changedAt.map { Int(($0 - session.openedAt) * 1000) }, changes: session.changes,
            dial: session.dialKind, dialIndex: dial?.selected == nil ? nil : dial?.index, dialCount: dial?.items.count,
            copied: Suggestions.copiedKind, candidates: candidates, showedCandidates: session.candidates != nil
        )))
    }
}

