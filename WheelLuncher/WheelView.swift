import SwiftUI

struct SectorShape: Shape {
    var startAngle: Angle
    var endAngle: Angle
    var innerRatio: CGFloat = 0.35

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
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

/// アプリ起動ならそのアプリのアイコン、それ以外や見つからないアプリは SF Symbols を出す
struct SlotIcon: View {
    let slot: Slot
    let appIconSize: CGFloat

    var body: some View {
        if case .launchApp(let bundleID) = slot.action,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: appIconSize, height: appIconSize)
        } else {
            Image(systemName: slot.symbol)
        }
    }
}

struct WheelView: View {
    var model: WheelModel
    let size: CGFloat = 320

    // ブルコッタの主役の青 #518793
    private let accent = Color(red: 81 / 255, green: 135 / 255, blue: 147 / 255)
    private let gapDegrees: Double = 1.2 // 扇形の両側に入れる隙間

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            ZStack {
                ForEach(model.slots.indices, id: \.self) { i in
                    let step = 360.0 / Double(model.slots.count)
                    let start = Angle(degrees: step * Double(i) - 90 - step / 2 + gapDegrees)
                    let end = Angle(degrees: step * Double(i) - 90 + step / 2 - gapDegrees)
                    let selected = model.selectedIndex == i

                    Color.clear
                        .glassEffect(
                            selected ? .regular.tint(accent) : .regular,
                            in: SectorShape(startAngle: start, endAngle: end)
                        )
                        .scaleEffect(selected ? 1.04 : 1.0)
                        .animation(.spring(duration: 0.25), value: selected)
                }

                // 中央: 選択中のアクション名（未選択なら何も出さない）
                if let index = model.selectedIndex {
                    Text(model.slots[index].label)
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .glassEffect(.regular, in: .capsule)
                }
            }
            .frame(width: size, height: size)
            .padding(20)
        }
        // コンテナ内に置くとガラスの合成に隠れるため、外側に重ねる
        .overlay {
            ZStack {
                ForEach(model.slots.indices, id: \.self) { i in
                    VStack(spacing: 2) {
                        SlotIcon(slot: model.slots[i], appIconSize: 28)
                            .font(.title2)
                        Text(model.slots[i].label)
                            .font(.caption2)
                            .lineLimit(1)
                    }
                    .frame(width: 72)
                    .offset(iconOffset(index: i))
                }
            }
        }
    }

    private func iconOffset(index: Int) -> CGSize {
        let step = 2 * Double.pi / Double(model.slots.count)
        let angle = step * Double(index) - Double.pi / 2
        let radius = size * 0.34
        return CGSize(width: cos(angle) * radius, height: sin(angle) * radius)
    }
}
