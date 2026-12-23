import SwiftUI

/// 角の丸い扇形。角度は上を 0 とする時計回りのラジアンで、幅が 1 周以上なら輪になる
struct RingSector: Shape {
    var start: Double
    var end: Double
    var inner: Double
    var outer: Double
    var cornerRadius = 22.0

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        func arc(_ center: CGPoint, _ radius: Double, from: Double, to: Double, reversed: Bool = false) {
            path.addArc(center: center, radius: max(radius, 0), startAngle: .radians(from - .pi / 2),
                        endAngle: .radians(to - .pi / 2), clockwise: reversed)
        }
        if end - start >= 2 * .pi - 0.001 {
            arc(center, outer, from: 0, to: 2 * .pi)
            path.closeSubpath()
            path.move(to: CGPoint(x: center.x, y: center.y - inner))
            arc(center, inner, from: 2 * .pi, to: 0, reversed: true)
            path.closeSubpath()
            return path
        }

        let width = max(end - start, 0.01)
        let sine = sin(min(width, .pi) / 2)
        let innerLimit = sine < 1 ? inner * sine / (1 - sine) : .infinity
        let corner = max(min(cornerRadius, (outer - inner) / 2, innerLimit), 0.1)
        let outerInset = asin(min(corner / (outer - corner), 1))
        let innerInset = asin(min(corner / (inner + corner), 1))
        func cornerCenter(_ angle: Double, _ radius: Double) -> CGPoint {
            CGPoint(x: center.x + sin(angle) * radius, y: center.y - cos(angle) * radius)
        }
        arc(center, outer, from: start + outerInset, to: end - outerInset)
        arc(cornerCenter(end - outerInset, outer - corner), corner, from: end - outerInset, to: end + .pi / 2)
        arc(cornerCenter(end - innerInset, inner + corner), corner, from: end + .pi / 2, to: end - innerInset + .pi)
        arc(center, inner, from: end - innerInset, to: start + innerInset, reversed: true)
        arc(cornerCenter(start + innerInset, inner + corner), corner, from: start + innerInset + .pi, to: start + 1.5 * .pi)
        arc(cornerCenter(start + outerInset, outer - corner), corner, from: start - .pi / 2, to: start + outerInset)
        path.closeSubpath()
        return path
    }
}

/// 中央のしずくが広がって輪になる
private struct WheelRing: Shape {
    let progress: Double

    func path(in rect: CGRect) -> Path {
        RingSector(start: 0, end: 2 * .pi,
                   inner: max(WheelGeometry.holeRadius * (progress * 1.4 - 0.4), 0.1),
                   outer: 24 + (WheelGeometry.innerRingRadius - 24) * max(progress, 0)).path(in: rect)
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
                          inner: inner, outer: outer).path(in: rect)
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

/// アプリ起動ならそのアプリのアイコン、フォルダなら中のアプリの縮小表示、それ以外は SF Symbols を出す
struct SlotIcon: View {
    let slot: Slot
    let appIconSize: CGFloat

    var body: some View {
        let childIcons = (slot.children ?? []).compactMap(appIcon).prefix(4)
        if let icon = appIcon(slot) {
            image(icon, size: appIconSize)
        } else if !childIcons.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(appIconSize * 0.4), spacing: 1), count: 2), spacing: 1) {
                ForEach(childIcons.indices, id: \.self) { image(childIcons[$0], size: appIconSize * 0.4) }
            }
            .frame(width: appIconSize, height: appIconSize)
            .background(.primary.opacity(0.15), in: .rect(cornerRadius: appIconSize * 0.25))
        } else {
            Image(systemName: slot.symbol)
        }
    }

    private func image(_ icon: NSImage, size: CGFloat) -> some View {
        Image(nsImage: icon)
            .resizable()
            .frame(width: size, height: size)
    }

    private func appIcon(_ slot: Slot) -> NSImage? {
        guard case .launchApp(let bundleID) = slot.action,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

/// シャボン玉のような干渉色の膜。縁ほど濃く、内側ほど薄い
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
                    .init(color: .black.opacity(0.07), location: 0),
                    .init(color: .black.opacity(0.015), location: 0.3),
                    .init(color: .black.opacity(0.015), location: 0.65),
                    .init(color: .black.opacity(0.08), location: 1),
                ]), center: center, startRadius: inner, endRadius: outer))
            }
            context.drawLayer { layer in
                layer.opacity = 0.8
                layer.stroke(path, with: colors, lineWidth: 0.8)
                layer.stroke(path, with: .color(.white.opacity(0.45)), lineWidth: 0.5)
            }
        }
    }
}

struct WheelView: View {
    var model: WheelModel

    private struct Lens: Equatable {
        var angle: Double
        var width: Double
        var inner: Double
        var outer: Double
    }

    @State private var lens: Lens?
    @State private var movesClockwise = true
    @State private var filmPhase = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // ブルコッタの主役の青 #518793
    private let accent = Color(red: 81 / 255, green: 135 / 255, blue: 147 / 255)
    // 膜の薄さを損なわない範囲で、白い文字が読めるように少しだけ暗くする
    private let glass = Glass.clear.tint(.black.opacity(0.06))

    var body: some View {
        ZStack {
            // 輪と扇は同じコンテナに入れ、近づくと溶け合い、離れるとちぎれるようにする
            AnimatedValue(value: model.isPresented ? 1 : 0) { wheelProgress in
                GlassEffectContainer(spacing: 14) {
                    ZStack {
                        Color.clear.glassEffect(glass, in: WheelRing(progress: wheelProgress))
                        ForEach(folderIndices, id: \.self) { i in
                            fan(i, part: .fan, wheelProgress: wheelProgress)
                            fan(i, part: .neck, wheelProgress: wheelProgress)
                        }
                    }
                }
            }
            .animation(motion(.spring(duration: 0.15, bounce: 0.15)), value: model.isPresented)
            if let lens { lensView(lens) }
            film
            labels
            // 中央: 選択中のアクション名（未選択なら何も出さない）
            if let slot = model.selectedSlot {
                Text(slot.label)
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
            }
        }
        .frame(width: WheelGeometry.panelSize, height: WheelGeometry.panelSize)
        .onChange(of: lensTarget) { _, target in moveLens(to: target) }
    }

    private var folderIndices: [Int] {
        model.slots.indices.filter { model.slots[$0].children?.isEmpty == false }
    }

    private var fanAnimation: Animation { motion(.spring(duration: 0.24, bounce: 0.18)) }

    private func fanShape(_ index: Int, part: FolderFan.Part, wheelProgress: Double, progress: Double) -> FolderFan {
        let count = model.slots[index].children?.count ?? 0
        return FolderFan(part: part, angle: model.slotAngle(index),
                         width: WheelGeometry.childStep(count: count) * Double(count),
                         wheelProgress: wheelProgress, progress: progress)
    }

    private func fan(_ index: Int, part: FolderFan.Part, wheelProgress: Double) -> some View {
        Color.clear
            .glassEffect(glass, in: fanShape(index, part: part, wheelProgress: wheelProgress,
                                               progress: model.selectedIndex == index ? 1 : 0))
            .animation(fanAnimation, value: model.selectedIndex == index)
    }

    private func motion(_ animation: Animation) -> Animation {
        reduceMotion ? .easeOut(duration: 0.1) : animation
    }

    // MARK: 膜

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
                ThinFilm(shape: fanShape(i, part: .fan, wheelProgress: 1, progress: 1),
                         inner: WheelGeometry.outerRingInnerRadius, outer: WheelGeometry.outerRingRadius)
                    .scaleEffect(isOpen ? 1 : 0.7)
                    .animation(fanAnimation, value: isOpen)
                    // 扇が開き切る前は形が合わないので、遅らせて出し、閉じるときは先に消す
                    .opacity(isOpen ? 1 : 0)
                    .animation(isOpen ? .easeOut(duration: 0.08).delay(0.06) : .easeOut(duration: 0.04), value: isOpen)
            }
        }
    }

    // MARK: レンズ

    private var lensTarget: Lens? {
        guard let index = model.selectedIndex else { return nil }
        if let child = model.selectedChildIndex {
            let count = model.openChildren.count
            return Lens(angle: WheelGeometry.childAngle(index: child, count: count, folderAngle: model.slotAngle(index)),
                        width: WheelGeometry.childStep(count: count),
                        inner: WheelGeometry.outerRingInnerRadius - 5, outer: WheelGeometry.outerRingRadius + 6)
        }
        return Lens(angle: model.slotAngle(index), width: 2 * .pi / Double(model.slots.count) + 0.04,
                    inner: WheelGeometry.holeRadius - 4, outer: WheelGeometry.innerRingRadius + 7)
    }

    private func moveLens(to target: Lens?) {
        guard var target else {
            lens = nil
            return
        }
        if let lens {
            // 近い方向へ回す
            let turn = remainder(target.angle - lens.angle, 2 * .pi)
            target.angle = lens.angle + turn
            movesClockwise = turn >= 0
            filmPhase += turn * 0.5
        }
        lens = target
    }

    /// 進む側の縁を先に、後ろの縁を遅れて動かし、移動中に水滴のように伸ばす
    private func lensView(_ lens: Lens) -> some View {
        let lead = motion(.spring(duration: 0.1, bounce: 0.1))
        let trail = motion(.spring(duration: 0.2, bounce: 0.2))
        let start = lens.angle - lens.width / 2
        let end = lens.angle + lens.width / 2
        return AnimatedValue(value: start) { start in
            AnimatedValue(value: end) { end in
                AnimatedValue(value: lens.inner) { inner in
                    AnimatedValue(value: lens.outer) { outer in
                        let shape = RingSector(start: start, end: max(end, start + 0.1), inner: inner, outer: outer)
                        Color.clear
                            .glassEffect(.clear.tint(accent.opacity(0.35)), in: shape)
                            .overlay { shape.stroke(.white.opacity(0.55), lineWidth: 0.7) }
                    }
                    .animation(lead, value: lens.outer)
                }
                .animation(trail, value: lens.inner)
            }
            .animation(movesClockwise ? lead : trail, value: end)
        }
        .animation(movesClockwise ? trail : lead, value: start)
    }

    // MARK: 文字とアイコン

    private var labels: some View {
        ZStack {
            ForEach(model.slots.indices, id: \.self) { i in
                label(model.slots[i], angle: model.slotAngle(i), radius: 109)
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
                          radius: isOpen ? (WheelGeometry.outerRingInnerRadius + WheelGeometry.outerRingRadius) / 2 : 150)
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

    private func label(_ slot: Slot, angle: Double, radius: Double) -> some View {
        VStack(spacing: 2) {
            SlotIcon(slot: slot, appIconSize: 28)
                .font(.title2)
            Text(slot.label)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
        }
        .frame(width: 72)
        .offset(x: sin(angle) * radius, y: -cos(angle) * radius)
    }
}
