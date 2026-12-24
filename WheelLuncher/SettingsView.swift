import AppKit
import ApplicationServices
import Observation
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

@Observable
final class SettingsModel {
    enum Tab {
        case general, commonWheel, appWheels
    }

    static let slotRange = 2...12
    static let childRange = 1...8

    private(set) var config: WheelConfig = .default
    private(set) var isUnreadable = false
    private(set) var hotKeyError: String?
    private(set) var trackpadError: String?
    private(set) var saveError: String?
    var tab = Tab.general { didSet { fixSelection() } }
    var selectedAppProfileID: UUID?
    var selectedSlotID: UUID?

    private let store: SettingsStore
    private let registerHotKey: (HotKey) -> Bool
    private let unregisterHotKey: () -> Void
    private let enableTrackpad: (Bool) -> Bool

    init(store: SettingsStore,
         registerHotKey: @escaping (HotKey) -> Bool,
         unregisterHotKey: @escaping () -> Void,
         enableTrackpad: @escaping (Bool) -> Bool) {
        self.store = store
        self.registerHotKey = registerHotKey
        self.unregisterHotKey = unregisterHotKey
        self.enableTrackpad = enableTrackpad
        load()
    }

    // MARK: 読み書き

    /// JSON を直接編集した内容を、設定画面の保存で消さないように読み直す
    func reload() {
        let previous = config
        load()
        if config.hotKey != previous.hotKey { activateHotKey() }
        if config.opensWithTrackpad != previous.opensWithTrackpad { activateTrackpad() }
    }

    private func load() {
        do {
            let loaded = Self.withUniqueIDs(try store.read())
            // 外で書き換えられた後に取り消すと、その変更まで消えてしまう
            if Self.encoded(loaded.profiles) != Self.encoded(config.profiles) { clearHistory() }
            config = loaded
            isUnreadable = false
            updateRecording()
        } catch {
            isUnreadable = true
        }
        fixSelection()
    }

    func resetToDefault() {
        do {
            try store.resetToDefault()
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
        reload()
    }

    func openConfigFile() {
        NSWorkspace.shared.open(store.fileURL)
    }

    /// typingID が同じ編集が続く間は、文字入力や色選びとみなして1回分にまとめる
    private func edit(typingID: UUID? = nil, _ change: (inout WheelConfig) -> Void) {
        guard !isUnreadable else { return }
        let previous = config.profiles
        change(&config)
        if Self.encoded(previous) != Self.encoded(config.profiles) {
            let continues = typingID != nil && typingID == lastTyping?.id && Date().timeIntervalSince(lastTyping!.date) < 1
            if !continues { undoStack = undoStack.suffix(49) + [previous] }
            redoStack = []
            lastTyping = typingID.map { ($0, Date()) }
        }
        save()
    }

    private func save() {
        fixSelection()
        updateRecording()
        do {
            try store.save(config)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }

    // MARK: 取り消し

    // 起動キーなどは登録し直しが要るので、ホイールの中身だけを対象にする
    @ObservationIgnored private var undoStack: [[Profile]] = []
    @ObservationIgnored private var redoStack: [[Profile]] = []
    @ObservationIgnored private var lastTyping: (id: UUID, date: Date)?

    func undo() { restore(from: \.undoStack, to: \.redoStack) }
    func redo() { restore(from: \.redoStack, to: \.undoStack) }

    private func restore(from source: ReferenceWritableKeyPath<SettingsModel, [[Profile]]>,
                         to destination: ReferenceWritableKeyPath<SettingsModel, [[Profile]]>) {
        guard !isUnreadable, let profiles = self[keyPath: source].popLast() else { return NSSound.beep() }
        let previous = config.profiles
        self[keyPath: destination].append(previous)
        config.profiles = profiles
        // 見えていないホイールが変わったことに気づけるように、そのホイールを表示する
        if tab != .general, let changed = profiles.first(where: { profile in
            Self.encoded([profile]) != Self.encoded(previous.filter { $0.id == profile.id })
        }) {
            if changed.appBundleID != nil { selectedAppProfileID = changed.id }
            tab = changed.appBundleID == nil ? .commonWheel : .appWheels
        }
        lastTyping = nil
        save()
    }

    private func clearHistory() {
        undoStack = []
        redoStack = []
        lastTyping = nil
    }

    private static func encoded(_ profiles: [Profile]) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(profiles)
    }

    // MARK: 書き出しと読み込み

    func exportConfig(to url: URL) throws {
        try Data(contentsOf: store.fileURL).write(to: url, options: .atomic)
    }

    /// 起動キーなどは Mac ごとに違うので、ホイールの中身だけを置き換える
    func importProfiles(from url: URL) throws {
        let imported = Self.withUniqueIDs(try JSONDecoder().decode(WheelConfig.self, from: Data(contentsOf: url)))
        guard imported.profiles.contains(where: { $0.appBundleID == nil }),
              imported.profiles.allSatisfy({ !$0.slots.isEmpty }) else { throw CocoaError(.fileReadCorruptFile) }
        edit { $0.profiles = imported.profiles }
    }

    // 手書き JSON で id ごとコピーされると、別のスロットを編集してしまう
    private static func withUniqueIDs(_ config: WheelConfig) -> WheelConfig {
        var config = config
        var seen = Set<UUID>()
        func fix(_ slots: [Slot]) -> [Slot] {
            slots.map { slot in
                var slot = slot
                if !seen.insert(slot.id).inserted { slot.id = UUID() }
                slot.children = slot.children.map(fix)
                return slot
            }
        }
        for p in config.profiles.indices {
            if !seen.insert(config.profiles[p].id).inserted { config.profiles[p].id = UUID() }
            config.profiles[p].slots = fix(config.profiles[p].slots)
        }
        return config
    }

    // MARK: 起動キー

    func activateHotKey() {
        hotKeyError = registerHotKey(config.hotKey)
            ? nil : "\(KeyNames.describe(config.hotKey)) を登録できませんでした。別のキーを選んでください。"
    }

    func setHotKey(_ hotKey: HotKey) {
        if registerHotKey(hotKey) {
            edit { $0.hotKey = hotKey }
            hotKeyError = nil
        } else {
            activateHotKey()
            hotKeyError = "\(KeyNames.describe(hotKey)) は登録できませんでした。他のアプリが使っている可能性があります。"
        }
    }

    // 記録中に今の起動キーを押してもホイールが開かないようにする
    func setRecording(_ isRecording: Bool) {
        if isRecording { unregisterHotKey() } else { activateHotKey() }
    }

    // MARK: トラックパッド

    func activateTrackpad() {
        let succeeded = enableTrackpad(config.opensWithTrackpad)
        trackpadError = succeeded ? nil : "トラックパッドに接続できませんでした。起動キーは使えます。"
    }

    func setOpensWithTrackpad(_ isOn: Bool) {
        edit { $0.opensWithTrackpad = isOn }
        activateTrackpad()
    }

    // MARK: 見た目

    func setAppearance(_ element: WritableKeyPath<Appearance, Bool>, _ isOn: Bool) {
        edit { $0.appearance[keyPath: element] = isOn }
    }

    func setRecordsClipboard(_ isOn: Bool) {
        edit { $0.recordsClipboard = isOn }
    }

    var usesClipboardHistory: Bool {
        config.profiles.contains { $0.slots.contains { if case .clipboardHistory = $0.action { true } else { false } } }
    }

    func setRecordsActivity(_ isOn: Bool) {
        edit { $0.recordsActivity = isOn }
    }

    /// クリップボードは、履歴を使う項目がないのに覚えておかない
    private func updateRecording() {
        ClipboardHistory.shared.setRecording(config.recordsClipboard && usesClipboardHistory)
        ActivityLog.shared.isRecording = config.recordsActivity
    }

    func setDialScrollSpeed(_ speed: Double) {
        edit { $0.dialScrollSpeed = speed }
    }

    // MARK: プロファイル

    var appProfiles: [Profile] { config.profiles.filter { $0.appBundleID != nil } }

    /// 編集の対象。アプリ別ホイールのタブ以外では共通ホイール
    private var profileIndex: Int? {
        config.profiles.firstIndex { tab == .appWheels ? $0.id == selectedAppProfileID : $0.appBundleID == nil }
    }
    var selectedProfile: Profile? { profileIndex.map { config.profiles[$0] } }
    var canRemoveProfile: Bool { selectedProfile?.appBundleID != nil && config.profiles.count > 1 }

    func addProfile(bundleID: String) {
        if let existing = config.profiles.first(where: { $0.appBundleID == bundleID }) {
            selectedAppProfileID = existing.id
            fixSelection()
            return
        }
        let slot = Slot.placeholder()
        let profile = Profile(appBundleID: bundleID, slots: [
            Slot(label: "共通", symbol: "globe", action: .commonWheel), slot,
        ])
        selectedAppProfileID = profile.id
        selectedSlotID = slot.id
        edit { $0.profiles.append(profile) }
    }

    func removeProfile() {
        guard canRemoveProfile, let index = profileIndex else { return }
        edit { $0.profiles.remove(at: index) }
    }

    // MARK: アプリのショートカット

    private func profile(bundleID: String) -> Profile? { config.profiles.first { $0.appBundleID == bundleID } }
    func hasProfile(bundleID: String) -> Bool { profile(bundleID: bundleID) != nil }
    func folders(bundleID: String) -> [Slot] { profile(bundleID: bundleID)?.slots.filter { $0.children != nil } ?? [] }

    func hasShortcut(_ hotKey: HotKey, bundleID: String) -> Bool {
        let slots = profile(bundleID: bundleID)?.slots ?? []
        return (slots + slots.flatMap { $0.children ?? [] }).contains {
            if case .keystroke(let keyCode, let modifiers) = $0.action {
                return HotKey(keyCode: keyCode, modifiers: modifiers) == hotKey
            }
            return false
        }
    }

    /// 一度に追加できる個数。まだホイールがないアプリでは、最低数を満たす必要がある
    func addableCount(bundleID: String, folderID: UUID?) -> ClosedRange<Int> {
        guard let profile = profile(bundleID: bundleID) else { return Self.slotRange }
        let folder = profile.slots.first { $0.id == folderID }
        let rest = folder.map { Self.childRange.upperBound - ($0.children?.count ?? 0) }
            ?? Self.slotRange.upperBound - profile.slots.count
        return min(1, max(rest, 0))...max(rest, 0)
    }

    func addShortcuts(_ slots: [Slot], bundleID: String, folderID: UUID?) -> Bool {
        reload()
        guard !isUnreadable, addableCount(bundleID: bundleID, folderID: folderID).contains(slots.count) else { return false }
        if let index = config.profiles.firstIndex(where: { $0.appBundleID == bundleID }) {
            edit { config in
                if let folder = config.profiles[index].slots.firstIndex(where: { $0.id == folderID }) {
                    config.profiles[index].slots[folder].children?.append(contentsOf: slots)
                } else {
                    config.profiles[index].slots.append(contentsOf: slots)
                }
            }
        } else {
            edit { $0.profiles.append(Profile(appBundleID: bundleID, slots: slots)) }
        }
        return saveError == nil
    }

    func selectProfile(bundleID: String) {
        guard let profile = profile(bundleID: bundleID) else { return }
        selectedAppProfileID = profile.id
        tab = .appWheels
    }

    func fixSelection() {
        if !appProfiles.contains(where: { $0.id == selectedAppProfileID }) { selectedAppProfileID = appProfiles.first?.id }
        if selectedSlot == nil { selectedSlotID = selectedProfile?.slots.first?.id }
    }

    // MARK: スロット

    /// 一覧の1行。フォルダの中身は、フォルダの直後に続く
    struct Row: Identifiable {
        let slot: Slot
        let folderID: UUID?
        var id: UUID { slot.id }
    }

    var rows: [Row] {
        (selectedProfile?.slots ?? []).flatMap { slot in
            [Row(slot: slot, folderID: nil)] + (slot.children ?? []).map { Row(slot: $0, folderID: slot.id) }
        }
    }

    private var selectedRow: Row? { rows.first { $0.id == selectedSlotID } }
    var selectedSlot: Slot? { selectedRow?.slot }
    var isChildSelected: Bool { selectedRow?.folderID != nil }

    private func siblingCount(in folderID: UUID?) -> Int { rows.filter { $0.folderID == folderID }.count }
    private func range(in folderID: UUID?) -> ClosedRange<Int> { folderID == nil ? Self.slotRange : Self.childRange }

    func canAddSlot(to folderID: UUID?) -> Bool {
        selectedProfile != nil && siblingCount(in: folderID) < range(in: folderID).upperBound
    }

    /// 選択中の項目か、選択中の中身が入っているフォルダ。外側に開くものがなければ nil
    var openSlotID: UUID? {
        guard let row = selectedRow else { return nil }
        if let folderID = row.folderID { return folderID }
        if case .commonWheel = row.slot.action { return row.id }
        return row.slot.children == nil ? nil : row.id
    }

    func controlsFrontApp(_ profile: Profile) -> Bool {
        profile.slots.contains { slot in
            if case .commonWheel = slot.action { return commonSlots.contains(where: \.controlsFrontApp) }
            return slot.controlsFrontApp
        }
    }

    /// アプリ別ホイールから開いたときに出る、共通ホイールの項目
    var commonSlots: [Slot] { config.profiles.first { $0.appBundleID == nil }?.slots.filter(\.fitsInFolder) ?? [] }

    var canRemoveSlot: Bool {
        guard let row = selectedRow else { return false }
        return siblingCount(in: row.folderID) > range(in: row.folderID).lowerBound
    }

    /// index を省くと最後に足す
    func addSlot(to folderID: UUID?, at index: Int? = nil) {
        guard canAddSlot(to: folderID) else { return }
        let slot = Slot.placeholder()
        selectedSlotID = slot.id
        editSiblings(in: folderID) { $0.insert(slot, at: min(index ?? $0.count, $0.count)) }
    }

    func removeSlot() {
        guard canRemoveSlot, let row = selectedRow else { return }
        selectedSlotID = row.folderID
        editSiblings(in: row.folderID) { $0.removeAll { $0.id == row.id } }
    }

    /// 並べ替えは同じ階層の中だけ
    func moveSlot(_ id: UUID, to index: Int) {
        guard let row = rows.first(where: { $0.id == id }) else { return }
        let siblings = rows.filter { $0.folderID == row.folderID }
        guard siblings.indices.contains(index), siblings[index].id != id else { return }
        editSiblings(in: row.folderID) { slots in
            guard let from = slots.firstIndex(where: { $0.id == id }) else { return }
            slots.insert(slots.remove(at: from), at: index)
        }
    }

    private func editSiblings(in folderID: UUID?, _ change: (inout [Slot]) -> Void) {
        if let folderID {
            updateSlot(folderID, isTyping: false) { folder in
                var slots = folder.children ?? []
                change(&slots)
                folder.children = slots
            }
        } else if let index = profileIndex {
            edit { change(&$0.profiles[index].slots) }
        }
    }

    func updateSlot(_ id: UUID, isTyping: Bool = true, _ change: (inout Slot) -> Void) {
        func update(_ slots: inout [Slot]) -> Bool {
            for i in slots.indices {
                if slots[i].id == id {
                    change(&slots[i])
                    return true
                }
                if var children = slots[i].children, update(&children) {
                    slots[i].children = children
                    return true
                }
            }
            return false
        }
        edit(typingID: isTyping ? id : nil) { config in
            for p in config.profiles.indices where update(&config.profiles[p].slots) { return }
        }
    }
}

// MARK: - 画面

struct SettingsView: View {
    @Bindable var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            if model.isUnreadable {
                UnreadableConfigView(model: model)
            } else {
                TabView(selection: $model.tab) {
                    Tab("一般", systemImage: "gearshape", value: .general) { GeneralTab(model: model) }
                    Tab("共通ホイール", systemImage: "globe", value: .commonWheel) {
                        WheelTab(model: model, isForApps: false)
                    }
                    Tab("アプリ別ホイール", systemImage: "macwindow", value: .appWheels) {
                        WheelTab(model: model, isForApps: true)
                    }
                }
            }
            if let error = model.saveError {
                Text("保存できませんでした: \(error)")
                    .foregroundStyle(.red)
                    .padding(8)
            }
        }
        .frame(minWidth: 970, minHeight: 600)
        .onAppear { model.reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.reload()
        }
    }
}

private struct UnreadableConfigView: View {
    let model: SettingsModel

    var body: some View {
        ContentUnavailableView {
            Label("設定ファイルを読めません", systemImage: "exclamationmark.triangle")
        } description: {
            Text("config.json の書式に誤りがあります。直すか、デフォルトに戻してください。\n戻す場合も、今のファイルは別名で残ります。")
        } actions: {
            Button("設定ファイルを開く") { model.openConfigFile() }
            Button("デフォルトに戻す") { model.resetToDefault() }
        }
    }
}

private struct GeneralTab: View {
    let model: SettingsModel

    var body: some View {
        Form {
            LoginItemSection()
            Section {
                LabeledContent("起動キー") {
                    KeyRecorder(hotKey: model.config.hotKey, requiresModifier: true,
                                onRecordingChange: model.setRecording, onRecord: model.setHotKey)
                }
                if let error = model.hotKeyError {
                    Text(error).foregroundStyle(.red)
                }
            } footer: {
                Text("押している間ホイールを表示し、離すと選択中の項目を実行します。")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("3本指ダブルタップで開く", isOn: Binding(
                    get: { model.config.opensWithTrackpad },
                    set: model.setOpensWithTrackpad
                ))
                if let error = model.trackpadError {
                    Text(error).foregroundStyle(.red)
                }
            } footer: {
                Text("2回目に触れたまま滑らせて選び、指を離すと実行します。macOS のアクセシビリティ設定で「3本指のドラッグ」をオンにしておく必要があります。")
                    .foregroundStyle(.secondary)
            }
            Section("ダイヤル") {
                LabeledContent {
                    Slider(value: scrollSpeedIndex, in: 0...Double(Self.scrollSpeeds.count - 1), step: 1) {
                        EmptyView()
                    } minimumValueLabel: {
                        Text("遅い")
                    } maximumValueLabel: {
                        Text("速い")
                    }
                    .frame(width: 240)
                } label: {
                    Text("スクロールの速さ")
                    Text(scrollSpeedDetail)
                }
            }
            Section {
                Toggle("コピーした内容を記録", isOn: Binding(
                    get: { model.config.recordsClipboard }, set: model.setRecordsClipboard
                ))
                if model.usesClipboardHistory {
                    ClipboardStatus(isOn: model.config.recordsClipboard)
                    LabeledContent("\(ClipboardHistory.shared.entries.count) 件を記録中") {
                        Button("履歴を消す") { ClipboardHistory.shared.clear() }
                            .disabled(ClipboardHistory.shared.entries.isEmpty)
                    }
                }
            } header: {
                Text("クリップボードの履歴")
            } footer: {
                Text("ホイールに「クリップボードの履歴」の項目がある間だけ、コピーしたものを30件まで記録します。ファイルやフォルダは場所だけを覚えるので、移動や削除をすると貼り付けられません。記録はディスクに保存せず、オフにするかアプリを終了すると消えます。パスワード管理アプリなどが「記録しないで」と伝えた内容は記録しませんが、その印がないパスワードは残ります。")
                    .foregroundStyle(.secondary)
            }
            ActivitySection(model: model)
            Section("ホイールの見た目") {
                appearanceToggle("水面の光", "ガラスの中で淡い光がゆらぎます。", \.waterLight)
                appearanceToggle("選択時の波紋", "選ぶ項目が変わると、そこから波紋が広がります。", \.ripple)
                appearanceToggle("ゼリーの揺れ", "指の方向へ輪がたわみ、止めると揺れて戻ります。", \.jelly)
                appearanceToggle("アイコンが指についてくる", "選んだアイコンが指の側へ寄り、隣は少しよけます。", \.iconsFollowFinger)
                appearanceToggle("ダイヤルの真ん中に名前の一覧", "選んでいる項目の前後の名前も並べます。", \.dialNameList)
                appearanceToggle("ダイヤルのフォルダや文字を色分け", "10件で色が1周するので、どれだけ進んだか分かります。", \.dialFolderColors)
                appearanceToggle("ダイヤルのフォルダや文字に頭文字", "アイコンに、名前や本文の最初の文字を付けます。", \.dialFolderInitials)
            }
            PermissionSection()
            BackupSection(model: model)
        }
        .formStyle(.grouped)
    }

    private static let scrollSpeeds = [0.1, 0.2, 0.25, 1.0 / 3, 0.5, 1, 1.5, 2, 3, 4]

    private var scrollSpeedIndex: Binding<Double> {
        let speeds = Self.scrollSpeeds
        return Binding(
            get: {
                let speed = model.config.dialScrollSpeed
                return Double(speeds.indices.min { abs(speeds[$0] - speed) < abs(speeds[$1] - speed) } ?? 0)
            },
            set: { model.setDialScrollSpeed(speeds[Int($0)]) }
        )
    }

    private var scrollSpeedDetail: String {
        let speed = model.config.dialScrollSpeed
        return speed < 1 ? "マウスの\(Int((1 / speed).rounded()))段で1件進みます。" : "マウスの1段で\(speed.formatted())件進みます。"
    }

    private func appearanceToggle(_ title: String, _ detail: String, _ element: WritableKeyPath<Appearance, Bool>) -> some View {
        Toggle(isOn: Binding(get: { model.config.appearance[keyPath: element] },
                             set: { model.setAppearance(element, $0) })) {
            Text(title)
            Text(detail)
        }
    }
}

enum PrivacyPane: String {
    case accessibility = "Privacy_Accessibility"
    case filesAndFolders = "Privacy_FilesAndFolders"
    case pasteboard = "Privacy_Pasteboard"

    func open() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(rawValue)")!)
    }
}

private struct PermissionSection: View {
    private enum Access: String { case all = "すべてのアプリを許可済み", perApp = "アプリごとに許可", none = "未許可" }

    @State private var access = currentAccess

    private static var currentAccess: Access {
        AppAccess.allowsAllApps ? .all : AXIsProcessTrusted() ? .perApp : .none
    }

    var body: some View {
        Section("macOS の許可") {
            LabeledContent {
                HStack {
                    Label(access.rawValue,
                          systemImage: access == .none ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(access == .none ? .orange : .green)
                    Button("許可画面を開く") { PrivacyPane.accessibility.open() }
                }
            } label: {
                Text("アクセシビリティ")
                Text("ショートカット、メニュー項目、定型文、Chrome のウインドウ切り替えに使います。")
            }
            if access != .all {
                Text("これらを初めて使うアプリでは、macOS の確認が出ます。許可してから、もう一度選んでください。アプリごとの許可で使えるのは、そのアプリのメニューにある操作だけです。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LabeledContent {
                Button("許可画面を開く") { PrivacyPane.filesAndFolders.open() }
            } label: {
                Text("ファイルとフォルダ")
                Text("Chrome のプロファイル一覧と画像の読み取りに使います。")
            }
        }
        // 許可が変わっても通知は来ないので、表示中だけ確かめる
        .task {
            while !Task.isCancelled {
                access = Self.currentAccess
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct ActivitySection: View {
    let model: SettingsModel
    @State private var isConfirming = false

    var body: some View {
        let log = ActivityLog.shared
        Section {
            Toggle("行動を記録", isOn: Binding(
                get: { model.config.recordsActivity }, set: model.setRecordsActivity
            ))
            LabeledContent("\(log.count) 件の記録") {
                HStack {
                    Button("Finder で表示") { NSWorkspace.shared.activateFileViewerSelecting([log.fileURL]) }
                    Button("消去…") { isConfirming = true }
                }
                .disabled(log.count == 0)
            }
            if let error = log.error {
                Text("記録できませんでした: \(error)").font(.caption).foregroundStyle(.red)
            }
        } header: {
            Text("行動ログ")
        } footer: {
            Text("「次の候補」を選ぶために、ホイールの操作とアプリの切り替えを、時刻と一緒にこの Mac の中だけに残します。コピーした内容、入力した文字、ファイル名、URL、ウインドウの題名は記録しません。")
                .foregroundStyle(.secondary)
        }
        .alert("行動ログを消去しますか？", isPresented: $isConfirming) {
            Button("消去", role: .destructive) { log.clear() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("元には戻せません。「次の候補」も最初から覚え直します。")
        }
    }
}

private struct ClipboardStatus: View {
    let isOn: Bool

    var body: some View {
        if !isOn {
            Text("記録がオフです。「一般」タブでオンにできます。").font(.caption).foregroundStyle(.orange)
        } else if ClipboardHistory.shared.isBlocked {
            LabeledContent {
                Button("許可画面を開く") { PrivacyPane.pasteboard.open() }
            } label: {
                Label("クリップボードを読めません", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("システム設定で、WheelLuncher のほかのアプリからのペーストを「許可」にしてください。「確認」のままだとコピーのたびに確認が出るので、記録を止めています。")
            }
        }
    }
}

private struct BackupSection: View {
    let model: SettingsModel
    @State private var message: String?
    @State private var isError = false

    var body: some View {
        Section {
            LabeledContent("ホイールの設定") {
                HStack {
                    Button("書き出す…", action: exportConfig)
                    Button("読み込む…", action: importConfig)
                }
            }
            if let message { Text(message).foregroundStyle(isError ? .red : .secondary) }
        } header: {
            Text("バックアップ")
        } footer: {
            Text("読み込むと、今のホイールをすべて置き換えます（⌘Z で戻せます）。「一般」の設定は変わりません。書き出したファイルには定型文もそのまま入るので、人に渡すときは注意してください。")
                .foregroundStyle(.secondary)
        }
    }

    private func exportConfig() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "WheelLuncher の設定"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        report("書き出しました") { try model.exportConfig(to: url) }
    }

    private func importConfig() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.prompt = "読み込む"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        report("読み込みました") { try model.importProfiles(from: url) }
    }

    private func report(_ success: String, _ work: () throws -> Void) {
        do {
            try work()
            (message, isError) = (success, false)
        } catch is DecodingError {
            (message, isError) = ("WheelLuncher の設定ファイルではないようです。今の設定は変えていません。", true)
        } catch {
            (message, isError) = ("できませんでした: \(error.localizedDescription)", true)
        }
    }
}

private struct LoginItemSection: View {
    // システム設定からも変えられるので、保存せずに macOS の状態をそのまま映す
    @State private var status = SMAppService.mainApp.status
    @State private var error: String?

    var body: some View {
        Section {
            Toggle("ログイン時に自動で起動", isOn: Binding(
                get: { status == .enabled || status == .requiresApproval }, set: setEnabled
            ))
            if status == .requiresApproval {
                LabeledContent("システム設定での許可が必要です") {
                    Button("システム設定を開く") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        } footer: {
            if !Bundle.main.bundlePath.hasPrefix("/Applications/") {
                Text("今は開発用の場所から起動しています。「アプリケーション」フォルダに入れてから、オンにするのがおすすめです。")
                    .foregroundStyle(.secondary)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = SMAppService.mainApp.status
        }
    }

    private func setEnabled(_ isOn: Bool) {
        error = nil
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            self.error = "変更できませんでした: \(error.localizedDescription)"
        }
        status = SMAppService.mainApp.status
    }
}

private struct WheelTab: View {
    @Bindable var model: SettingsModel

    let isForApps: Bool

    var body: some View {
        if isForApps && model.appProfiles.isEmpty {
            ContentUnavailableView {
                Label("アプリ別ホイールはまだありません", systemImage: "macwindow")
            } description: {
                Text("特定のアプリを使っている間だけ、共通ホイールの代わりに出すホイールを作れます。")
            } actions: {
                Button("アプリを追加…", action: addApp)
            }
        } else {
            HStack(spacing: 0) {
                if isForApps {
                    VStack(spacing: 0) {
                        List(model.appProfiles, selection: $model.selectedAppProfileID) { profile in
                            AppLabel(bundleID: profile.appBundleID ?? "")
                        }
                        AddRemoveBar(canAdd: true, canRemove: model.canRemoveProfile,
                                     add: addApp, remove: model.removeProfile)
                    }
                    .frame(width: 180)
                    Divider()
                }
                VStack(spacing: 0) {
                    WheelHeader(bundleID: isForApps ? model.selectedProfile?.appBundleID : nil)
                    if isForApps, let profile = model.selectedProfile, let bundleID = profile.appBundleID,
                       model.controlsFrontApp(profile) {
                        AppAccessNotice(bundleID: bundleID).id(bundleID)
                    }
                    WheelEditor(model: model)
                        .id(model.selectedProfile?.id)
                        .padding(.horizontal, 8)
                    Text("＋で追加、ドラッグで並べ替え、⌘Z で取り消し")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(8)
                }
                .frame(minWidth: 400)
                Divider()
                if let slot = model.selectedSlot {
                    SlotEditor(model: model, slot: slot)
                        .id(slot.id)
                        .frame(width: 380)
                } else {
                    ContentUnavailableView("項目を選んでください", systemImage: "circle.circle")
                        .frame(width: 380)
                }
            }
            .onChange(of: model.selectedAppProfileID) { model.fixSelection() }
        }
    }

    private func addApp() {
        guard let app = PickedApp.choose() else { return }
        model.addProfile(bundleID: app.bundleID)
    }
}

/// どのホイールを編集しているかを示す
private struct WheelHeader: View {
    /// 共通ホイールなら nil
    let bundleID: String?

    private var appName: String? {
        bundleID.map { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { PickedApp.displayName($0) } ?? id
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if let bundleID {
                AppLabel(bundleID: bundleID).labelStyle(.iconOnly)
            } else {
                Image(systemName: "globe").foregroundStyle(.tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(appName.map { "\($0) のホイール" } ?? "共通ホイール").font(.headline)
                Text(appName.map { "\($0) を使っている間だけ出ます。" } ?? "アプリ別ホイールがないときに出ます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
    }
}

private struct AppAccessNotice: View {
    let bundleID: String
    @State private var isAllowed = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !isAllowed {
                Label("このアプリの操作が許可されていません", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Button("許可する…") {
                    // 一度断ると確認が出ないことがあるので、許可画面も開く
                    _ = AppAccess.isAllowed(bundleID, prompts: true)
                    PrivacyPane.accessibility.open()
                }
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.bottom, isAllowed ? 0 : 10)
        // 許可が変わっても通知は来ないので、表示中だけ確かめる
        .task {
            while !Task.isCancelled {
                isAllowed = AppAccess.isAllowed(bundleID, prompts: false)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct AddRemoveBar: View {
    let canAdd: Bool
    let canRemove: Bool
    let add: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            button("追加", systemImage: "plus", action: add).disabled(!canAdd)
            button("削除", systemImage: "minus", action: remove).disabled(!canRemove)
            Spacer()
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(4)
    }

    // 記号の線の上しか反応しないので、押せる範囲を広げる
    private func button(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .frame(width: 24, height: 24)
                .contentShape(.rect)
        }
    }
}

// MARK: - スロットの編集

private extension Slot {
    static func placeholder() -> Slot {
        Slot(label: "新しい項目", symbol: "star", action: .launchApp(bundleID: ""))
    }
}

private enum ActionType: String, CaseIterable {
    case launchApp = "アプリを起動"
    case openFile = "ファイルやフォルダを開く"
    case openURL = "URL を開く"
    case keystroke = "ショートカットキー"
    case menuItem = "メニュー項目"
    case pasteText = "定型文を貼り付け"
    case clipboardHistory = "クリップボードの履歴"
    case suggestions = "次の候補"
    case runShortcut = "ショートカット App を実行"
    case chromeProfile = "Chrome のプロファイルを開く"
    case folder = "フォルダ"
    case commonWheel = "共通ホイールを開く"

    init(_ action: ActionKind) {
        switch action {
        case .launchApp: self = .launchApp
        case .keystroke: self = .keystroke
        case .openURL: self = .openURL
        case .menuItem: self = .menuItem
        case .pasteText: self = .pasteText
        case .clipboardHistory: self = .clipboardHistory
        case .suggestions: self = .suggestions
        case .folder: self = .folder
        case .openFile: self = .openFile
        case .runShortcut: self = .runShortcut
        case .commonWheel: self = .commonWheel
        case .chromeProfile: self = .chromeProfile
        }
    }

    var initialAction: ActionKind {
        switch self {
        case .launchApp: .launchApp(bundleID: "")
        case .keystroke: .keystroke(keyCode: 8, modifiers: CGEventFlags.maskCommand.rawValue) // ⌘C
        case .openURL: .openURL("")
        case .menuItem: .menuItem(path: [])
        case .pasteText: .pasteText("")
        case .clipboardHistory: .clipboardHistory
        case .suggestions: .suggestions
        case .folder: .folder(slots: [])
        case .openFile: .openFile(path: "")
        case .runShortcut: .runShortcut(id: "", name: "")
        case .commonWheel: .commonWheel
        case .chromeProfile: .chromeProfile(directory: "", name: "", menuTitles: nil)
        }
    }
}

private struct SlotEditor: View {
    let model: SettingsModel
    let slot: Slot
    // フォルダをやめると中身が消えるので、確認するまで保留する
    @State private var pendingType: ActionType?

    private var availableTypes: [ActionType] {
        ActionType.allCases.filter {
            switch $0 {
            case .folder, .clipboardHistory, .suggestions: !model.isChildSelected
            case .commonWheel: !model.isChildSelected && model.selectedProfile?.appBundleID != nil
            default: true
            }
        }
    }

    var body: some View {
        Form {
            Section {
                Picker("動作", selection: Binding(
                    get: { ActionType(slot.action) },
                    set: { type in
                        guard type != ActionType(slot.action) else { return }
                        if slot.children?.isEmpty == false { pendingType = type } else { setType(type) }
                    }
                )) {
                    ForEach(availableTypes, id: \.self) { Text($0.rawValue) }
                }
                actionFields
            }
            Section {
                TextField("名前", text: Binding(
                    get: { slot.label },
                    set: { label in model.updateSlot(slot.id) { $0.label = label } }
                ))
                if ![.launchApp, .chromeProfile].contains(ActionType(slot.action)) {
                    SymbolField(symbol: Binding(
                        get: { slot.symbol },
                        set: { symbol in model.updateSlot(slot.id) { $0.symbol = symbol } }
                    ))
                    ColorField(color: Binding(
                        get: { slot.color },
                        set: { color in model.updateSlot(slot.id) { $0.color = color } }
                    ))
                }
            }
        }
        .formStyle(.grouped)
        .alert("フォルダの中身を削除しますか？", isPresented: Binding(
            get: { pendingType != nil }, set: { if !$0 { pendingType = nil } }
        ), presenting: pendingType) { type in
            Button("削除して変更", role: .destructive) { setType(type) }
            Button("キャンセル", role: .cancel) {}
        } message: { _ in
            Text("動作を変えると、中の \(slot.children?.count ?? 0) 個の項目が消えます。")
        }
    }

    private func setType(_ type: ActionType) {
        if type == .commonWheel {
            return model.updateSlot(slot.id, isTyping: false) {
                if $0.label == "新しい項目" { $0.label = "共通" }
                $0.symbol = "globe"
                $0.action = .commonWheel
            }
        }
        if type == .suggestions {
            return model.updateSlot(slot.id, isTyping: false) {
                if $0.label == "新しい項目" { $0.label = "候補" }
                $0.symbol = "sparkles"
                $0.action = .suggestions
            }
        }
        if type == .clipboardHistory {
            return model.updateSlot(slot.id, isTyping: false) {
                if $0.label == "新しい項目" { $0.label = "履歴" }
                $0.symbol = "clipboard"
                $0.action = .clipboardHistory
            }
        }
        guard type == .folder else {
            return model.updateSlot(slot.id, isTyping: false) { $0.action = type.initialAction }
        }
        // 元の動作を失わないように、最初の中身として残す
        let original = slot.fitsInFolder ? slot.duplicated() : .placeholder()
        model.updateSlot(slot.id, isTyping: false) {
            $0.symbol = "folder"
            $0.action = .folder(slots: [original])
        }
    }

    private func setAction(_ action: ActionKind) {
        model.updateSlot(slot.id) { $0.action = action }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.prompt = "選択"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.updateSlot(slot.id) {
            $0.label = PickedApp.displayName(url)
            // 自分で選んだアイコンは残す
            if ["star", "folder", "doc"].contains($0.symbol) { $0.symbol = url.hasDirectoryPath ? "folder" : "doc" }
            $0.action = .openFile(path: url.path)
        }
    }

    @ViewBuilder private var actionFields: some View {
        switch slot.action {
        case .launchApp(let bundleID):
            LabeledContent("アプリ") {
                HStack {
                    if bundleID.isEmpty {
                        Text("未選択").foregroundStyle(.secondary)
                    } else {
                        AppLabel(bundleID: bundleID)
                    }
                    Button("選択…") {
                        guard let app = PickedApp.choose() else { return }
                        model.updateSlot(slot.id) {
                            $0.label = app.name
                            $0.action = .launchApp(bundleID: app.bundleID)
                        }
                    }
                }
            }
        case .commonWheel:
            Text("選ぶと、共通ホイールの項目が外側に開きます。共通ホイールを変えると、ここにも反映されます。フォルダは2段までなので、共通ホイールの中のフォルダは出ません。")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .suggestions:
            Text("ホイールで輪の外まで押し出すと、これまでの使い方から選んだ候補が、理由と一緒に並びます。離すと開きます。輪の中で離したときは何もしません。候補になるのは、アプリ、ファイル、URL、Chrome のプロファイルです。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !model.config.recordsActivity {
                Text("行動の記録がオフなので、新しい使い方を覚えません。「一般」タブでオンにできます。").font(.caption).foregroundStyle(.orange)
            }
        case .clipboardHistory:
            Text("ホイールで輪の外まで押し出すと、コピーした文字、画像、ファイルなどを新しい順に回して選べます。離すと貼り付けます。輪の中で離すと、一番新しいものを貼り付けます。")
                .font(.caption)
                .foregroundStyle(.secondary)
            ClipboardStatus(isOn: model.config.recordsClipboard)
        case .openFile(let path):
            LabeledContent("場所") {
                HStack {
                    Text(path.isEmpty ? "未選択" : (path as NSString).abbreviatingWithTildeInPath)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(path)
                    Button("選択…", action: chooseFile)
                }
            }
            if Dial.isBrowsable(path) {
                Picker("ダイヤルの並び", selection: Binding(
                    get: { slot.sortsByName },
                    set: { isOn in model.updateSlot(slot.id) { $0.sortsByName = isOn } }
                )) {
                    Text("新しい順").tag(false)
                    Text("名前順").tag(true)
                }
                Text("ホイールで輪の外まで押し出すと、中のファイルを回して選べます。マウスのスクロールでも回せます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !path.isEmpty, !FileManager.default.fileExists(atPath: path) {
                Text("見つかりません。移動したか、名前が変わった可能性があります。")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        case .runShortcut(let id, let name):
            ShortcutField(id: id, name: name) { entry in
                model.updateSlot(slot.id) {
                    $0.label = entry.name
                    if $0.symbol == "star" { $0.symbol = "bolt" }
                    $0.action = .runShortcut(id: entry.id, name: entry.name)
                }
            }
        case .keystroke(let keyCode, let modifiers):
            LabeledContent("送信するキー") {
                KeyRecorder(hotKey: HotKey(keyCode: keyCode, modifiers: modifiers),
                            onRecordingChange: model.setRecording) {
                    setAction(.keystroke(keyCode: $0.keyCode, modifiers: $0.modifiers))
                }
            }
        case .openURL(let url):
            TextField("URL", text: Binding(get: { url }, set: { setAction(.openURL($0)) }),
                      prompt: Text(verbatim: "https://example.com"))
        case .menuItem(let path):
            MenuPathField(path: path) { setAction(.menuItem(path: $0)) }
        case .pasteText(let text):
            TextField("定型文", text: Binding(get: { text }, set: { setAction(.pasteText($0)) }),
                      axis: .vertical)
                .lineLimit(3...8)
        case .chromeProfile(let directory, let name, let menuTitles):
            ChromeProfileFields(directory: directory, name: name, menuTitles: menuTitles) { action, label in
                model.updateSlot(slot.id) {
                    // 自分で付けた名前は残す
                    if let label, $0.label == "新しい項目" || $0.label == name { $0.label = label }
                    $0.action = action
                }
            }
        case .folder(let slots):
            LabeledContent("中の項目") {
                HStack {
                    Text("\(slots.count) 個")
                    Button("追加") { model.addSlot(to: slot.id) }
                        .disabled(!model.canAddSlot(to: slot.id))
                }
            }
            Text("中の項目は、ホイールの外側に開いた扇で編集できます。アイコンには、中のアプリが優先して表示されます。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct ShortcutField: View {
    let id: String
    let name: String
    let onPick: (ShortcutsLibrary.Entry) -> Void

    @State private var entries: [ShortcutsLibrary.Entry] = []
    @State private var isLoading = true

    var body: some View {
        Group {
            if isLoading {
                LabeledContent("ショートカット") { ProgressView().controlSize(.small) }
            } else {
                Picker("ショートカット", selection: Binding(
                    get: { id }, set: { id in entries.first { $0.id == id }.map(onPick) }
                )) {
                    if !entries.contains(where: { $0.id == id }) {
                        Text(id.isEmpty ? "未選択" : "\(name)（見つかりません）").tag(id)
                    }
                    ForEach(entries, id: \.self) { Text($0.name).tag($0.id) }
                }
                HStack {
                    Text(entries.isEmpty ? "「ショートカット」App に、まだ何も登録されていません。" : "「ショートカット」App で作ったものを実行します。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("App を開く") { LaunchAppAction(bundleID: "com.apple.shortcuts").execute() }
                    Button("読み直す") { Task { await load() } }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        entries = await Task.detached { (try? ShortcutsLibrary.load()) ?? [] }.value
        isLoading = false
    }
}

nonisolated struct ChromeProfile: Hashable, Sendable {
    static let chromeFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Google/Chrome", isDirectory: true)

    let directory: String
    let name: String
    let menuTitles: [String]
    private let pictureFile: String?

    /// 設定ファイルにはメールアドレスなども入っているが、フォルダ名と表示名だけを取り出す
    init(directory: String, info: [String: Any]) {
        let localName = info["name"] as? String ?? directory
        let accountNames = ["gaia_given_name", "gaia_name"].compactMap { info[$0] as? String }.filter { !$0.isEmpty }
        // 名前を付けていないプロファイルは、Chrome でもアカウントの表示名だけで出る
        let usesAccountName = info["is_using_default_name"] as? Bool == true && !accountNames.isEmpty
        self.directory = directory
        pictureFile = (info["gaia_picture_file_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        name = usesAccountName ? accountNames.last! : localName
        menuTitles = accountNames.map { "\($0) (\(localName))" } + [localName] + (usesAccountName ? accountNames : [])
    }

    /// 画像が設定されていなければ nil
    func picture(in folder: URL) throws -> Data? {
        guard let pictureFile else { return nil }
        return try Data(contentsOf: folder.appendingPathComponent(directory).appendingPathComponent(pictureFile))
    }

    static func loadAll(from folder: URL = chromeFolder) throws -> [ChromeProfile] {
        let data = try Data(contentsOf: folder.appendingPathComponent("Local State"))
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profile = root["profile"] as? [String: Any],
              let cache = profile["info_cache"] as? [String: [String: Any]] else { return [] }
        return cache
            .map { ChromeProfile(directory: $0.key, info: $0.value) }
            .sorted { $0.directory.localizedStandardCompare($1.directory) == .orderedAscending }
    }
}

private struct ChromeProfileFields: View {
    let directory: String
    let name: String
    let menuTitles: [String]?
    let onChange: (_ action: ActionKind, _ label: String?) -> Void

    @State private var profiles: [ChromeProfile]?
    @State private var failure: String?
    @State private var chromeFolder = ChromeProfile.chromeFolder
    @State private var needsPicture = false

    private var folderName: String { ChromeProfileAction.folderName(directory) }

    var body: some View {
        Group {
            if let profiles, !profiles.isEmpty {
                Picker("プロファイル", selection: Binding(
                    get: { folderName },
                    set: { selected in
                        if let profile = profiles.first(where: { $0.directory == selected }) { choose(profile, label: profile.name) }
                    }
                )) {
                    if !profiles.contains(where: { $0.directory == folderName }) {
                        Text(folderName.isEmpty ? "未選択" : "\(name.isEmpty ? folderName : name)（見つかりません）").tag(folderName)
                    }
                    ForEach(profiles, id: \.self) { profile in
                        let isDuplicated = profiles.filter { $0.name == profile.name }.count > 1
                        Text(isDuplicated ? "\(profile.name)（\(profile.directory)）" : profile.name).tag(profile.directory)
                    }
                }
                if needsPicture {
                    LabeledContent("アイコン") {
                        Button("プロフィール画像を読み込む…") { chooseFolder() }
                    }
                    caption("画像を使うには、macOS の許可が必要です。ボタンを押し、「Chrome」フォルダのまま「開く」を押してください。")
                }
            } else if profiles != nil {
                LabeledContent("プロファイル") {
                    HStack {
                        Text(folderName.isEmpty ? "未選択" : name.isEmpty ? folderName : name).foregroundStyle(.secondary)
                        Button("Chrome の設定を読み込む…") { chooseFolder() }
                    }
                }
                caption("一覧を出すには、macOS の許可が必要です。ボタンを押し、「Chrome」フォルダのまま「開く」を押してください。")
                DisclosureGroup("手動で指定") {
                    TextField("フォルダ名", text: Binding(
                        get: { directory }, set: { onChange(.chromeProfile(directory: $0, name: name, menuTitles: nil), nil) }
                    ), prompt: Text("Profile 1"))
                    TextField("メニューに出る名前", text: Binding(
                        get: { name }, set: { onChange(.chromeProfile(directory: directory, name: $0, menuTitles: nil), nil) }
                    ), prompt: Text("仕事"))
                    Text("フォルダ名は、Chrome で chrome://version を開き、「プロフィール パス」を貼り付けてください。Chrome の「プロファイル」メニューに出る名前も入れると、開いているウインドウを前に出します。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                // 中身が空だと task が始まらない
                LabeledContent("プロファイル") { ProgressView().controlSize(.small) }
            }
        }
        .task { await load() }
    }

    private func caption(_ text: String) -> some View {
        Text(failure ?? text)
            .font(.caption)
            .foregroundStyle(failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func choose(_ profile: ChromeProfile, label: String?) {
        onChange(.chromeProfile(directory: profile.directory, name: profile.name, menuTitles: profile.menuTitles), label)
        updateIcon(profile)
    }

    private func updateIcon(_ profile: ChromeProfile) {
        let folder = chromeFolder
        Task {
            do {
                let data = try await Task.detached { try profile.picture(in: folder) }.value
                try ChromeProfileIcons.shared.update(directory: profile.directory, data: data)
                needsPicture = false
            } catch {
                // 控えがあれば、読み直せなくてもそのまま使える
                needsPicture = ChromeProfileIcons.shared.icon(directory: profile.directory) == nil
            }
        }
    }

    private func show(_ loaded: [ChromeProfile]) {
        profiles = loaded
        // フォルダ名だけで指定した項目に、メニューで探すための名前を補う
        guard let profile = loaded.first(where: { $0.directory == folderName }) else { return }
        if menuTitles == nil {
            choose(profile, label: nil)
        } else {
            updateIcon(profile)
        }
    }

    // macOS の許可ダイアログで待たされることがあるので、画面を止めずに読む
    private func load() async {
        show(await Task.detached { (try? ChromeProfile.loadAll()) ?? [] }.value)
    }

    /// 自分で選んだフォルダなら、macOS が中の読み取りを許可する
    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = ChromeProfile.chromeFolder
        panel.message = "「Chrome」フォルダのまま「開く」を押してください。プロファイルの一覧と画像だけを読み取ります。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let loaded = try ChromeProfile.loadAll(from: url)
            chromeFolder = url
            failure = loaded.isEmpty ? "プロファイルの一覧が見つかりませんでした。" : nil
            show(loaded)
        } catch {
            failure = "読み取れませんでした。「Chrome」フォルダを選んでください: \(error.localizedDescription)"
        }
    }
}

private struct MenuPathField: View {
    let onChange: ([String]) -> Void
    // 配列から毎回組み立てると、入力途中の空白や区切りが消える
    @State private var text: String

    init(path: [String], onChange: @escaping ([String]) -> Void) {
        self.onChange = onChange
        _text = State(initialValue: path.joined(separator: " > "))
    }

    var body: some View {
        TextField("メニュー", text: $text, prompt: Text("ファイル > 新規ウインドウ"))
            .onChange(of: text) {
                onChange(text.split(separator: ">")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty })
            }
        Text("前面アプリのメニューに表示されている名前と、完全に同じ文字で入力してください。")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

private struct ColorField: View {
    @Binding var color: String?

    private static let palette = [
        ("赤", "#D9534A"), ("オレンジ", "#E08A3C"), ("黄", "#C9A227"), ("緑", "#4F9D5D"), ("ミント", "#3FA796"),
        ("青", "#3F83D1"), ("藍", "#5560C4"), ("紫", "#8E5BC0"), ("ピンク", "#D05C93"), ("グレー", "#7A7F87"),
    ]

    var body: some View {
        LabeledContent("色") {
            // 設定画面を最小の幅にしても、端の丸が切れない間隔
            HStack(spacing: 2) {
                swatch("なし", hex: nil)
                ForEach(Self.palette, id: \.1) { swatch($0.0, hex: $0.1) }
                ColorPicker("ほかの色", selection: Binding(
                    get: { color.flatMap(TileColor.init)?.color ?? .gray },
                    set: { color = TileColor.hex($0) }
                ), supportsOpacity: false)
                .labelsHidden()
                .help("ほかの色")
            }
        }
    }

    private func swatch(_ name: String, hex: String?) -> some View {
        Button { color = hex } label: {
            ZStack {
                if let tile = hex.flatMap(TileColor.init) {
                    Circle().fill(tile.color)
                } else {
                    Circle().strokeBorder(.secondary)
                    Image(systemName: "line.diagonal").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 16, height: 16)
            .padding(3)
            .overlay { if color == hex { Circle().strokeBorder(.primary, lineWidth: 1.5) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(color == hex ? .isSelected : [])
    }
}

private struct SymbolField: View {
    @Binding var symbol: String
    @State private var isPicking = false

    private static let choices = [
        "folder", "doc", "doc.on.doc", "doc.on.clipboard", "note.text", "calendar", "envelope", "message",
        "phone", "video", "safari", "globe", "link", "magnifyingglass", "terminal", "chevron.left.forwardslash.chevron.right",
        "hammer", "wrench.and.screwdriver", "gearshape", "keyboard", "command", "macwindow", "rectangle.split.2x1", "plus",
        "xmark", "arrow.clockwise", "arrow.uturn.backward", "arrow.uturn.forward", "scissors", "pencil", "trash", "square.and.arrow.up",
        "music.note", "play", "pause", "speaker.wave.2", "photo", "camera", "paintbrush", "book",
        "star", "heart", "bookmark", "tag", "bell", "clock", "cart", "house",
    ]

    private static let emojis = [
        "📁", "📂", "📄", "📝", "📋", "📎", "📌", "📅", "✉️", "💬", "📞", "📷", "🎥", "🎵", "🎧", "🔊",
        "🌐", "🔗", "🔍", "💻", "⌨️", "🖨️", "⚙️", "🛠️", "🔒", "🔑", "🔔", "⏰", "⏱️", "💡", "🗑️", "✂️",
        "✅", "❌", "➕", "🔄", "⭐️", "❤️", "🔥", "🚀", "🏠", "🏢", "🛒", "💰", "📚", "🎨", "🎮", "☕️",
    ]

    private enum Kind: String, CaseIterable { case symbol = "記号", emoji = "絵文字" }
    @State private var kind = Kind.symbol
    @FocusState private var isFocused: Bool

    var body: some View {
        LabeledContent("アイコン") {
            HStack {
                TextField("アイコン", text: Binding(get: { symbol }, set: { symbol = $0.lastEmoji ?? $0 }),
                          prompt: Text("SF Symbols の名前か絵文字"))
                    .labelsHidden()
                    .focused($isFocused)
                Button {
                    kind = symbol.lastEmoji == nil ? .symbol : .emoji
                    isPicking = true
                } label: {
                    glyph(symbol).frame(width: 20, height: 16)
                }
                .accessibilityLabel("アイコンを選ぶ")
                .popover(isPresented: $isPicking) { picker }
            }
        }
        if symbol.lastEmoji == nil, NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil {
            Text("この名前のアイコンはありません")
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    private var picker: some View {
        VStack(spacing: 12) {
            Picker("種類", selection: $kind) {
                ForEach(Kind.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(32)), count: 8)) {
                ForEach(kind == .symbol ? Self.choices : Self.emojis, id: \.self) { name in
                    Button {
                        symbol = name
                        isPicking = false
                    } label: {
                        glyph(name).frame(width: 28, height: 28).contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .help(name)
                }
            }
            if kind == .emoji {
                Button("ほかの絵文字…", action: openSystemPanel)
            }
        }
        .padding()
    }

    @ViewBuilder private func glyph(_ name: String) -> some View {
        if let emoji = name.lastEmoji { Text(emoji).font(.title3) } else { Image(systemName: name) }
    }

    /// 絵文字パネルは入力中の欄に文字を入れるので、先にアイコン欄へ戻す
    private func openSystemPanel() {
        isPicking = false
        Task {
            // 一覧が閉じ切る前だと、欄に戻せない
            try? await Task.sleep(for: .seconds(0.3))
            isFocused = true
            try? await Task.sleep(for: .seconds(0.1))
            NSApp.orderFrontCharacterPalette(nil)
        }
    }
}

private struct PickedApp {
    let bundleID: String
    let name: String

    static func choose() -> PickedApp? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "選択"
        guard panel.runModal() == .OK, let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier else { return nil }
        return PickedApp(bundleID: bundleID, name: displayName(url))
    }

    static func displayName(_ url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

private struct AppLabel: View {
    let bundleID: String

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Label {
                Text(PickedApp.displayName(url)).lineLimit(1)
            } icon: {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 16, height: 16)
            }
        } else {
            Label(bundleID, systemImage: "questionmark.app")
        }
    }
}
