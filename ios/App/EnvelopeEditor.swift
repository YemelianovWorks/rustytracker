import SwiftUI

/// Draws an envelope. A tap adds a point or picks one, and a drag moves it.
struct EnvelopeEditor: View {
    let player: Player
    let kind: SongEditor.EnvelopeKind
    let isWide: Bool

    @State private var picked: Int?
    /// The envelope while a point is dragged; it is written at the end.
    @State private var dragged: SongEditor.Envelope?
    /// Keeps the time axis still during a drag.
    @State private var draggedSpan: Int?

    private static let reach: CGFloat = 28
    /// Sliders end where trackers end; more means the note stops at once.
    private static let slowestFadeouts = 0...4096

    var body: some View {
        let envelope = dragged ?? player.read { $0.envelope(kind, of: $1) } ?? .init()
        let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            graph(envelope)
            ScrollView { controls(envelope).padding(8) }
                .frame(maxWidth: isWide ? 360 : .infinity, maxHeight: isWide ? .infinity : 150)
        }
        // Undo can take points away.
        .onChange(of: envelope.points.count) { if let picked, picked >= envelope.points.count { self.picked = nil } }
        .onChange(of: kind) { picked = nil }
    }

    /// The ticks on screen, with room to add a point at the end.
    private func span(_ envelope: SongEditor.Envelope) -> Int {
        draggedSpan ?? max((envelope.points.last?.tick ?? 0) * 5 / 4, 64)
    }

    private func graph(_ envelope: SongEditor.Envelope) -> some View {
        GeometryReader { area in
            let span = span(envelope)
            // Points at the edges can still be touched.
            let frame = CGRect(origin: .zero, size: area.size).insetBy(dx: 14, dy: 14)
            Canvas { context, size in
                func place(_ point: SongEditor.Envelope.Point) -> CGPoint { Self.place(point, span, frame) }
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.ink))
                for part in 0...4 {
                    let y = frame.minY + frame.height * CGFloat(part) / 4
                    context.fill(Path(CGRect(x: frame.minX, y: y, width: frame.width, height: 1)), with: .color(Theme.chrome))
                }
                let points = envelope.points
                if let loop = envelope.loop {
                    let (start, end) = (place(points[loop.lowerBound]).x, place(points[loop.upperBound]).x)
                    context.fill(Path(CGRect(x: start, y: frame.minY, width: max(end - start, 1), height: frame.height)), with: .color(Theme.volume.opacity(0.2)))
                }
                if let sustain = envelope.sustain {
                    context.fill(Path(CGRect(x: place(points[sustain]).x - 0.5, y: frame.minY, width: 1, height: frame.height)), with: .color(Theme.effect))
                }
                var line = Path()
                line.addLines(points.map(place))
                context.stroke(line, with: .color(envelope.isOn ? Theme.instrument : Theme.light), lineWidth: 2)
                for (index, point) in points.enumerated() {
                    let place = place(point)
                    let dot = Path(ellipseIn: CGRect(x: place.x - 6, y: place.y - 6, width: 12, height: 12))
                    context.fill(dot, with: .color(index == picked ? Theme.cursor : envelope.isOn ? Theme.instrument : Theme.light))
                }
            }
            .contentShape(.rect)
            .onTapGesture { touch in
                if let near = nearest(to: touch, envelope, span, frame) { picked = near; return }
                var new = envelope
                // The first point always stands at the start.
                var point = Self.point(at: touch, span, frame)
                if new.points.isEmpty { point.tick = 0; new.isOn = true }
                if let index = new.add(point) { write(new); picked = index }
            }
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { drag in
                    if dragged == nil {
                        guard let near = nearest(to: drag.startLocation, envelope, span, frame) else { return }
                        picked = near
                        draggedSpan = span
                        dragged = envelope
                    }
                    if let picked { dragged?.move(picked, to: Self.point(at: drag.location, span, frame)) }
                }
                .onEnded { _ in
                    if let dragged { write(dragged) }
                    dragged = nil
                    draggedSpan = nil
                })
        }
        .accessibilityElement()
        .accessibilityLabel("Envelope")
        .accessibilityValue("\(envelope.points.count) points")
    }

    @ViewBuilder private func controls(_ envelope: SongEditor.Envelope) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                toggle("On", envelope.isOn, enabled: !envelope.points.isEmpty) { $0.isOn.toggle() }
                toggle("Sustain", picked != nil && envelope.sustain == picked) { $0.sustain = $0.sustain == picked ? nil : picked }
                    .accessibilityHint("Holds the note at the picked point")
                toggle("Loop from", picked != nil && envelope.loop?.lowerBound == picked) { new in
                    guard let picked else { return }
                    new.loop = picked...max(picked, new.loop?.upperBound ?? new.points.count - 1)
                }
                toggle("Loop to", picked != nil && envelope.loop?.upperBound == picked) { new in
                    guard let picked else { return }
                    new.loop = min(picked, new.loop?.lowerBound ?? 0)...picked
                }
            }
            .frame(height: 36)
            HStack(spacing: 0) {
                Text(picked.flatMap { envelope.points.indices.contains($0) ? "Tick \(envelope.points[$0].tick), value \(value(envelope.points[$0].value))" : nil }
                    ?? (envelope.points.isEmpty ? "Tap above to add a point" : "Pick a point to change it"))
                    .font(.footnote).foregroundStyle(Theme.light).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("point")
                Button("No loop", systemImage: "repeat") { change(envelope) { $0.loop = nil } }.disabled(envelope.loop == nil)
                Button("Remove point", systemImage: "trash") {
                    guard let picked else { return }
                    self.picked = nil
                    change(envelope) { $0.remove(picked) }
                }
                .disabled(picked == nil)
            }
            .frame(height: 32)
            if kind == .volume {
                let fadeout = player.read { $0.fadeout(of: $1) } ?? 0
                ValueSlider(name: "Fadeout", value: min(fadeout, Self.slowestFadeouts.upperBound), range: Self.slowestFadeouts,
                            text: { $0 == Self.slowestFadeouts.upperBound ? "At once" : "\($0)" }) { value in
                    let new = value == Self.slowestFadeouts.upperBound ? SongEditor.fadeoutAtOnce : value
                    player.editInstrument { $0.set(fadeout: new, of: $1) }
                }
            }
        }
    }

    private func toggle(_ name: String, _ isOn: Bool, enabled: Bool? = nil, _ change: @escaping (inout SongEditor.Envelope) -> Void) -> some View {
        Button { self.change(dragged ?? player.read { $0.envelope(kind, of: $1) } ?? .init(), change) } label: { Text(name).font(.footnote) }
            .buttonStyle(BevelButtonStyle(isOn: isOn, fills: true))
            .disabled(!(enabled ?? (picked != nil)))
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func value(_ value: Int) -> String {
        kind == .volume ? "\(value)" : value == 32 ? "middle" : value < 32 ? "left \(32 - value)" : "right \(value - 32)"
    }

    private func change(_ envelope: SongEditor.Envelope, _ change: (inout SongEditor.Envelope) -> Void) {
        var new = envelope
        change(&new)
        write(new)
    }

    private func write(_ envelope: SongEditor.Envelope) { player.editInstrument { $0.set(envelope, kind, of: $1) } }

    // MARK: Places

    private func nearest(to touch: CGPoint, _ envelope: SongEditor.Envelope, _ span: Int, _ frame: CGRect) -> Int? {
        func distance(_ index: Int) -> CGFloat {
            let place = Self.place(envelope.points[index], span, frame)
            return hypot(place.x - touch.x, place.y - touch.y)
        }
        return envelope.points.indices.min { distance($0) < distance($1) }.flatMap { distance($0) < Self.reach ? $0 : nil }
    }

    private static func place(_ point: SongEditor.Envelope.Point, _ span: Int, _ frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + frame.width * CGFloat(point.tick) / CGFloat(span),
                y: frame.maxY - frame.height * CGFloat(point.value) / CGFloat(SongEditor.Envelope.maxValue))
    }

    private static func point(at place: CGPoint, _ span: Int, _ frame: CGRect) -> SongEditor.Envelope.Point {
        .init(tick: max(Int(((place.x - frame.minX) / max(frame.width, 1) * CGFloat(span)).rounded()), 0),
              value: min(max(Int(((frame.maxY - place.y) / max(frame.height, 1) * CGFloat(SongEditor.Envelope.maxValue)).rounded()), 0), SongEditor.Envelope.maxValue))
    }
}
