import SwiftUI

/// 本番と同じ寸法のホイールの上で、項目を選ぶ、足す、消す、動かす
struct WheelEditor: View {
    let model: SettingsModel
    @State private var hovered: Gap?
    @State private var drag: Drag?

    /// 項目を足せるすき間。index は足した後の番号
    struct Gap: Hashable {
        let folderID: UUID?
        let index: Int
    }

    private struct Drag {
        let id: UUID
        let folderID: UUID?
        var location: CGPoint
        var index: Int
    }

    private struct Placed: Identifiable {
        let slot: Slot
        let angle: Double
        var id: UUID { slot.id }
    }

    private static let size = WheelGeometry.panelSize
    private static let slotRadius = (WheelGeometry.holeRadius + WheelGeometry.innerRingRadius) / 2
    private static let childRadius = (WheelGeometry.outerRingInnerRadius + WheelGeometry.outerRingRadius) / 2
    private static let space = "wheel"

    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width, geometry.size.height) / Self.size
            wheel
                .frame(width: Self.size, height: Self.size)
                .coordinateSpace(name: Self.space)
                .scaleEffect(scale)
                .frame(width: geometry.size.width, height: geometry.size.height)
        }
        // 取り消しなどで足す場所や項目が消えると、終わりの通知が来ない
        .onChange(of: model.rows.map(\.id)) { _, ids in
            hovered = nil
            if let drag, !ids.contains(drag.id) { self.drag = nil }
        }
        .onChange(of: model.openSlotID) { hovered = nil }
    }

    // MARK: 配置

    private var slots: [Slot] { model.selectedProfile?.slots ?? [] }

    /// 外側に開いている項目。共通ホイールを開く項目では、共通の中身を見せるだけで編集はさせない
    private var openSlot: Slot? {
        guard let slot = slots.first(where: { $0.id == model.openSlotID }), drag?.id != slot.id else { return nil }
        return slot
    }

    private func isEditable(_ slot: Slot) -> Bool { slot.children != nil }

    private func angle(_ index: Int, count: Int, folderAngle: Double?) -> Double {
        guard let folderAngle else { return 2 * .pi * Double(index) / Double(max(count, 1)) }
        return WheelGeometry.childAngle(index: index, count: count, folderAngle: folderAngle)
    }

    /// 足す場所にカーソルを合わせている間と、動かしている間は、その後の並びを見せる
    private func placed(_ slots: [Slot], folderID: UUID?, folderAngle: Double?) -> [Placed] {
        if let hovered, hovered.folderID == folderID, drag == nil {
            return slots.enumerated().map { i, slot in
                Placed(slot: slot, angle: angle(i < hovered.index ? i : i + 1, count: slots.count + 1, folderAngle: folderAngle))
            }
        }
        var order = slots
        if let drag, drag.folderID == folderID, let from = order.firstIndex(where: { $0.id == drag.id }) {
            order.insert(order.remove(at: from), at: min(drag.index, order.count))
        }
        return order.enumerated().map { Placed(slot: $1, angle: angle($0, count: order.count, folderAngle: folderAngle)) }
    }

    private func point(_ angle: Double, _ radius: Double) -> CGPoint {
        CGPoint(x: Self.size / 2 + sin(angle) * radius, y: Self.size / 2 - cos(angle) * radius)
    }

    // MARK: 描画

    private var wheel: some View {
        let items = placed(slots, folderID: nil, folderAngle: nil)
        let folderAngle = items.first { $0.id == openSlot?.id }?.angle
        let activeAngle = items.first { $0.id == (drag?.folderID == nil ? drag?.id : nil) ?? model.openSlotID ?? model.selectedSlotID }?.angle
        return ZStack {
            ring(activeAngle)
            ForEach(items) { item in
                if item.slot.opensDial { DialMark(isRaised: item.angle == activeAngle).rotationEffect(.radians(item.angle)) }
            }
            if let openSlot, let folderAngle { fan(openSlot, folderAngle) }
            ForEach(items) { icon($0, folderID: nil, radius: Self.slotRadius) }
            gaps(slots.count, folderID: nil, folderAngle: nil, radius: Self.slotRadius)
            center
        }
        .animation(.snappy(duration: 0.2), value: hovered)
        .animation(.snappy(duration: 0.2), value: drag?.index)
        .animation(.snappy(duration: 0.2), value: slots.map(\.id))
    }

    private func surface(_ shape: RingSector, light: CGPoint?) -> some View {
        ZStack {
            shape.fill(Color(white: 0.17), style: FillStyle(eoFill: false))
            if let light {
                shape.fill(RadialGradient(colors: [Color(red: 0.45, green: 0.75, blue: 0.85).opacity(0.5), .clear],
                                          center: UnitPoint(x: light.x / Self.size, y: light.y / Self.size),
                                          startRadius: 0, endRadius: 75))
            }
            shape.stroke(.white.opacity(0.35), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
    }

    private func ring(_ activeAngle: Double?) -> some View {
        let halfWidth = max(1.1 * 2 * .pi / Double(max(slots.count, 1)), 0.6)
        let angle = activeAngle ?? 0
        let bulge = activeAngle == nil ? Bulge() : Bulge(start: angle - halfWidth, end: angle + halfWidth, inward: 6, outward: 13)
        return surface(RingSector(start: 0, end: 2 * .pi, inner: WheelGeometry.holeRadius, outer: WheelGeometry.innerRingRadius,
                                  bulge: bulge),
                       light: activeAngle.map { point($0, Self.slotRadius) })
    }

    @ViewBuilder private func fan(_ folder: Slot, _ folderAngle: Double) -> some View {
        let children = folder.children ?? model.commonSlots
        let items = placed(children, folderID: folder.id, folderAngle: folderAngle)
        let addsOne = hovered?.folderID == folder.id
        let count = max(children.count + (addsOne ? 1 : 0), 1)
        let halfWidth = WheelGeometry.childStep(count: count) * Double(count) / 2
        surface(RingSector(start: folderAngle - halfWidth, end: folderAngle + halfWidth,
                           inner: WheelGeometry.outerRingInnerRadius, outer: WheelGeometry.outerRingRadius),
                light: items.first { $0.id == model.selectedSlotID }.map { point($0.angle, Self.childRadius) })
        if isEditable(folder) {
            ForEach(items) { icon($0, folderID: folder.id, radius: Self.childRadius) }
            gaps(children.count, folderID: folder.id, folderAngle: folderAngle, radius: Self.childRadius)
        } else {
            ForEach(items) { item in
                SlotIcon(slot: item.slot, appIconSize: 34)
                    .font(.system(size: 22))
                    .foregroundStyle(.white)
                    .opacity(0.45)
                    .help("\(item.slot.label)（「共通ホイール」タブで編集できます）")
                    .position(point(item.angle, Self.childRadius))
            }
        }
    }

    private func icon(_ item: Placed, folderID: UUID?, radius: Double) -> some View {
        let isSelected = item.id == model.selectedSlotID
        let isDragged = item.id == drag?.id
        return SlotIcon(slot: item.slot, appIconSize: 34)
            .font(.system(size: 22))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
            .scaleEffect(isSelected || isDragged ? 1.2 : 1)
            .opacity(hovered?.folderID == folderID && hovered != nil ? 0.45 : 1)
            .frame(width: 46, height: 46)
            .contentShape(.circle)
            .help(item.slot.label)
            .gesture(dragGesture(item, folderID: folderID))
            .overlay {
                if isSelected, drag == nil, hovered == nil, model.canRemoveSlot {
                    RoundButton(title: "「\(item.slot.label)」を削除", symbol: "minus", color: .red) { model.removeSlot() }
                        // 隣の「＋」と重ならないように、輪の外側へ寄せる
                        .offset(x: sin(item.angle) * 25, y: -cos(item.angle) * 25)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(item.slot.label)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.selectedSlotID = item.id }
            .position(isDragged ? drag!.location : point(item.angle, radius))
            .zIndex(isDragged ? 2 : isSelected ? 1 : 0)
    }

    private func dragGesture(_ item: Placed, folderID: UUID?) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if drag == nil {
                    guard hypot(value.translation.width, value.translation.height) > 5 else { return }
                    model.selectedSlotID = item.id
                }
                let index = targetIndex(at: value.location, folderID: folderID)
                if drag == nil {
                    drag = Drag(id: item.id, folderID: folderID, location: value.location, index: index)
                } else {
                    drag?.location = value.location
                    drag?.index = index
                }
            }
            .onEnded { _ in
                if let drag { model.moveSlot(drag.id, to: drag.index) } else { model.selectedSlotID = item.id }
                drag = nil
            }
    }

    private func targetIndex(at location: CGPoint, folderID: UUID?) -> Int {
        let angle = atan2(location.x - Self.size / 2, Self.size / 2 - location.y)
        guard let folderID else {
            let step = 2 * .pi / Double(max(slots.count, 1))
            return (Int((angle / step).rounded()) + slots.count) % max(slots.count, 1)
        }
        guard let folder = slots.firstIndex(where: { $0.id == folderID }) else { return 0 }
        let count = slots[folder].children?.count ?? 1
        let folderAngle = self.angle(folder, count: slots.count, folderAngle: nil)
        let position = remainder(angle - folderAngle, 2 * .pi) / WheelGeometry.childStep(count: count) + Double(count - 1) / 2
        return min(max(Int(position.rounded()), 0), count - 1)
    }

    @ViewBuilder private func gaps(_ count: Int, folderID: UUID?, folderAngle: Double?, radius: Double) -> some View {
        if drag == nil, model.canAddSlot(to: folderID) {
            // 輪では最後のすき間が最初とつながり、扇では両端にも足せる
            ForEach(folderID == nil ? Array(1...max(count, 1)) : Array(0...count), id: \.self) { index in
                let gap = Gap(folderID: folderID, index: index)
                let middle = (angle(index - 1, count: count, folderAngle: folderAngle)
                    + angle(index, count: count, folderAngle: folderAngle)) / 2
                if hovered == gap {
                    Circle()
                        .strokeBorder(.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .frame(width: 38, height: 38)
                        .position(point(angle(index, count: count + 1, folderAngle: folderAngle), radius))
                }
                RoundButton(title: "ここに項目を追加", symbol: "plus", color: .accentColor) {
                    hovered = nil
                    model.addSlot(to: folderID, at: index)
                }
                .onHover { isInside in
                    if isInside { hovered = gap } else if hovered == gap { hovered = nil }
                }
                .opacity(hovered == nil || hovered == gap ? 1 : 0)
                .position(point(middle, radius))
            }
        }
    }

    private var center: some View {
        VStack(spacing: 4) {
            if let slot = model.selectedSlot {
                SlotIcon(slot: slot, appIconSize: 36)
                    .font(.system(size: 26))
                Text(slot.label)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if slot.opensDial {
                    Text("外でダイヤル").font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 80)
        .allowsHitTesting(false)
    }
}

/// 外へ押し出すとダイヤルになる項目の印
private struct DialMark: View {
    let isRaised: Bool

    var body: some View {
        ZStack {
            ForEach(-2..<3) { i in
                Circle()
                    .frame(width: 4, height: 4)
                    .offset(y: -(isRaised ? 181 : 168))
                    .rotationEffect(.degrees(Double(i) * 3.5))
            }
        }
        .foregroundStyle(.secondary)
        .help("外へ押し出すとダイヤルになります")
    }
}

private struct RoundButton: View {
    let title: String
    let symbol: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(color, in: .circle)
                .overlay { Circle().strokeBorder(.white.opacity(0.6), lineWidth: 0.8) }
                // 見た目より少し広く押せるようにする
                .padding(4)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}

private extension Slot {
    var opensDial: Bool {
        switch action {
        case .clipboardHistory, .suggestions: true
        case .openFile(let path): Dial.isBrowsable(path)
        default: false
        }
    }
}
