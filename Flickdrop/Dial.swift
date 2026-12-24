import AppKit
import QuickLookThumbnailing

struct DialItem: Identifiable {
    let id: String
    let title: String
    var detail: String
    /// プレビューに使うファイル。中身が手元にないときは nil
    var previewURL: URL?
    /// 絵では見分けられないものに使う、色と頭文字を付ける台紙の記号
    var symbol: String?
    /// 真ん中に出す本文
    var text: String?
    var image: NSImage?
    var run: () -> Void
}

/// 指を回して一覧から1件を選ぶ。角度だけを見るので、小さな円でも回せる
@Observable
final class Dial {
    static let step = 15 * Double.pi / 180
    private static let margin = 0.15

    private(set) var items: [DialItem] = []
    private(set) var message: String? = "読み込み中…"
    private(set) var index = 0
    /// 整数のとき、その番号の項目がちょうど指の下にある
    private(set) var position = 0.0
    private(set) var images: [String: NSImage] = [:]

    /// スクロールでは一度に進むので、position を滑らかに追いつかせる
    @ObservationIgnored private var target = 0.0
    @ObservationIgnored private var restsOnItem = false
    @ObservationIgnored private var angle: Double
    @ObservationIgnored private var lastTurn: TimeInterval
    @ObservationIgnored private var speed = 0.0
    @ObservationIgnored private var changedAt: TimeInterval
    @ObservationIgnored private var heldIndex = 0
    @ObservationIgnored private var hasTurned = false
    @ObservationIgnored private let openedAt: TimeInterval

    init(angle: Double, at time: TimeInterval) {
        self.angle = angle
        lastTurn = time
        changedAt = time
        openedAt = time
    }

    var selected: DialItem? { items.indices.contains(index) ? items[index] : nil }

    func show(_ items: [DialItem], emptyMessage: String) {
        self.items = items
        message = items.isEmpty ? emptyMessage : nil
        loadImages()
    }

    func turn(to newAngle: Double, at time: TimeInterval) {
        let delta = remainder(newAngle - angle, 2 * .pi)
        guard delta != 0 else { return }
        angle = newAngle
        speed = 0.7 * speed + 0.3 * abs(delta) / max(time - lastTurn, 1.0 / 240)
        lastTurn = time
        guard !items.isEmpty else { return }

        // ゆっくりなら指の下を1件ずつ、速く回すと流す。件数が多いほど大きく加速する
        let gain = 1 + max(2, Double(items.count) / 25 - 1) * min(max((speed - 5) / 7, 0), 1)
        restsOnItem = false
        let previous = target
        target = clamped(target + delta / Self.step * gain)
        position = clamped(position + target - previous)
        guard abs(target - Double(index)) > 0.5 + Self.margin else { return }
        if time - changedAt >= 0.12 { heldIndex = index }
        index = Int(target.rounded())
        changedAt = time
        hasTurned = true
        loadImages()
    }

    /// 正の値で後ろの項目へ進む。段のあるマウスでは、必ず項目の上で止める
    func scroll(by amount: Double, isStepped: Bool) {
        guard !items.isEmpty, amount != 0 else { return }
        hasTurned = true
        let current = Double(index)
        // 逆へ回したら、溜めていた端数を捨ててすぐ戻れるようにする
        if isStepped, !restsOnItem || (target - current) * amount < 0 { target = current }
        restsOnItem = isStepped
        target = clamped(target + amount)
        let difference = target - current
        // 段のあるマウスでは、設定した段数が溜まってから進める。0.1 を 10 回足しても 1 に届かないので少し緩める
        let next = isStepped ? index + Int((difference * 1.0001).rounded(.towardZero))
            : abs(difference) > 0.5 + Self.margin ? Int(target.rounded()) : index
        guard next != index else { return }
        index = next
        heldIndex = index
        loadImages()
    }

    func advance() {
        let goal = restsOnItem ? Double(index) : target
        guard position != goal else { return }
        position = abs(goal - position) < 0.005 ? goal : position + (goal - position) * 0.35
    }

    private func clamped(_ value: Double) -> Double {
        min(max(value, 0), Double(items.count - 1))
    }

    /// 離す瞬間の指のずれで隣に変わったときは、直前まで止まっていた項目に戻す
    func settle(at time: TimeInterval) {
        guard time - changedAt < 0.08, abs(index - heldIndex) == 1 else { return }
        index = heldIndex
        target = Double(index)
        position = target
    }

    /// 勢いで外へ行き過ぎただけなら、選んだとはみなさない
    func isIntentional(at time: TimeInterval) -> Bool {
        hasTurned || time - openedAt > 0.25
    }

    private func loadImages() {
        for k in max(index - 9, 0)..<min(index + 10, items.count) {
            let item = items[k]
            guard images[item.id] == nil else { continue }
            if let url = item.previewURL, let thumbnail = Thumbnails.cached(url) {
                images[item.id] = thumbnail
                continue
            }
            images[item.id] = item.image ?? NSWorkspace.shared.icon(forFile: item.id)
            guard let url = item.previewURL else { continue }
            Task { [weak self] in
                guard let thumbnail = await Thumbnails.load(url) else { return }
                self?.images[item.id] = thumbnail
            }
        }
    }
}

/// Finder と同じ、ファイルの中身の縮小表示。開くたびに作り直さないように使い回す
enum Thumbnails {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 500
        return cache
    }()

    // 上書き保存されたら作り直せるように、更新日時も含める
    private static func key(_ url: URL) -> NSString {
        let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        return "\(url.path)\n\(date?.timeIntervalSince1970 ?? 0)" as NSString
    }

    static func cached(_ url: URL) -> NSImage? { cache.object(forKey: key(url)) }

    @discardableResult static func load(_ url: URL) async -> NSImage? {
        if let thumbnail = cached(url) { return thumbnail }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 110, height: 110), scale: 2,
                                                   representationTypes: .thumbnail)
        guard let thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage else { return nil }
        cache.setObject(thumbnail, forKey: key(url))
        return thumbnail
    }
}

extension Dial {
    nonisolated private struct Entry: Sendable {
        let url: URL
        let date: Date
        let isLocal: Bool
        let isFolder: Bool
    }

    static func elapsed(since date: Date) -> String {
        guard date.timeIntervalSinceNow < -5 else { return "たった今" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        return formatter.localizedString(for: date, relativeTo: .now)
    }

    /// iCloud 上にしかないファイルは、プレビューのためだけにダウンロードさせない
    static func isDownloaded(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus != .notDownloaded
    }

    static func isBrowsable(_ path: String) -> Bool {
        // 空のパスは作業中のフォルダとして扱われてしまう
        guard !path.isEmpty else { return false }
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }

    func load(folder path: String, sortsByName: Bool) {
        Task {
            // macOS の許可の確認が出ている間は戻ってこないので、画面を止めないように裏で読む
            let entries = await Task.detached { try? Self.entries(in: path, sortsByName: sortsByName) }.value
            show((entries ?? []).map { entry in
                DialItem(id: entry.url.path, title: entry.url.lastPathComponent,
                         detail: Self.elapsed(since: entry.date),
                         previewURL: entry.isLocal && !entry.isFolder ? entry.url : nil,
                         symbol: entry.isFolder ? "folder.fill" : nil,
                         run: { OpenFileAction(path: entry.url.path).execute() })
            }, emptyMessage: entries == nil ? "読めませんでした" : "空のフォルダ")
        }
    }

    nonisolated private static func entries(in path: String, sortsByName: Bool) throws -> [Entry] {
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey,
                                        .isDirectoryKey, .isPackageKey]
        let urls = try FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: path), includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        let entries = urls.map { url in
            let values = try? url.resourceValues(forKeys: keys)
            let dates = [values?.addedToDirectoryDate, values?.contentModificationDate].compactMap { $0 }
            return Entry(url: url, date: dates.max() ?? .distantPast,
                         isLocal: values?.ubiquitousItemDownloadingStatus != .notDownloaded,
                         isFolder: values?.isDirectory == true && values?.isPackage != true)
        }
        guard sortsByName else { return Array(entries.sorted { $0.date > $1.date }.prefix(50)) }
        return Array(entries.sorted {
            $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }.prefix(200))
    }
}
