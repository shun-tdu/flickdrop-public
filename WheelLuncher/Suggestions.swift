import AppKit
import SwiftUI

/// これまでの使い方から、次に使いそうなものを並べる
enum Suggestions {
    nonisolated struct Use: Sendable {
        let key: String
        let time: Date
    }

    private static let shownCount = 12
    private static let day = 86_400.0

    // MARK: 点数

    /// pool の順は、点数が同じときの並びになる
    static func rank(_ pool: [String], uses: [Use], front: String?, frontName: String?, now: Date = .now) -> [ActivityEvent.Candidate] {
        let isInPool = Set(pool)
        let frontKey = front.map { "app:\($0)" }
        // 直前にアプリ以外の動作を使ったときは、その続きも手がかりにする
        let previousKey = uses.last.map(\.key).flatMap { $0 == frontKey ? nil : $0 }
        // 記録の1件ずつで時差を調べると遅いので、今の時差で揃える
        let offset = Double(TimeZone.current.secondsFromGMT(for: now))
        func hourOfDay(_ date: Date) -> Double {
            ((date.timeIntervalSince1970 + offset) / 3600).truncatingRemainder(dividingBy: 24)
        }
        let hour = hourOfDay(now)
        var frequency: [String: Double] = [:], hourly: [String: Double] = [:]
        var afterFront: [String: Double] = [:], afterPrevious: [String: Double] = [:]
        var lastUsed: [String: Date] = [:]

        for (i, use) in uses.enumerated() where isInPool.contains(use.key) {
            // 習慣は変わるので、1週間で重みを半分にする
            let weight = pow(0.5, max(now.timeIntervalSince(use.time), 0) / (7 * day))
            frequency[use.key, default: 0] += weight
            let difference = abs(hourOfDay(use.time) - hour)
            if min(difference, 24 - difference) <= 1.5 { hourly[use.key, default: 0] += weight }
            lastUsed[use.key] = use.time
            guard i > 0, use.time.timeIntervalSince(uses[i - 1].time) < 3 * 3600 else { continue }
            if uses[i - 1].key == frontKey { afterFront[use.key, default: 0] += weight }
            if uses[i - 1].key == previousKey { afterPrevious[use.key, default: 0] += weight }
        }
        let recent = lastUsed.sorted { $0.value > $1.value }.map(\.key)
        let recency = Dictionary(uniqueKeysWithValues: recent.enumerated().map { ($1, 1 / Double($0 + 1)) })

        // 1を足して、記録が少ないうちは言い切らないようにする
        func share(_ counts: [String: Double]) -> (String) -> Double {
            let total = counts.values.reduce(0, +) + 1
            return { (counts[$0] ?? 0) / total }
        }
        let signals: [(weight: Double, value: (String) -> Double, reason: String)] = [
            (0.35, share(afterFront), "\(shortened(frontName ?? "このアプリ")) の後に多い"),
            (0.15, share(afterPrevious), "直前の操作の後に多い"),
            (0.2, share(frequency), "よく使う"),
            (0.1, share(hourly), "この時間に多い"),
            (0.2, { recency[$0] ?? 0 }, "最近使った"),
        ]
        return pool.enumerated().map { offset, key in
            let parts = signals.map { (value: $0.weight * $0.value(key), reason: $0.reason) }
            let best = parts.max { $0.value < $1.value }!
            let score = parts.reduce(0) { $0 + $1.value }
            return (offset, ActivityEvent.Candidate(key: key, score: (score * 10_000).rounded() / 10_000,
                                                    reason: best.value > 0 ? best.reason : "ホイールの項目"))
        }
        .sorted { ($0.1.score, $1.0) > ($1.1.score, $0.0) }
        .prefix(shownCount).map(\.1)
    }

    private static func shortened(_ name: String) -> String {
        name.count > 9 ? "\(name.prefix(8))…" : name
    }

    // MARK: 候補

    /// 内側に置いた項目のうち、やり直しやすい動作と、最近使ったアプリから選ぶ
    static func current(slots: [Slot], front: String?) -> (candidates: [ActivityEvent.Candidate], slots: [String: Slot]) {
        let uses = ActivityLog.shared.uses
        var byKey: [String: Slot] = [:]
        var pool: [String] = []
        func add(_ slot: Slot) {
            let key = slot.logKey
            guard slot.isSuggestible, byKey[key] == nil, key != front.map({ "app:\($0)" }) else { return }
            byKey[key] = slot
            pool.append(key)
        }
        slots.flatMap { $0.children ?? [$0] }.forEach(add)
        var recentApps: Set<String> = []
        for use in uses.reversed() where use.key.hasPrefix("app:") {
            guard recentApps.count < 15 else { break }
            guard recentApps.insert(use.key).inserted else { continue }
            let id = String(use.key.dropFirst(4))
            add(Slot(label: appName(id) ?? id, symbol: "app", action: .launchApp(bundleID: id)))
        }
        var candidates = rank(pool, uses: uses, front: front, frontName: front.flatMap { appName($0) })
        if let url = copiedURL(uses) {
            candidates.insert(.init(key: copiedURLKey, score: 1, reason: "さっきコピーした"), at: 0)
            byKey[copiedURLKey] = Slot(label: url.host() ?? "コピーした URL", symbol: "link", action: .openURL(url.absoluteString))
        }
        return (candidates, byKey)
    }

    static func dialItems(_ candidates: [ActivityEvent.Candidate], slots: [String: Slot]) -> [DialItem] {
        candidates.compactMap { candidate in
            guard let slot = slots[candidate.key] else { return nil }
            return DialItem(id: candidate.key, title: slot.label, detail: candidate.reason, previewURL: nil,
                            image: icon(slot), run: { slot.action.executor?.execute() })
        }
    }

    private static func icon(_ slot: Slot) -> NSImage? {
        if case .launchApp(let id) = slot.action, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        let renderer = ImageRenderer(content: SlotIcon(slot: slot, appIconSize: 26).foregroundStyle(.white))
        renderer.scale = 4
        return renderer.nsImage
    }

    private static func appName(_ bundleID: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    // MARK: 直前のコピー

    private static let copiedURLKey = "copiedURL"

    private static var copied: ClipboardHistory.Entry? {
        ClipboardHistory.shared.entries.first { $0.date.timeIntervalSinceNow > -120 }
    }

    static var copiedKind: String? {
        switch copied?.kind {
        case .text(let text): webURL(text) == nil ? "text" : "url"
        case .files: "file"
        case .image: "image"
        case .other: "other"
        case nil: nil
        }
    }

    private static func copiedURL(_ uses: [Use]) -> URL? {
        guard let copied, case .text(let text) = copied.kind, let url = webURL(text) else { return nil }
        // 一度開いたものを、いつまでも先頭に出さない
        return uses.contains { $0.key == copiedURLKey && $0.time > copied.date } ? nil : url
    }

    static func webURL(_ text: String) -> URL? {
        guard text.prefix(4001).count <= 4000 else { return nil }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text),
              ["http", "https"].contains(url.scheme?.lowercased()), url.host()?.isEmpty == false else { return nil }
        return url
    }
}

extension Slot {
    /// 行動ログで動作を見分ける名前。中身は入れず、項目の番号で表す
    var logKey: String {
        let type = switch action {
        case .launchApp(let bundleID) where !bundleID.isEmpty: "app"
        case .launchApp: "emptyApp"
        case .openURL: "url"
        case .keystroke: "key"
        case .menuItem: "menu"
        case .pasteText: "text"
        case .folder: "folder"
        case .openFile: "file"
        case .runShortcut: "shortcut"
        case .commonWheel: "common"
        case .clipboardHistory: "clipboard"
        case .suggestions: "suggestions"
        case .chromeProfile: "chrome"
        }
        if case .launchApp(let bundleID) = action, !bundleID.isEmpty { return "app:\(bundleID)" }
        return "\(type):\(id.uuidString)"
    }

    /// 推論は外れることがあるので、やり直しにくいことがある動作は候補にしない
    var isSuggestible: Bool {
        switch action {
        case .launchApp(let bundleID): NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
        case .openURL(let url): !url.isEmpty
        case .openFile(let path): !path.isEmpty
        case .chromeProfile: true
        default: false
        }
    }
}
