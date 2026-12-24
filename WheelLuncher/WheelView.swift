import SwiftUI

/// 縁の盛り上がり。start から end の範囲で、中央ほど大きく膨らむ
struct Bulge {
    var start = 0.0
    var end = 0.0
    var inward = 0.0
    var outward = 0.0

    func weight(at angle: Double) -> Double {
        let half = max((end - start) / 2, 0.01)
        let distance = abs(remainder(angle - (start + end) / 2, 2 * .pi))
        return distance < half ? (1 + cos(.pi * distance / half)) / 2 : 0
    }
}

/// 角の丸い扇形。角度は上を 0 とする時計回りのラジアンで、幅が 1 周以上なら輪になる
struct RingSector: Shape {
    var start: Double
    var end: Double
    var inner: Double
    var outer: Double
    var bulge = Bulge()
    var cornerRadius = 22.0

    func path(in rect: CGRect) -> Path {
        let origin = CGPoint(x: rect.midX, y: rect.midY)
        let middle = (inner + outer) / 2
        let halfThickness = max((outer - inner) / 2, 0.1)

        // 厚みの中央から縁へ向かうほど大きく動かし、角の丸みごと滑らかに膨らませる
        func bulged(_ x: Double, _ y: Double) -> CGPoint {
            let radius = hypot(x, y)
            guard radius > 0.1 else { return CGPoint(x: origin.x + x, y: origin.y + y) }
            let depth = (radius - middle) / halfThickness
            let shift = depth * (depth > 0 ? bulge.outward : bulge.inward) * bulge.weight(at: atan2(x, -y))
            let scale = max(radius + shift, 0) / radius
            return CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }
        func arc(centerAngle: Double = 0, centerRadius: Double = 0, radius: Double, from: Double, to: Double) -> [CGPoint] {
            let count = max(Int(abs(to - from) / (radius > 40 ? 0.05 : 0.25)), 2)
            return (0...count).map { i in
                let angle = from + (to - from) * Double(i) / Double(count)
                return bulged(sin(centerAngle) * centerRadius + sin(angle) * radius,
                              -cos(centerAngle) * centerRadius - cos(angle) * radius)
            }
        }

        var path = Path()
        if end - start >= 2 * .pi - 0.001 {
            path.addLines(arc(radius: outer, from: 0, to: 2 * .pi))
            path.closeSubpath()
            path.addLines(arc(radius: inner, from: 2 * .pi, to: 0))
            path.closeSubpath()
            return path
        }

        let width = max(end - start, 0.01)
        let sine = sin(min(width, .pi) / 2)
        let innerLimit = sine < 1 ? inner * sine / (1 - sine) : .infinity
        let corner = max(min(cornerRadius, (outer - inner) / 2, innerLimit), 0.1)
        let outerInset = asin(min(corner / (outer - corner), 1))
        let innerInset = asin(min(corner / (inner + corner), 1))
        path.addLines(
            arc(radius: outer, from: start + outerInset, to: end - outerInset)
            + arc(centerAngle: end - outerInset, centerRadius: outer - corner, radius: corner,
                  from: end - outerInset, to: end + .pi / 2)
            + arc(centerAngle: end - innerInset, centerRadius: inner + corner, radius: corner,
                  from: end + .pi / 2, to: end - innerInset + .pi)
            + arc(radius: inner, from: end - innerInset, to: start + innerInset)
            + arc(centerAngle: start + innerInset, centerRadius: inner + corner, radius: corner,
                  from: start + innerInset + .pi, to: start + 1.5 * .pi)
            + arc(centerAngle: start + outerInset, centerRadius: outer - corner, radius: corner,
                  from: start - .pi / 2, to: start + outerInset)
        )
        path.closeSubpath()
        return path
    }
}

/// 中央のしずくが広がって輪になる
private struct WheelRing: Shape {
    let progress: Double
    var bulge = Bulge()

    func path(in rect: CGRect) -> Path {
        RingSector(start: 0, end: 2 * .pi,
                   inner: max(WheelGeometry.holeRadius * (progress * 1.4 - 0.4), 0.1),
                   outer: 24 + (WheelGeometry.innerRingRadius - 24) * max(progress, 0),
                   bulge: bulge).path(in: rect)
    }
}

/// 輪の内側に隠れたしずくが、外へ伸びてから左右に広がる。首は輪との間に残り、細くなってちぎれる
private struct FolderFan: Shape {
    enum Part { case fan, neck }

    let part: Part
    let angle: Double
    let width: Double
    /// 輪がまだ小さいうちは、はみ出さないように一緒に縮める
    let wheelProgress: Double
    var bulge = Bulge()
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        func eased(from: Double, to: Double) -> Double {
            if progress >= 1 { return progress }
            let t = min(max((progress - from) / (to - from), 0), 1)
            return t * t * (3 - 2 * t)
        }
        func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
        let scale = min(max(wheelProgress, 0.1), 1)
        let hiddenInner = 110 * scale
        let hiddenOuter = 150 * scale

        let currentWidth: Double
        let inner: Double
        let outer: Double
        switch part {
        case .fan:
            currentWidth = mix(min(0.3, width), width, eased(from: 0.25, to: 1))
            inner = mix(hiddenInner, WheelGeometry.outerRingInnerRadius, eased(from: 0.2, to: 0.75))
            outer = mix(hiddenOuter, WheelGeometry.outerRingRadius, eased(from: 0, to: 0.7))
        case .neck:
            let isTorn = progress >= 0.96
            currentWidth = mix(0.3, 0.02, min(eased(from: 0.3, to: 0.96), 1))
            inner = hiddenInner
            outer = isTorn ? hiddenOuter : mix(hiddenOuter, WheelGeometry.outerRingInnerRadius + 12, min(eased(from: 0, to: 0.5), 1))
        }
        return RingSector(start: angle - currentWidth / 2, end: angle + currentWidth / 2,
                          inner: inner, outer: outer,
                          bulge: part == .fan ? bulge : Bulge()).path(in: rect)
    }
}

/// 値ごとに別のアニメーションを付けるための入れ物
private struct AnimatedValue<Content: View>: View, Animatable {
    var value: Double
    @ViewBuilder let content: (Double) -> Content
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View { content(value) }
}

/// 盛り上がりを target の角度へ波のように動かす。進む側の縁が先に動き、後ろの縁が遅れて追いつく
private struct BulgeFollower<Content: View>: View {
    let target: Double?
    let halfWidth: Double
    let inward: Double
    let outward: Double
    let reduceMotion: Bool
    @ViewBuilder let content: (Bulge) -> Content

    @State private var angle: Double?
    @State private var movesClockwise = true
    @State private var isAppearing = true

    var body: some View {
        let lead: Animation = reduceMotion ? .easeOut(duration: 0.1) : .spring(duration: 0.1, bounce: 0.1)
        let trail: Animation = reduceMotion ? .easeOut(duration: 0.1) : .spring(duration: 0.2, bounce: 0.25)
        let center = angle ?? target ?? 0
        AnimatedValue(value: center - halfWidth) { start in
            AnimatedValue(value: center + halfWidth) { end in
                AnimatedValue(value: target == nil ? 0 : inward) { inward in
                    AnimatedValue(value: target == nil ? 0 : outward) { outward in
                        content(Bulge(start: start, end: end, inward: inward, outward: outward))
                            // 値はここまでで補間済みなので、位置などに二重にアニメーションを掛けない
                            .transaction { $0.animation = nil }
                    }
                    .animation(trail, value: target == nil ? 0 : outward)
                }
                .animation(trail, value: target == nil ? 0 : inward)
            }
            .animation(isAppearing ? nil : (movesClockwise ? lead : trail), value: center + halfWidth)
        }
        .animation(isAppearing ? nil : (movesClockwise ? trail : lead), value: center - halfWidth)
        .onChange(of: target, initial: true) { old, new in
            guard let new else { return }
            // 何も選んでいない状態からは、動かさずその場で膨らませる
            isAppearing = old == nil || angle == nil
            let turn = remainder(new - (angle ?? new), 2 * .pi)
            movesClockwise = turn >= 0
            angle = isAppearing ? new : (angle ?? new) + turn
        }
    }
}

/// アプリ起動ならそのアプリのアイコン、フォルダなら中のアプリの縮小表示、それ以外は SF Symbols を出す
nonisolated extension String {
    var lastEmoji: String? {
        last { character in
            guard let first = character.unicodeScalars.first, first.properties.isEmoji else { return false }
            // 数字や # も isEmoji なので、単独では絵文字とみなさない
            return first.value > 0xFF || character.unicodeScalars.count > 1
        }.map(String.init)
    }
}

nonisolated struct TileColor {
    let color: Color
    let isLight: Bool

    init?(hex: String) {
        guard hex.hasPrefix("#"), hex.count == 7, let value = Int(hex.dropFirst(), radix: 16) else { return nil }
        let (red, green, blue) = (Double(value >> 16 & 255) / 255, Double(value >> 8 & 255) / 255, Double(value & 255) / 255)
        color = Color(red: red, green: green, blue: blue)
        isLight = 0.299 * red + 0.587 * green + 0.114 * blue > 0.72
    }

    static func hex(_ color: Color) -> String? {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let parts = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}

struct SlotIcon: View {
    let slot: Slot
    let appIconSize: CGFloat

    var body: some View {
        let childIcons = (slot.children ?? []).compactMap(appIcon).prefix(4)
        if let icon = appIcon(slot) {
            image(icon, size: appIconSize)
        } else if let emoji = slot.symbol.lastEmoji {
            Text(emoji)
                .font(.system(size: appIconSize * (tile == nil ? 0.8 : 0.52)))
                .fixedSize()
                .frame(width: appIconSize * 0.86, height: appIconSize * 0.86)
                .background { if let tile { RoundedRectangle(cornerRadius: appIconSize * 0.2).fill(tile.color.gradient) } }
                .frame(width: appIconSize, height: appIconSize)
        } else if !childIcons.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(appIconSize * 0.4), spacing: 1), count: 2), spacing: 1) {
                ForEach(childIcons.indices, id: \.self) { image(childIcons[$0], size: appIconSize * 0.4) }
            }
            .frame(width: appIconSize, height: appIconSize)
            .background(tile?.color ?? .primary.opacity(0.15), in: .rect(cornerRadius: appIconSize * 0.25))
        } else if let tile {
            Image(systemName: slot.symbol)
                .resizable()
                .scaledToFit()
                .fontWeight(.medium)
                .foregroundStyle(tile.isLight ? .black : .white)
                .padding(appIconSize * 0.2)
                .frame(width: appIconSize * 0.86, height: appIconSize * 0.86)
                .background(tile.color.gradient, in: .rect(cornerRadius: appIconSize * 0.2))
                // アプリのアイコンは画像の周りに余白があるので、見た目の大きさを揃える
                .frame(width: appIconSize, height: appIconSize)
        } else {
            Image(systemName: slot.symbol)
        }
    }

    private var tile: TileColor? { slot.color.flatMap(TileColor.init) }

    private func image(_ icon: NSImage, size: CGFloat) -> some View {
        Image(nsImage: icon)
            .resizable()
            .frame(width: size, height: size)
    }

    private func appIcon(_ slot: Slot) -> NSImage? {
        let bundleID: String
        switch slot.action {
        case .launchApp(let id): bundleID = id
        case .chromeProfile(let directory, _, _):
            if let icon = ChromeProfileIcons.shared.icon(directory: directory) { return icon }
            bundleID = ChromeProfileAction.bundleID
        default: return nil
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

/// シャボン玉のような干渉色の膜。縁に近いほど濃く、内側ほど薄い
private struct ThinFilm<S: Shape>: View {
    let shape: S
    let inner: Double
    let outer: Double

    private static var colors: [Color] {
        let cycle = [
            Color(red: 0.80, green: 0.96, blue: 1.0),
            Color(red: 0.87, green: 0.87, blue: 1.0),
            Color(red: 1.0, green: 0.85, blue: 0.94),
            Color(red: 1.0, green: 0.95, blue: 0.83),
        ]
        return cycle + cycle + [cycle[0]]
    }

    var body: some View {
        // 毎コマ描き直すと操作に遅れるので、動かす側は回転・拡大・不透明度だけを変えること
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let path = shape.path(in: rect)
            let colors = GraphicsContext.Shading.conicGradient(
                Gradient(colors: Self.colors), center: center)

            context.drawLayer { layer in
                layer.fill(path, with: colors)
                layer.blendMode = .destinationIn
                layer.fill(Path(rect), with: .radialGradient(Gradient(stops: [
                    // 縁は盛り上がって動くので、膜の端が線に見えないように消しておく
                    .init(color: .clear, location: 0),
                    .init(color: .black.opacity(0.07), location: 0.08),
                    .init(color: .black.opacity(0.015), location: 0.3),
                    .init(color: .black.opacity(0.015), location: 0.65),
                    .init(color: .black.opacity(0.08), location: 0.92),
                    .init(color: .clear, location: 1),
                ]), center: center, startRadius: inner, endRadius: outer))
            }
        }
    }
}

struct WheelView: View {
    var model: WheelModel

    private enum Layer { case glass, rim, pool }

    @State private var filmPhase = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // ブルコッタの主役の青 #518793
    private let accent = Color(red: 81 / 255, green: 135 / 255, blue: 147 / 255)
    // 膜の薄さを損なわない範囲で、白い文字が読めるように少しだけ暗くする
    private let glass = Glass.clear.tint(.black.opacity(0.06))

    private let ringLabelRadius = 109.0
    private let fanLabelRadius = (WheelGeometry.outerRingInnerRadius + WheelGeometry.outerRingRadius) / 2

    var body: some View {
        ZStack {
            AnimatedValue(value: model.isPresented ? 1 : 0) { wheelProgress in
                // 輪と扇は同じコンテナに入れ、近づくと溶け合い、離れるとちぎれるようにする
                GlassEffectContainer(spacing: 14) {
                    ZStack { liquid(.glass, wheelProgress: wheelProgress) }
                }
                ZStack { liquid(.pool, wheelProgress: wheelProgress) }
                ZStack { liquid(.rim, wheelProgress: wheelProgress) }
            }
            .animation(motion(.spring(duration: 0.15, bounce: 0.15)), value: model.isPresented)
            film
            labels
            if let slot = model.selectedSlot { center(slot) }
        }
        .frame(width: WheelGeometry.panelSize, height: WheelGeometry.panelSize)
        .onChange(of: model.selectedIndex) { old, new in
            guard let old, let new else { return }
            filmPhase += remainder(model.slotAngle(new) - model.slotAngle(old), 2 * .pi) * 0.5
        }
    }

    private var folderIndices: [Int] {
        model.slots.indices.filter { model.slots[$0].children?.isEmpty == false }
    }

    private var fanAnimation: Animation { motion(.spring(duration: 0.24, bounce: 0.18)) }

    private func motion(_ animation: Animation) -> Animation {
        reduceMotion ? .easeOut(duration: 0.1) : animation
    }

    // MARK: 液体

    @ViewBuilder private func liquid(_ layer: Layer, wheelProgress: Double) -> some View {
        // フォルダを開いている間は扇が膨らみの代わりになる。外へ膨らませると扇とくっついて離れない
        BulgeFollower(target: model.selectedIndex.map(model.slotAngle),
                      halfWidth: min(1.6 * .pi / Double(model.slots.count), 0.6),
                      inward: 8, outward: model.openChildren.isEmpty ? 12 : 0, reduceMotion: reduceMotion) { bulge in
            switch layer {
            case .glass:
                Color.clear.glassEffect(glass, in: WheelRing(progress: wheelProgress, bulge: bulge))
            case .rim:
                rim(WheelRing(progress: wheelProgress, bulge: bulge)).opacity(min(max(wheelProgress, 0), 1))
            case .pool:
                pool(at: bulge, radius: ringLabelRadius, size: 55)
            }
        }
        ForEach(folderIndices, id: \.self) { i in
            let isOpen = model.selectedIndex == i
            let count = model.slots[i].children?.count ?? 0
            BulgeFollower(target: isOpen ? model.selectedChildIndex.map {
                              WheelGeometry.childAngle(index: $0, count: count, folderAngle: model.slotAngle(i))
                          } : nil,
                          halfWidth: WheelGeometry.childStep(count: count) * 0.95,
                          inward: 0, outward: 11, reduceMotion: reduceMotion) { bulge in
                let shape = FolderFan(part: .fan, angle: model.slotAngle(i),
                                      width: WheelGeometry.childStep(count: count) * Double(count),
                                      wheelProgress: wheelProgress, bulge: bulge, progress: isOpen ? 1 : 0)
                switch layer {
                case .glass:
                    Color.clear.glassEffect(glass, in: shape).animation(fanAnimation, value: isOpen)
                case .rim:
                    rim(shape)
                        .animation(fanAnimation, value: isOpen)
                        // 閉じた扇は輪の内側に隠れているので、縁だけが見えないようにする
                        .opacity(isOpen ? 1 : 0)
                        .animation(isOpen ? .easeOut(duration: 0.08).delay(0.08) : .easeOut(duration: 0.04), value: isOpen)
                case .pool:
                    pool(at: bulge, radius: fanLabelRadius, size: 46)
                        .opacity(isOpen ? 1 : 0)
                        .animation(.easeOut(duration: 0.04), value: isOpen)
                }
            }
            if layer == .glass {
                Color.clear
                    .glassEffect(glass, in: FolderFan(part: .neck, angle: model.slotAngle(i), width: 0.3,
                                                      wheelProgress: wheelProgress, progress: isOpen ? 1 : 0))
                    .animation(fanAnimation, value: isOpen)
            }
        }
    }

    private func rim(_ shape: some Shape) -> some View {
        shape.stroke(.white.opacity(0.5), lineWidth: 0.7)
    }

    /// 膨らんだ所に溜まる色。輪郭が出ないように、縁の手前で消える大きさにする
    private func pool(at bulge: Bulge, radius: Double, size: Double) -> some View {
        let angle = (bulge.start + bulge.end) / 2
        return Circle()
            .fill(RadialGradient(colors: [accent.opacity(0.75), accent.opacity(0.45), .clear],
                                 center: .center, startRadius: 0, endRadius: size))
            .frame(width: size * 2, height: size * 2)
            .opacity(min(max(max(bulge.inward, bulge.outward) / 8, 0), 1))
            .offset(x: sin(angle) * radius, y: -cos(angle) * radius)
    }

    private var film: some View {
        ZStack {
            ThinFilm(shape: WheelRing(progress: 1), inner: WheelGeometry.holeRadius, outer: WheelGeometry.innerRingRadius)
                .rotationEffect(.radians(filmPhase))
                .animation(motion(.easeOut(duration: 0.12)), value: filmPhase)
                .scaleEffect(model.isPresented ? 1 : 0.15)
                .opacity(model.isPresented ? 1 : 0)
                .animation(motion(.spring(duration: 0.15, bounce: 0.15)), value: model.isPresented)
            ForEach(folderIndices, id: \.self) { i in
                let isOpen = model.selectedIndex == i
                let count = model.slots[i].children?.count ?? 0
                ThinFilm(shape: FolderFan(part: .fan, angle: model.slotAngle(i),
                                          width: WheelGeometry.childStep(count: count) * Double(count),
                                          wheelProgress: 1, progress: 1),
                         inner: WheelGeometry.outerRingInnerRadius, outer: WheelGeometry.outerRingRadius)
                    // 扇が開き切る前は形が合わないので、遅らせて出し、閉じるときは先に消す
                    .opacity(isOpen ? 1 : 0)
                    .animation(isOpen ? .easeOut(duration: 0.08).delay(0.06) : .easeOut(duration: 0.04), value: isOpen)
            }
        }
    }

    // MARK: 文字とアイコン

    private var labels: some View {
        ZStack {
            ForEach(model.slots.indices, id: \.self) { i in
                label(model.slots[i], angle: model.slotAngle(i), radius: ringLabelRadius,
                      isSelected: model.selectedIndex == i && model.selectedChildIndex == nil,
                      isDimmed: model.selectedIndex != nil && model.selectedIndex != i)
            }
            .opacity(model.isPresented ? 1 : 0)
            .animation(motion(.easeOut(duration: 0.08)), value: model.isPresented)

            ForEach(folderIndices, id: \.self) { i in
                let children = model.slots[i].children ?? []
                let isOpen = model.selectedIndex == i
                ForEach(children.indices, id: \.self) { k in
                    label(children[k],
                          angle: isOpen ? WheelGeometry.childAngle(index: k, count: children.count,
                                                                   folderAngle: model.slotAngle(i)) : model.slotAngle(i),
                          radius: isOpen ? fanLabelRadius : 150,
                          isSelected: isOpen && model.selectedChildIndex == k,
                          isDimmed: isOpen && model.selectedChildIndex != nil && model.selectedChildIndex != k)
                }
                .animation(fanAnimation, value: isOpen)
                .opacity(isOpen ? 1 : 0)
                // 閉じるときは先に消し、輪の縁に残って見えないようにする
                .animation(isOpen ? motion(.easeOut(duration: 0.12)) : .easeOut(duration: 0.06), value: isOpen)
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.65), radius: 2.5, y: 1)
    }

    /// 選択中のアイコンと名前。操作に遅れて見えないように、切り替えには動きを付けない
    private func center(_ slot: Slot) -> some View {
        VStack(spacing: 3) {
            SlotIcon(slot: slot, appIconSize: 40)
                .font(.system(size: 28))
                .frame(height: 40)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 2.5, y: 1)
            Text(slot.label)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .glassEffect(.regular, in: .capsule)
        }
        // 内側へ膨らんだ輪の縁に重ならない幅
        .frame(width: 74)
    }

    private func label(_ slot: Slot, angle: Double, radius: Double, isSelected: Bool, isDimmed: Bool) -> some View {
        VStack(spacing: 2) {
            SlotIcon(slot: slot, appIconSize: 28)
                .font(.title2)
            Text(slot.label)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
        }
        .frame(width: 72)
        .scaleEffect(isSelected ? 1.2 : 1)
        .opacity(isDimmed ? 0.78 : 1)
        .animation(motion(.spring(duration: 0.14, bounce: 0.25)), value: isSelected)
        .animation(.easeOut(duration: 0.08), value: isDimmed)
        .offset(x: sin(angle) * radius, y: -cos(angle) * radius)
    }
}
