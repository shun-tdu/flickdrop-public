import CoreGraphics
import Foundation

/// 3本指ダブルタップの判定。2回目に触れた瞬間に began、指を全部離すと ended を返す。
struct DoubleTapRecognizer {
    enum Event { case began, ended }

    private static let fingerCount = 3
    private static let maxTapDuration = 0.25
    private static let maxTapInterval = 0.35
    // 3本の指が揃って着地するまでのずれ
    private static let maxLandingDelay = 0.15
    // トラックパッドの幅・高さを 1 とした距離
    private static let maxTapMovement = 0.04

    private struct Touch {
        let start: Double
        var maxCount = 0
        var origin: CGPoint?
        var moved = false
    }

    private var touch: Touch?
    private var lastTapEnd: Double?
    private var isHolding = false

    mutating func process(count: Int, center: CGPoint, time: Double) -> Event? {
        guard count > 0 else { return finishTouch(at: time) }

        var current = touch ?? Touch(start: time)
        defer { touch = current }
        current.maxCount = max(current.maxCount, count)
        guard count == Self.fingerCount else { return nil }

        if let origin = current.origin {
            if hypot(center.x - origin.x, center.y - origin.y) > Self.maxTapMovement { current.moved = true }
        } else {
            current.origin = center
        }

        guard !isHolding, current.maxCount == Self.fingerCount, let tapEnd = lastTapEnd,
              current.start - tapEnd < Self.maxTapInterval,
              time - current.start < Self.maxLandingDelay else { return nil }
        lastTapEnd = nil
        isHolding = true
        return .began
    }

    private mutating func finishTouch(at time: Double) -> Event? {
        guard let finished = touch else { return nil }
        touch = nil
        if isHolding {
            isHolding = false
            return .ended
        }
        let isTap = finished.maxCount == Self.fingerCount && !finished.moved
            && time - finished.start < Self.maxTapDuration
        lastTapEnd = isTap ? time : nil
        return nil
    }
}

/// 他アプリの操作中の指の本数は公開 API では取れないので、非公開の MultitouchSupport を使う
final class TrackpadMonitor {
    var onBegan: () -> Void = {}
    var onEnded: () -> Void = {}

    fileprivate static weak var active: TrackpadMonitor?
    private static let api = MultitouchAPI()

    private var devices: [AnyObject] = []
    private var recognizer = DoubleTapRecognizer()

    /// トラックパッドに接続できなければ false
    func start() -> Bool {
        stop()
        guard let api = Self.api else { return false }
        recognizer = DoubleTapRecognizer()
        Self.active = self
        for device in api.createList().takeRetainedValue() as [AnyObject] {
            let pointer = Unmanaged.passUnretained(device).toOpaque()
            api.register(pointer, contactFrameCallback)
            if api.start(pointer, 0) == 0 {
                devices.append(device)
            } else {
                api.unregister(pointer, contactFrameCallback)
            }
        }
        return !devices.isEmpty
    }

    func stop() {
        guard let api = Self.api else { return }
        for device in devices {
            let pointer = Unmanaged.passUnretained(device).toOpaque()
            api.unregister(pointer, contactFrameCallback)
            _ = api.stop(pointer)
        }
        devices = []
        Self.active = nil
    }

    fileprivate func handle(count: Int, center: CGPoint, time: Double) {
        switch recognizer.process(count: count, center: center, time: time) {
        case .began: onBegan()
        case .ended: onEnded()
        case nil: break
        }
    }
}

private typealias ContactFrameCallback = @convention(c) (
    UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32
) -> Int32

private struct MultitouchAPI {
    let createList: @convention(c) () -> Unmanaged<CFArray>
    let register: @convention(c) (UnsafeMutableRawPointer, ContactFrameCallback) -> Void
    let unregister: @convention(c) (UnsafeMutableRawPointer, ContactFrameCallback) -> Void
    let start: @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
    let stop: @convention(c) (UnsafeMutableRawPointer) -> Int32

    init?() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let library = dlopen(path, RTLD_NOW),
              let createList = dlsym(library, "MTDeviceCreateList"),
              let register = dlsym(library, "MTRegisterContactFrameCallback"),
              let unregister = dlsym(library, "MTUnregisterContactFrameCallback"),
              let start = dlsym(library, "MTDeviceStart"),
              let stop = dlsym(library, "MTDeviceStop") else { return nil }
        self.createList = unsafeBitCast(createList, to: (@convention(c) () -> Unmanaged<CFArray>).self)
        self.register = unsafeBitCast(register, to: (@convention(c) (UnsafeMutableRawPointer, ContactFrameCallback) -> Void).self)
        self.unregister = unsafeBitCast(unregister, to: (@convention(c) (UnsafeMutableRawPointer, ContactFrameCallback) -> Void).self)
        self.start = unsafeBitCast(start, to: (@convention(c) (UnsafeMutableRawPointer, Int32) -> Int32).self)
        self.stop = unsafeBitCast(stop, to: (@convention(c) (UnsafeMutableRawPointer) -> Int32).self)
    }
}

// MultitouchSupport の専用スレッドから呼ばれる。touches は 1 本 96 バイトの構造体の配列
private nonisolated func contactFrameCallback(
    _: UnsafeMutableRawPointer?, touches: UnsafeMutableRawPointer?, touchCount: Int32, time: Double, _: Int32
) -> Int32 {
    var count = 0
    var x = 0.0
    var y = 0.0
    if let touches {
        for index in 0..<Int(touchCount) {
            let touch = touches + index * 96
            // 3: 触れ始め、4: 接触中。浮いている指や離れかけの指は数えない
            guard (3...4).contains(touch.load(fromByteOffset: 20, as: Int32.self)) else { continue }
            count += 1
            x += Double(touch.load(fromByteOffset: 32, as: Float.self))
            y += Double(touch.load(fromByteOffset: 36, as: Float.self))
        }
    }
    let total = count
    let center = total > 0 ? CGPoint(x: x / Double(total), y: y / Double(total)) : .zero
    DispatchQueue.main.async {
        MainActor.assumeIsolated {
            TrackpadMonitor.active?.handle(count: total, center: center, time: time)
        }
    }
    return 0
}
