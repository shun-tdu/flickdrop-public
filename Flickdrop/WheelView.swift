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

/// 輪郭のゆるやかな歪み。phase を動かすと、波が縁を伝う
struct Wobble {
    var amplitude = 0.0
    var phase = 0.0

    func shift(at angle: Double, isOuter: Bool) -> Double {
        guard amplitude > 0 else { return 0 }
        let angle = isOuter ? angle : angle + 1.3
        let wave = amplitude * (0.62 * sin(2 * angle + phase) + 0.38 * sin(3 * angle - 1.4 * phase + 1.1))
        // 外へはみ出すと、フォルダの扇とくっついて離れない
        return isOuter ? wave - amplitude : wave
    }
}

/// 角の丸い扇形。角度は上を 0 とする時計回りのラジアンで、幅が 1 周以上なら輪になる
struct RingSector: Shape {
    var start: Double
    var end: Double
    var inner: Double
    var outer: Double
    var bulge = Bulge()
    var wobble = Wobble()
    /// 輪全体がたわむ向きと大きさ
    var lean = CGSize.zero
    var offset = CGSize.zero
    var cornerRadius = 22.0

    private func leanShift(at angle: Double) -> Double {
        let size = hypot(lean.width, lean.height)
        guard size > 0.01 else { return 0 }
        let difference = angle - atan2(lean.width, -lean.height)
        return size * (cos(difference) + 0.45 * cos(2 * difference))
    }

    func path(in rect: CGRect) -> Path {
        let origin = CGPoint(x: rect.midX + offset.width, y: rect.midY + offset.height)
        let middle = (inner + outer) / 2
        let halfThickness = max((outer - inner) / 2, 0.1)

        // 厚みの中央から縁へ向かうほど大きく動かし、角の丸みごと滑らかに膨らませる
        func bulged(_ x: Double, _ y: Double) -> CGPoint {
            let radius = hypot(x, y)
            guard radius > 0.1 else { return CGPoint(x: origin.x + x, y: origin.y + y) }
            let depth = (radius - middle) / halfThickness
            let angle = atan2(x, -y)
            let shift = depth * (depth > 0 ? bulge.outward : bulge.inward) * bulge.weight(at: angle)
                + abs(depth) * wobble.shift(at: angle, isOuter: depth > 0)
                + abs(depth) * leanShift(at: angle)
            let scale = max(radius + shift, 0) / radius
            return CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }
        func arc(centerAngle: Double = 0, centerRadius: Double = 0, radius: Double, from: Double, to: Double) -> [CGPoint] {
            let count = max(Int(abs(to - from) / (radius > 45 ? 0.04 : 0.2)), 2)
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

/// 中央のしずくが広がって輪になる。閉じるときは、選んだ項目の位置へ縮む
private struct WheelRing: Shape {
    let progress: Double
    var hole = WheelGeometry.holeRadius
    var phase = 0.0
    var amplitude = 2.4
    var lean = CGSize.zero
    var bulge = Bulge()
    /// 閉じるときに縮む先。開くときは nil
    var sink: CGSize?

    func bulged(_ bulge: Bulge) -> WheelRing {
        var ring = self
        ring.bulge = bulge
        return ring
    }

    func path(in rect: CGRect) -> Path {
        let shown = min(max(progress, 0), 1)
        let droplet = sink == nil ? 24.0 : 5.0
        var bulge = bulge
        bulge.inward *= shown
        bulge.outward *= shown
        return RingSector(start: 0, end: 2 * .pi,
                          inner: max(hole * (progress * 1.4 - 0.4), 0.1),
                          outer: droplet + (WheelGeometry.innerRingRadius - droplet) * max(progress, 0),
                          bulge: bulge,
                          wobble: Wobble(amplitude: amplitude * shown + 14 * shown * (1 - shown), phase: phase + 3 * (1 - shown)),
                          lean: lean * shown,
                          offset: (sink ?? .zero) * (1 - shown)).path(in: rect)
    }
}

private func * (size: CGSize, scale: Double) -> CGSize {
    CGSize(width: size.width * scale, height: size.height * scale)
}

/// 輪の内側に隠れたしずくが、外へ伸びてから左右に広がる。首は輪との間に残り、細くなってちぎれる
private struct FolderFan: Shape {
    enum Part { case fan, neck }

    let part: Part
    let angle: Double
    let count: Int
    /// 輪がまだ小さいうちは、はみ出さないように一緒に縮める
    let wheelProgress: Double
    var bulge = Bulge()
    var sink: CGSize?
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
        let step = WheelGeometry.childStep(count: count)
        let halfThickness = (WheelGeometry.outerRingRadius - WheelGeometry.outerRingInnerRadius) / 2
        let radius = (WheelGeometry.outerRingRadius + WheelGeometry.outerRingInnerRadius) / 2
        let width = step * Double(count)

        // 閉じるときは輪へ戻さず、その場で縮む先へ集まる
        if let sink {
            let remaining = part == .fan ? min(max(progress, 0), 1) : 0
            let target = hypot(sink.width, sink.height)
            let turn = target > 1 ? remainder(atan2(sink.width, -sink.height) - angle, 2 * .pi) : 0
            let half = mix(0.1, halfThickness, remaining)
            let middle = mix(max(target, 1), radius, remaining)
            let spread = max(width * remaining, 2 * half / middle)
            let center = mix(angle + turn, angle, remaining)
            return RingSector(start: center - spread / 2, end: center + spread / 2,
                              inner: max(middle - half, 0.1), outer: middle + half,
                              cornerRadius: mix(half, 22, remaining)).path(in: rect)
        }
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
                    .init(color: .black.opacity(0.07), location: 0.1),
                    .init(color: .black.opacity(0.015), location: 0.3),
                    .init(color: .black.opacity(0.015), location: 0.65),
                    .init(color: .black.opacity(0.08), location: 0.9),
                ]), center: center, startRadius: inner, endRadius: outer))
            }
        }
    }
}

/// アイコンを液体に浮かべる。選んだものは指の側へ寄り、隣は押されてよける
private struct Floating: ViewModifier {
    let model: WheelModel
    let angle: Double
    let radius: Double
    let step: Double
    let isSelected: Bool
    let isActive: Bool
    let animation: Animation

    func body(content: Content) -> some View {
        let offset = offset
        content.offset(offset).animation(animation, value: offset)
    }

    private var offset: CGSize {
        guard isActive, let pointer = model.pointer else { return .zero }
        let difference = remainder(pointer.angle - angle, 2 * .pi)
        let along: Double
        var outward = 0.0
        if isSelected {
            along = min(max(difference * radius * 0.25, -7), 7)
            outward = min(max((pointer.distance - radius) * 0.12, -4), 6)
        } else {
            along = (difference > 0 ? -1 : 1) * 5 * exp(1 - max(abs(difference) / step, 1))
        }
        return CGSize(width: cos(angle) * along + sin(angle) * outward, height: sin(angle) * along - cos(angle) * outward)
    }
}

/// 水底に映る光の網。継ぎ目なく並べられる1枚を作り、2枚を重ねて動かす
private enum Caustics {
    static let tile = Task.detached(priority: .utility) { render(size: 256) }

    nonisolated private static func render(size: Int) -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let px = Double(x) / Double(size) * 2 * .pi - 250, py = Double(y) / Double(size) * 2 * .pi - 250
                var ix = px, iy = py, sum = 1.0
                for n in 1...5 {
                    let t = 4.7 * (1 - 3.5 / Double(n))
                    (ix, iy) = (px + cos(t - ix) + sin(t + iy), py + sin(t - iy) + cos(t + ix))
                    sum += 1 / hypot(px / (sin(ix + t) / 0.005), py / (cos(iy + t) / 0.005))
                }
                let light = min(pow(abs(1.17 - pow(sum / 5, 1.4)), 3.5), 1)
                let value = UInt8(light * 255)
                for channel in 0..<4 { pixels[(y * size + x) * 4 + channel] = value }
            }
        }
        return CGContext(data: &pixels, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                         space: CGColorSpaceCreateDeviceRGB(),
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
    }
}

/// ガラスの中でゆらぐ光と、選択が移ったときの波紋。光は指の近くほど明るい
private struct WaterLight: View {
    let model: WheelModel
    let isStill: Bool

    @State private var tile: CGImage?
    @State private var isDrifting = false

    var body: some View {
        ZStack {
            if model.appearance.waterLight, let tile {
                net(tile, turn: isDrifting ? 2 * .pi : 0, duration: 100)
                    .mask { net(tile, turn: isDrifting ? 1 - 2 * .pi : 1, duration: 140) }
                    .mask { LightSpot(model: model) }
            }
            if model.appearance.ripple, !isStill, let index = model.selectedIndex {
                Ripple().id(model.selectedSlot?.id)
                    .offset(ripplePosition(index))
            }
        }
        .frame(width: WheelGeometry.panelSize, height: WheelGeometry.panelSize)
        .allowsHitTesting(false)
        .task {
            tile = await Caustics.tile.value
            isDrifting = !isStill
        }
    }

    private func net(_ tile: CGImage, turn: Double, duration: Double) -> some View {
        Rectangle()
            .fill(ImagePaint(image: Image(decorative: tile, scale: 2.4)))
            .frame(width: 800, height: 800)
            .rotationEffect(.radians(turn))
            .animation(isDrifting ? .linear(duration: duration).repeatForever(autoreverses: false) : nil, value: isDrifting)
    }

    private func ripplePosition(_ index: Int) -> CGSize {
        var angle = model.slotAngle(index)
        var radius = 109.0
        if let child = model.selectedChildIndex {
            angle = WheelGeometry.childAngle(index: child, count: model.openChildren.count, folderAngle: angle)
            radius = (WheelGeometry.outerRingInnerRadius + WheelGeometry.outerRingRadius) / 2
        }
        return CGSize(width: sin(angle) * radius, height: -cos(angle) * radius)
    }

}

private struct LightSpot: View {
    let model: WheelModel

    var body: some View {
        let position = position
        ZStack {
            Color.black.opacity(0.16)
            Circle()
                .fill(RadialGradient(colors: [.black.opacity(0.4), .clear], center: .center, startRadius: 0, endRadius: 100))
                .frame(width: 200, height: 200)
                .opacity(position == nil ? 0 : 1)
                .offset(position ?? .zero)
                .animation(.easeOut(duration: 0.25), value: position)
        }
    }

    private var position: CGSize? {
        model.pointer.map {
            let distance = min($0.distance, WheelGeometry.outerRingRadius)
            return CGSize(width: sin($0.angle) * distance, height: -cos($0.angle) * distance)
        }
    }
}

private struct Ripple: View {
    @State private var isSpread = false

    var body: some View {
        Circle()
            .stroke(.white.opacity(0.16), lineWidth: 7)
            .blur(radius: 4)
            .frame(width: 150, height: 150)
            .scaleEffect(isSpread ? 1 : 0.2)
            .opacity(isSpread ? 0 : 1)
            .onAppear { withAnimation(.easeOut(duration: 0.6)) { isSpread = true } }
    }
}

/// フォルダや文字は見た目がどれも同じなので、色と頭文字で見分けられるようにする
private struct DialIcon: View {
    let item: DialItem
    let index: Int
    let image: NSImage
    let size: Double
    let appearance: Appearance

    var body: some View {
        if let symbol = item.symbol, appearance.dialFolderColors || appearance.dialFolderInitials {
            Image(systemName: symbol)
                .resizable()
                .scaledToFit()
                .foregroundStyle(Self.color(index, appearance).gradient)
                .overlay {
                    if appearance.dialFolderInitials, let initial {
                        Text(initial)
                            .font(.system(size: size * 0.44, weight: .bold, design: .rounded))
                            .foregroundStyle(.black.opacity(0.75))
                            // フォルダのつまみの分だけ、中央より下に見える
                            .offset(y: symbol == "folder.fill" ? size * 0.05 : 0)
                    }
                }
        } else {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .foregroundStyle(.white)
        }
    }

    static func color(_ index: Int, _ appearance: Appearance) -> Color {
        Color(hue: appearance.dialFolderColors ? Double(index % 10) / 10 : 0.56, saturation: 0.5, brightness: 0.95)
    }

    private var initial: String? {
        item.title.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() }
    }
}

/// 選択中の1件が指の下に来るように、前後の項目を輪に並べる
private struct DialItems: View {
    let model: WheelModel
    let dial: Dial
    let radius: Double

    var body: some View {
        let position = dial.position
        ZStack {
            ForEach(Array(dial.items.enumerated()).filter { abs(Double($0.offset) - position) < 8.5 }, id: \.element.id) { k, item in
                let difference = Double(k) - position
                let angle = (model.pointer?.angle ?? 0) + difference * Dial.step
                if let image = dial.images[item.id] {
                    DialIcon(item: item, index: k, image: image, size: 26, appearance: model.appearance)
                        .frame(width: 26, height: 26)
                        .scaleEffect(1 + 0.4 * max(1 - abs(difference), 0))
                        .opacity(1 - abs(difference) / 9)
                        .offset(x: sin(angle) * radius, y: -cos(angle) * radius)
                        .zIndex(-abs(difference))
                }
            }
        }
        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
    }
}

private struct DialCenter: View {
    let dial: Dial
    let appearance: Appearance

    var body: some View {
        VStack(spacing: 5) {
            if let item = dial.selected, appearance.dialNameList {
                if let text = item.text {
                    Text(text)
                        .font(.system(size: 10))
                        .lineLimit(3)
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 108, height: 39, alignment: .bottomLeading)
                } else if item.symbol == nil, let image = dial.images[item.id] {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(.rect(cornerRadius: 4))
                        .frame(width: 84, height: 50)
                        .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                }
                nameList(reach: item.symbol != nil && item.text == nil ? 2 : 1, detail: item.detail)
            } else if let item = dial.selected {
                if let image = dial.images[item.id] {
                    DialIcon(item: item, index: dial.index, image: image, size: 92, appearance: appearance)
                        .clipShape(.rect(cornerRadius: 5))
                        .frame(width: 110, height: 92)
                        .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                }
                VStack(spacing: 1) {
                    Text(item.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.center)
                    Text("\(item.detail)・\(dial.index + 1)/\(dial.items.count)")
                        .font(.caption2)
                        .monospacedDigit()
                        .opacity(0.75)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .glassEffect(.regular, in: .rect(cornerRadius: 12))
            } else if let message = dial.message {
                Text(message)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .glassEffect(.regular, in: .capsule)
            }
        }
        .frame(width: 156)
        .background {
            if appearance.dialNameList, dial.selected != nil {
                // ガラスを敷くと、すぐ外の輪が映り込んで文字が読みにくい
                Circle()
                    .fill(.black.opacity(0.6))
                    .stroke(.white.opacity(0.3), lineWidth: 0.7)
                    // 内側へ膨らんだ輪に重ならない大きさ
                    .frame(width: 176, height: 176)
            }
        }
    }

    private func nameList(reach: Int, detail: String) -> some View {
        let rowHeight = 21.0
        // アニメーションを付けるとコマ落ちするので、回した量に直接連動させ、各項目の近くでは吸い付かせる
        let base = dial.position.rounded(.down)
        let t = min(max((dial.position - base - 0.25) / 0.5, 0), 1)
        let scroll = base + t * t * (3 - 2 * t)
        return VStack(spacing: 2) {
            ZStack {
                ForEach(max(dial.index - 4, 0)..<min(dial.index + 5, dial.items.count), id: \.self) { k in
                    let distance = abs(k - dial.index)
                    HStack(spacing: 5) {
                        if dial.items[k].symbol != nil, appearance.dialFolderColors {
                            Circle().fill(DialIcon.color(k, appearance)).frame(width: 6, height: 6)
                        }
                        Text(dial.items[k].title)
                            .font(.system(size: 13, weight: distance == 0 ? .bold : .regular))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .scaleEffect(distance == 0 ? 1 : 0.86, anchor: .leading)
                    .opacity(distance == 0 ? 1 : distance > reach ? 0 : distance == 1 ? 0.65 : 0.4)
                    .offset(y: (Double(k) - scroll) * rowHeight)
                }
            }
            .frame(height: rowHeight * Double(2 * reach + 1))
            .clipped()
            Text("\(detail)・\(dial.index + 1)/\(dial.items.count)")
                .font(.caption2)
                .monospacedDigit()
                .opacity(0.75)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
    }
}

struct WheelView: View {
    var model: WheelModel

    static let closeDuration = 0.14

    private enum Layer { case glass, rim, pool, outline }

    @State private var filmPhase = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // ブルコッタの主役の青 #518793
    private let accent = Color(red: 81 / 255, green: 135 / 255, blue: 147 / 255)
    // 膜の薄さを損なわない範囲で、白い文字が読めるように少しだけ暗くする
    private let glass = Glass.clear.tint(.black.opacity(0.06))

    private let ringLabelRadius = 109.0
    private let dialRadius = (WheelGeometry.dialHoleRadius + WheelGeometry.innerRingRadius) / 2
    private let fanLabelRadius = (WheelGeometry.outerRingInnerRadius + WheelGeometry.outerRingRadius) / 2

    var body: some View {
        ZStack {
            AnimatedValue(value: model.isPresented ? 1 : 0) { wheelProgress in
                AnimatedValue(value: filmPhase) { phase in
                    let lean = leanTarget
                    AnimatedValue(value: lean.width) { x in
                        AnimatedValue(value: lean.height) { y in
                            AnimatedValue(value: model.dial == nil ? WheelGeometry.holeRadius : WheelGeometry.dialHoleRadius) { hole in
                                layers(ring: WheelRing(progress: wheelProgress, hole: hole, phase: phase,
                                                       amplitude: amplitude,
                                                       lean: CGSize(width: x, height: y), sink: sink))
                            }
                            .animation(motion(.spring(duration: 0.22, bounce: 0.2)), value: model.dial == nil)
                        }
                        .animation(jelly, value: lean.height)
                    }
                    .animation(jelly, value: lean.width)
                }
                .animation(motion(.spring(duration: 0.2, bounce: 0.3)), value: filmPhase)
            }
            .animation(presentation, value: model.isPresented)
            labels
                .opacity(model.dial == nil ? 1 : 0)
                .animation(.easeOut(duration: 0.08), value: model.dial == nil)
            if let dial = model.dial, model.isPresented {
                DialItems(model: model, dial: dial, radius: dialRadius)
                DialCenter(dial: dial, appearance: model.appearance)
            } else if let slot = model.selectedSlot, model.isPresented {
                center(slot)
            }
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

    private var presentation: Animation {
        model.isClosing ? .easeIn(duration: Self.closeDuration) : motion(.spring(duration: 0.15, bounce: 0.15))
    }

    private var fanAnimation: Animation {
        model.isClosing ? .easeIn(duration: Self.closeDuration) : motion(.spring(duration: 0.24, bounce: 0.18))
    }

    /// 選択中の項目の、中心からの位置
    private var selectedPosition: CGSize {
        guard let index = model.selectedIndex else { return .zero }
        if model.dial != nil, let angle = model.pointer?.angle {
            return CGSize(width: sin(angle) * dialRadius, height: -cos(angle) * dialRadius)
        }
        var angle = model.slotAngle(index)
        var radius = ringLabelRadius
        if let child = model.selectedChildIndex {
            angle = WheelGeometry.childAngle(index: child, count: model.openChildren.count, folderAngle: angle)
            radius = fanLabelRadius
        }
        return CGSize(width: sin(angle) * radius, height: -cos(angle) * radius)
    }

    private var sink: CGSize? { model.isClosing ? selectedPosition : nil }

    /// 膨らみは項目の位置ではなく指を追う。外側にいる間は、フォルダの位置に留める
    private var ringTarget: Double? {
        guard let index = model.selectedIndex else { return nil }
        return model.selectedChildIndex == nil ? model.pointer?.angle : model.slotAngle(index)
    }

    /// 指が外にあるほど 1 に近づく
    private var pull: Double { min(max(((model.pointer?.distance ?? 0) - 60) / 100, 0), 1) }

    private func fanTarget(folder: Int, count: Int) -> Double? {
        guard model.selectedIndex == folder, model.selectedChildIndex != nil, let pointer = model.pointer else { return nil }
        let limit = WheelGeometry.childStep(count: count) * Double(count - 1) / 2
        let center = model.slotAngle(folder)
        return center + min(max(remainder(pointer.angle - center, 2 * .pi), -limit), limit)
    }

    private func motion(_ animation: Animation) -> Animation {
        reduceMotion ? .easeOut(duration: 0.1) : animation
    }

    // MARK: 液体

    private var jelly: Animation { motion(.spring(duration: 0.28, bounce: 0.55)) }

    private var leanTarget: CGSize {
        // 扇の側へたわむと、扇とくっついて離れない
        guard model.appearance.jelly, let pointer = model.pointer, model.openChildren.isEmpty else { return .zero }
        let size = 3 + 4 * pull
        return CGSize(width: sin(pointer.angle) * size, height: -cos(pointer.angle) * size)
    }

    /// 光や揺れがあるときは、うるさくならないように輪郭を落ち着かせる
    private var amplitude: Double {
        model.appearance.waterLight || model.appearance.jelly ? 0.8 : 2.4
    }

    // 輪と扇は同じコンテナに入れ、近づくと溶け合い、離れるとちぎれるようにする
    private func layers(ring: WheelRing) -> some View {
        ZStack {
            GlassEffectContainer(spacing: 14) {
                ZStack { liquid(.glass, ring: ring) }
            }
            // 光や色が枠と一緒に広がるように、同じ形で切り抜く
            ZStack {
                ZStack { liquid(.pool, ring: ring) }
                    .opacity(min(max(ring.progress, 0), 1) * (model.appearance.waterLight ? 0.6 : 1))
                if model.appearance.waterLight || model.appearance.ripple, model.isPresented {
                    WaterLight(model: model, isStill: reduceMotion)
                        .transition(.opacity.animation(.easeOut(duration: 0.1)))
                }
                film
            }
            .frame(width: WheelGeometry.panelSize, height: WheelGeometry.panelSize)
            .mask { ZStack { liquid(.outline, ring: ring) } }
            ZStack { liquid(.rim, ring: ring) }
        }
    }

    @ViewBuilder private func liquid(_ layer: Layer, ring: WheelRing) -> some View {
        let wheelProgress = ring.progress
        let strength = model.appearance.waterLight ? 0.6 : 1.0
        // フォルダを開いている間は扇が膨らみの代わりになる。外へ膨らませると扇とくっついて離れない
        BulgeFollower(target: ringTarget,
                      halfWidth: min(1.6 * .pi / Double(model.slots.count), 0.6),
                      inward: (8 - 4 * pull) * strength, outward: model.openChildren.isEmpty ? (8 + 8 * pull) * strength : 0, reduceMotion: reduceMotion) { bulge in
            switch layer {
            case .glass:
                Color.clear.glassEffect(glass, in: ring.bulged(bulge))
            case .rim:
                rim(ring.bulged(bulge)).opacity(min(max(wheelProgress, 0), 1))
            case .pool:
                pool(at: bulge, radius: model.dial == nil ? ringLabelRadius : dialRadius, size: 55)
            case .outline:
                ring.bulged(bulge)
            }
        }
        ForEach(folderIndices, id: \.self) { i in
            let isOpen = model.selectedIndex == i && model.isPresented
            let count = model.slots[i].children?.count ?? 0
            BulgeFollower(target: fanTarget(folder: i, count: count),
                          halfWidth: WheelGeometry.childStep(count: count) * 0.95,
                          inward: 0, outward: 11, reduceMotion: reduceMotion) { bulge in
                let shape = FolderFan(part: .fan, angle: model.slotAngle(i), count: count,
                                      wheelProgress: wheelProgress, bulge: bulge, sink: sink, progress: isOpen ? 1 : 0)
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
                case .outline:
                    shape.animation(fanAnimation, value: isOpen)
                }
            }
            if layer == .glass {
                Color.clear
                    .glassEffect(glass, in: FolderFan(part: .neck, angle: model.slotAngle(i), count: count,
                                                      wheelProgress: wheelProgress, sink: sink, progress: isOpen ? 1 : 0))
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
        let radius = radius + (bulge.outward - bulge.inward) / 2
        let size = size + (bulge.outward + bulge.inward) / 2
        return Circle()
            .fill(RadialGradient(colors: [accent.opacity(0.75), accent.opacity(0.45), .clear],
                                 center: .center, startRadius: 0, endRadius: size))
            .frame(width: size * 2, height: size * 2)
            .opacity(min(max(max(bulge.inward, bulge.outward) / 8, 0), 1))
            .offset(x: sin(angle) * radius, y: -cos(angle) * radius)
    }

    /// 盛り上がった先まで膜が足りるように、広めに描いておく
    private let filmMargin = 24.0

    private var film: some View {
        ZStack {
            // 扇の膜と二重に重ならないように、扇の手前で切る
            ThinFilm(shape: Circle().inset(by: WheelGeometry.panelSize / 2 - WheelGeometry.outerRingInnerRadius - 2),
                     inner: WheelGeometry.holeRadius - filmMargin, outer: WheelGeometry.innerRingRadius + filmMargin)
                .rotationEffect(.radians(filmPhase))
                .animation(motion(.easeOut(duration: 0.12)), value: filmPhase)
                .opacity(model.isPresented ? 1 : 0)
                .animation(model.isClosing ? .easeOut(duration: 0.04) : presentation, value: model.isPresented)
            ForEach(folderIndices, id: \.self) { i in
                let isOpen = model.selectedIndex == i && model.isPresented
                let count = model.slots[i].children?.count ?? 0
                let halfWidth = WheelGeometry.childStep(count: count) * Double(count) / 2 + 0.1
                ThinFilm(shape: RingSector(start: model.slotAngle(i) - halfWidth, end: model.slotAngle(i) + halfWidth,
                                           inner: WheelGeometry.outerRingInnerRadius - 4,
                                           outer: WheelGeometry.outerRingRadius + filmMargin),
                         inner: WheelGeometry.outerRingInnerRadius - 4, outer: WheelGeometry.outerRingRadius + filmMargin)
                    .opacity(isOpen ? 1 : 0)
                    .animation(isOpen ? .easeOut(duration: 0.08).delay(0.06) : .easeOut(duration: 0.04), value: isOpen)
            }
        }
    }

    // MARK: 文字とアイコン

    private var labels: some View {
        ZStack {
            ForEach(model.slots.indices, id: \.self) { i in
                label(model.slots[i], size: 32, angle: model.slotAngle(i), radius: ringLabelRadius,
                      isSelected: model.selectedIndex == i && model.selectedChildIndex == nil,
                      isDimmed: model.selectedIndex != nil && model.selectedIndex != i)
                    .modifier(Floating(model: model, angle: model.slotAngle(i), radius: ringLabelRadius,
                                       step: 2 * .pi / Double(model.slots.count), isSelected: model.selectedIndex == i,
                                       isActive: model.appearance.iconsFollowFinger && model.selectedIndex != nil && model.selectedChildIndex == nil,
                                       animation: motion(.spring(duration: 0.14, bounce: 0.25))))
            }

            ForEach(folderIndices, id: \.self) { i in
                let children = model.slots[i].children ?? []
                let isOpen = model.selectedIndex == i
                ForEach(children.indices, id: \.self) { k in
                    label(children[k], size: 36,
                          angle: isOpen ? WheelGeometry.childAngle(index: k, count: children.count,
                                                                   folderAngle: model.slotAngle(i)) : model.slotAngle(i),
                          radius: isOpen ? fanLabelRadius : 150,
                          isSelected: isOpen && model.selectedChildIndex == k,
                          isDimmed: isOpen && model.selectedChildIndex != nil && model.selectedChildIndex != k)
                        .modifier(Floating(model: model,
                                           angle: WheelGeometry.childAngle(index: k, count: children.count,
                                                                           folderAngle: model.slotAngle(i)),
                                           radius: fanLabelRadius, step: WheelGeometry.childStep(count: children.count),
                                           isSelected: model.selectedChildIndex == k,
                                           isActive: model.appearance.iconsFollowFinger && isOpen && model.selectedChildIndex != nil,
                                           animation: motion(.spring(duration: 0.14, bounce: 0.25))))
                }
                .animation(fanAnimation, value: isOpen)
                .opacity(isOpen ? 1 : 0)
                // 閉じるときは先に消し、輪の縁に残って見えないようにする
                .animation(isOpen ? motion(.easeOut(duration: 0.12)) : .easeOut(duration: 0.06), value: isOpen)
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.65), radius: 2.5, y: 1)
        .frame(width: WheelGeometry.panelSize, height: WheelGeometry.panelSize)
        .scaleEffect(model.isPresented ? 1 : 0.15, anchor: UnitPoint(
            x: 0.5 + selectedPosition.width / WheelGeometry.panelSize,
            y: 0.5 + selectedPosition.height / WheelGeometry.panelSize))
        .opacity(model.isPresented ? 1 : 0)
        .animation(presentation, value: model.isPresented)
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

    private func label(_ slot: Slot, size: Double, angle: Double, radius: Double, isSelected: Bool, isDimmed: Bool) -> some View {
        SlotIcon(slot: slot, appIconSize: size)
            .font(.system(size: size * 0.75))
            .accessibilityLabel(slot.label)
            .scaleEffect(isSelected ? 1.2 : 1)
            .opacity(isDimmed ? 0.78 : 1)
            // 液体が縮むのに取り残されて見えないよう、選んだもの以外は先に消す
            .opacity(model.isClosing && !isSelected ? 0 : 1)
            .animation(.easeOut(duration: 0.05), value: model.isClosing)
            .animation(motion(.spring(duration: 0.14, bounce: 0.25)), value: isSelected)
            .animation(.easeOut(duration: 0.08), value: isDimmed)
            .offset(x: sin(angle) * radius, y: -cos(angle) * radius)
    }
}
