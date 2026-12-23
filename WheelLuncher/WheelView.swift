import SwiftUI

struct SectorShape: Shape {
    var startAngle: Angle
    var endAngle: Angle
    var innerRatio: CGFloat = 0.35
    // scaleEffect だとガラスへの反映が遅れるので、半径そのものを変える
    var scale: CGFloat = 1

    var animatableData: CGFloat {
        get { scale }
        set { scale = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2 * scale
        let inner = outer * innerRatio
        var path = Path()
        path.addArc(center: center, radius: outer,
                    startAngle: startAngle, endAngle: endAngle, clockwise: false)
        path.addArc(center: center, radius: inner,
                    startAngle: endAngle, endAngle: startAngle, clockwise: true)
        path.closeSubpath()
        return path
    }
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

struct WheelView: View {
    var model: WheelModel

    // ブルコッタの主役の青 #518793
    private let accent = Color(red: 81 / 255, green: 135 / 255, blue: 147 / 255)
    private let innerGap = 1.2 * Double.pi / 180 // 扇形の両側に入れる隙間
    private let outerGap = 0.6 * Double.pi / 180

    var body: some View {
        ZStack {
            GlassEffectContainer(spacing: 12) {
                ZStack {
                    ForEach(model.slots.indices, id: \.self) { i in
                        sector(angle: model.slotAngle(i), width: 2 * .pi / Double(model.slots.count), gap: innerGap,
                               innerRadius: 56, outerRadius: WheelGeometry.innerRingRadius,
                               isSelected: model.selectedIndex == i)
                    }

                    // 中央: 選択中のアクション名（未選択なら何も出さない）
                    if let slot = model.selectedSlot {
                        Text(slot.label)
                            .font(.callout.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .glassEffect(.regular, in: .capsule)
                    }
                }
            }
            // 内側のガラスと溶け合わないように、コンテナを分ける
            GlassEffectContainer(spacing: 0) {
                ZStack {
                    ForEach(model.openChildren.indices, id: \.self) { i in
                        sector(angle: childAngle(i),
                               width: WheelGeometry.childStep(count: model.openChildren.count), gap: outerGap,
                               innerRadius: WheelGeometry.outerRingInnerRadius,
                               outerRadius: WheelGeometry.outerRingRadius,
                               isSelected: model.selectedChildIndex == i)
                    }
                }
            }
        }
        .frame(width: WheelGeometry.panelSize, height: WheelGeometry.panelSize)
        // コンテナ内に置くとガラスの合成に隠れるため、外側に重ねる
        .overlay {
            ZStack {
                ForEach(model.slots.indices, id: \.self) { i in
                    label(model.slots[i], angle: model.slotAngle(i), radius: 109)
                }
                ForEach(model.openChildren.indices, id: \.self) { i in
                    label(model.openChildren[i], angle: childAngle(i),
                          radius: (WheelGeometry.outerRingInnerRadius + WheelGeometry.outerRingRadius) / 2)
                }
            }
        }
    }

    private func childAngle(_ index: Int) -> Double {
        WheelGeometry.childAngle(index: index, count: model.openChildren.count,
                                 folderAngle: model.slotAngle(model.selectedIndex ?? 0))
    }

    private func sector(angle: Double, width: Double, gap: Double,
                        innerRadius: Double, outerRadius: Double, isSelected: Bool) -> some View {
        // Path の角度は右が 0 なので、上を 0 にするため 90 度戻す
        let middle = angle - .pi / 2
        return Color.clear
            .frame(width: outerRadius * 2, height: outerRadius * 2)
            .glassEffect(
                isSelected ? .regular.tint(accent) : .regular,
                in: SectorShape(startAngle: .radians(middle - width / 2 + gap),
                                endAngle: .radians(middle + width / 2 - gap),
                                innerRatio: innerRadius / outerRadius,
                                scale: isSelected ? 1.04 : 1)
            )
            .animation(.spring(duration: 0.25), value: isSelected)
    }

    private func label(_ slot: Slot, angle: Double, radius: Double) -> some View {
        VStack(spacing: 2) {
            SlotIcon(slot: slot, appIconSize: 28)
                .font(.title2)
            Text(slot.label)
                .font(.caption2)
                .lineLimit(1)
        }
        .frame(width: 72)
        .offset(x: sin(angle) * radius, y: -cos(angle) * radius)
    }
}
