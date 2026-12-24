import AppKit

/// 行動ログの1件。中身やファイル名、項目の名前は入れない
nonisolated struct ActivityEvent: Codable, Sendable {
    struct Candidate: Codable, Sendable, Equatable {
        var key: String
        var score: Double
        var reason: String
    }

    struct Wheel: Codable, Sendable {
        enum Outcome: String, Codable { case run, cancel, nothing }

        var trigger: String?
        /// アプリ別ホイールなら true
        var isAppWheel: Bool
        var slotCount: Int
        /// 上を 0 とする時計回りの番号
        var slot: Int?
        var slotKey: String?
        var child: Int?
        var outcome: Outcome
        /// 実行した動作
        var ran: String?
        /// 開いてから離すまでと、最後に選択が変わるまでの時間
        var totalMs: Int
        var lastChangeMs: Int?
        /// 選択が変わった回数。迷いの目安
        var changes: Int
        var dial: String?
        var dialIndex: Int?
        var dialCount: Int?
        /// 直前にコピーしたものの種類
        var copied: String?
        /// 画面に出さなかったときも、出していたらどうなったかを残す
        var candidates: [Candidate]
        var showedCandidates: Bool
    }

    /// 記録の形を変えたときに見分ける番号
    var version = 1
    var time: Date
    /// 前面のアプリ。wheel が nil なら、このアプリに切り替わったことを表す
    var app: String?
    var wheel: Wheel?
}

/// 行動ログ。Mac の中だけに、1行1件の JSON で残す
@Observable
final class ActivityLog {
    static let shared = ActivityLog()
    /// 候補の計算に使う件数。多いと、ダイヤルを開くときに引っかかる
    private static let memoryLimit = 5_000

    let fileURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Wheel/activity.jsonl")
    private(set) var count = 0
    private(set) var error: String?
    var isRecording = false
    @ObservationIgnored private(set) var uses: [Suggestions.Use] = []
    @ObservationIgnored private var lastApp: String?
    /// 消去より前に始めた読み込みの結果を捨てる
    @ObservationIgnored private var generation = 0

    func load() {
        // 読み込み中に書き足した記録を二重に数えないように、今の長さまでを読む
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.size] as? Int ?? 0
        let url = fileURL, current = generation
        Task {
            let events = await Task.detached { Self.read(url, byteCount: size) }.value
            guard current == generation else { return }
            let added = uses
            uses = []
            events.suffix(Self.memoryLimit).forEach(remember)
            uses += added
            count += events.count
        }
    }

    nonisolated static func read(_ url: URL, byteCount: Int = .max) -> [ActivityEvent] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            try dateStyle.parse(decoder.singleValueContainer().decode(String.self))
        }
        return data.prefix(byteCount).split(separator: UInt8(ascii: "\n")).compactMap { try? decoder.decode(ActivityEvent.self, from: $0) }
    }

    // 時間帯の習慣を後から調べられるように、時差も残す
    nonisolated private static let dateStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current)

    func noteApp(_ app: NSRunningApplication?) {
        // 許可の確認やロック画面なども通知されるので、普通のアプリだけにする
        guard let app, app.activationPolicy == .regular, let id = app.bundleIdentifier,
              id != Bundle.main.bundleIdentifier else { return }
        noteApp(id)
    }

    func noteApp(_ bundleID: String) {
        guard bundleID != lastApp else { return }
        lastApp = bundleID
        add(ActivityEvent(time: .now, app: bundleID))
    }

    func add(_ event: ActivityEvent) {
        guard isRecording else { return }
        remember(event)
        do {
            try append(event)
            count += 1
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func append(_ event: ActivityEvent) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(Self.dateStyle))
        }
        let line = try encoder.encode(event) + Data("\n".utf8)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            guard FileManager.default.createFile(atPath: fileURL.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let file = try FileHandle(forWritingTo: fileURL)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: line)
    }

    func clear() {
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) { try FileManager.default.removeItem(at: fileURL) }
            generation += 1
            uses = []
            count = 0
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func remember(_ event: ActivityEvent) {
        let key: String
        if let wheel = event.wheel {
            // アプリの起動は、切り替わったときの記録で数える
            guard let ran = wheel.ran, !ran.hasPrefix("app:") else { return }
            key = ran
        } else {
            guard let app = event.app else { return }
            key = "app:\(app)"
            // ⌘Tab などで通り過ぎただけのアプリは、使ったとみなさない
            if let last = uses.last, last.key.hasPrefix("app:"), event.time.timeIntervalSince(last.time) < 1 { uses.removeLast() }
            if uses.last?.key == key { return }
        }
        uses.append(.init(key: key, time: event.time))
        if uses.count > Self.memoryLimit { uses.removeFirst(uses.count - Self.memoryLimit) }
    }
}
