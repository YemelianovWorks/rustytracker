import SwiftUI

/// Shows a sample as a wave. Dragging over it selects the part to change.
struct SampleEditor: View {
    let player: Player
    let recorder: SampleRecorder
    @Binding var slot: Int
    let isWide: Bool

    @State private var selection: Range<Int>?
    /// The part on screen, or nil for all of it.
    @State private var zoom: Range<Int>?
    @State private var choosingFile = false
    @State private var problem: String?
    @State private var tool: SongEditor.SampleTool?
    @State private var makingWave = false
    /// Copying changes nothing the views observe.
    @State private var canPaste = false

    var body: some View {
        let sample = player.read { $0.sample(slot, of: $1) } ?? nil
        let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            VStack(spacing: 0) {
                if let sample {
                    let shown = zoom ?? 0..<sample.length
                    Waveform(player: player, slot: slot, sample: sample, shown: shown, selection: $selection).modifier(Tube())
                    Lamps(text: caption(sample), color: Theme.volume, dot: 1).padding(.horizontal, 6).frame(height: 20).modifier(Display())
                        .accessibilityIdentifier("sample")
                } else {
                    Text(recorder.isRecording ? "Recording" : "No sample yet. Load a sound or record one.")
                        .font(.panel(13, relativeTo: .footnote)).foregroundStyle(Theme.light)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).modifier(Display())
                        .accessibilityIdentifier("sample")
                }
                HStack(spacing: 0) { tools(sample) }.frame(height: 40)
            }
            if let sample {
                ScrollView { settings(sample).padding(8) }
                    .frame(maxWidth: isWide ? 360 : .infinity, maxHeight: isWide ? .infinity : 190)
            }
        }
        // The sample may have become shorter, by undo as well.
        .onChange(of: sample?.length) { selection = nil; zoom = nil }
        .sheet(item: $tool) { tool in
            SampleToolView(tool: tool, target: target(tool == .resample ? nil : selection)) { if let sample { apply(tool, $0, sample) } }
        }
        .sheet(isPresented: $makingWave) {
            WaveView(isNew: sample == nil, target: sample == nil ? "Makes a sample tuned to C-4." : target(selection)) { wave, cycles, length in
                let range = sample.map { selection ?? 0..<$0.length } ?? 0..<length
                player.editInstrument { $0.make(wave, cycles: cycles, in: range, slot, of: $1) }
            }
        }
        .onAppear { canPaste = player.read { editor, _ in editor.copiedFrames > 0 } ?? false }
        .onAppear { if !player.sampleSlots.contains(slot) { slot = player.sampleSlots.first ?? 0 } }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.audio]) { result in
            do { load(try result.get()) } catch { problem = error.localizedDescription }
        }
        .alert("The sound was not loaded", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func caption(_ sample: SongEditor.Sample) -> String {
        let name = player.read { $0.sampleName(slot, of: $1) } ?? ""
        let part = selection.map { "\($0.lowerBound)–\($0.upperBound) of " } ?? ""
        return "\(part)\(sample.length) frames \(name)"
    }

    private func target(_ range: Range<Int>?) -> String { range == nil ? "Changes the whole sample." : "Changes the selected part." }

    // MARK: Tools

    @ViewBuilder private func tools(_ sample: SongEditor.Sample?) -> some View {
        Group {
            Button("Load a sound", systemImage: "folder") { choosingFile = true }.buttonStyle(KeyStyle(fills: true))
                .disabled(recorder.isRecording)
            Button(recorder.isRecording ? "Stop recording" : "Record", systemImage: recorder.isRecording ? "stop.circle.fill" : "mic.fill", action: record)
                .buttonStyle(KeyStyle(isOn: recorder.isRecording, fills: true))
        }
        menu("Change sample", "wand.and.stars") {
            MenuKeys {
                Button("Copy", systemImage: "doc.on.doc") { if let sample { copy(sample) } }.disabled(sample == nil)
                Button("Paste", systemImage: "doc.on.clipboard") { paste(sample, mixing: false) }.disabled(!canPaste)
                Button("Mix in", systemImage: "arrow.triangle.merge") { paste(sample, mixing: true) }.disabled(!canPaste || sample == nil)
            }
            if let sample {
                if selection != nil {
                    MenuKeys {
                        Button("Keep only this", systemImage: "crop") { change(.crop, sample) }
                        Button("Cut out", systemImage: "scissors") { copy(sample); change(.cut, sample) }
                    }
                }
                MenuFold(title: "Loudness", image: "speaker.wave.2") {
                    Button("Normalize", systemImage: "waveform") { change(.normalize, sample) }
                    toolButton(.volume, "slider.horizontal.3", sample)
                    Button("Fade in", systemImage: "chevron.left") { change(.fadeIn, sample) }
                    Button("Fade out", systemImage: "chevron.right") { change(.fadeOut, sample) }
                    Button("Silence", systemImage: "speaker.slash") { change(.silence, sample) }
                }
                MenuFold(title: "Effects", image: "sparkles") {
                    toolButton(.lowPass, "line.diagonal.arrow", sample)
                    toolButton(.highPass, "line.diagonal", sample)
                    toolButton(.equalizer, "slider.vertical.3", sample)
                    toolButton(.echo, "dot.radiowaves.right", sample)
                    toolButton(.reverb, "building.columns", sample)
                    toolButton(.distortion, "bolt", sample)
                    toolButton(.center, "align.vertical.center", sample)
                }
                Button("Reverse", systemImage: "arrow.left.arrow.right") { change(.reverse, sample) }
                toolButton(.resample, "arrow.left.and.right", sample)
            }
            Button("Make a wave…", systemImage: "waveform.path") { makingWave = true }
        }
        .disabled(recorder.isRecording)
        if let sample {
            Group {
                menu("Loop", "repeat") {
                    MenuChoice(choices: [.none, .forward, .pingPong], chosen: Binding(get: { sample.loop }, set: { loop($0, sample, over: sample.loopRange) })) {
                        switch $0 {
                        case .none: "No loop"
                        case .forward: "Forward"
                        case .pingPong: "Back and forth"
                        }
                    }
                    if let selection {
                        Button("Loop the selection", systemImage: "repeat") { loop(sample.loop == .none ? .forward : sample.loop, sample, over: selection) }
                    }
                    if sample.loop == .forward { toolButton(.smoothLoop, "point.forward.to.point.capsulepath", sample) }
                }
                Button(zoom == nil ? "Zoom to selection" : "Show all", systemImage: zoom == nil ? "plus.magnifyingglass" : "minus.magnifyingglass") {
                    zoom = zoom == nil ? selection : nil
                }
                .buttonStyle(KeyStyle(isOn: zoom != nil, fills: true))
                .disabled(zoom == nil && selection == nil)
            }
            .disabled(recorder.isRecording)
        }
        let slots = player.sampleSlots
        if !slots.isEmpty {
            menu("Samples", "square.stack") {
                MenuChoice(choices: slots, chosen: Binding(get: { slot }, set: pick)) { slot in
                    "\(slot + 1) \(player.read { $0.sampleName(slot, of: $1) } ?? "")"
                }
                MenuLine()
                Group {
                    if let free = (0..<SongEditor.sampleSlots).first(where: { !slots.contains($0) }) {
                        Button("Add a sample", systemImage: "plus") { pick(free) }
                    }
                    if sample != nil {
                        Button("Remove this sample", systemImage: "trash", role: .destructive) {
                            player.editInstrument { $0.removeSample(slot, of: $1) }
                            pick(player.sampleSlots.first ?? 0)
                        }
                    }
                }
            }
            .disabled(recorder.isRecording)
        }
    }

    private func toolButton(_ tool: SongEditor.SampleTool, _ image: String, _ sample: SongEditor.Sample) -> some View {
        Button(tool.name + (tool.amounts.isEmpty ? "" : "…"), systemImage: image) {
            if tool.amounts.isEmpty { apply(tool, [], sample) } else { self.tool = tool }
        }
    }

    private func pick(_ new: Int) {
        slot = new
        selection = nil
        zoom = nil
    }

    private func menu(_ name: String, _ image: String, @ViewBuilder _ content: @escaping () -> some View) -> some View {
        PanelMenu(content: content) {
            Image(systemName: image).frame(maxWidth: .infinity, maxHeight: .infinity).modifier(Key())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    private func settings(_ sample: SongEditor.Sample) -> some View {
        VStack(spacing: 6) {
            ValueSlider(name: "Volume", value: sample.volume, range: 0...SongEditor.maxVolume) { value in set(sample) { $0.volume = value } }
            ValueSlider(name: "Panning", value: sample.panning, range: 0...255, text: { $0 == 128 ? "Middle" : $0 < 128 ? "L \(128 - $0)" : "R \($0 - 128)" }) { value in
                set(sample) { $0.panning = value }
            }
            ValueSlider(name: "Semitones", value: sample.relativeNote, range: -96...95, text: { String(format: "%+d", $0) }) { value in
                set(sample) { $0.relativeNote = value }
            }
            ValueSlider(name: "Finetune", value: sample.finetune, range: -128...127, text: { String(format: "%+d", $0) }) { value in
                set(sample) { $0.finetune = value }
            }
        }
        .disabled(recorder.isRecording)
    }

    // MARK: Changes

    private func set(_ sample: SongEditor.Sample, _ change: (inout SongEditor.Sample) -> Void) {
        var new = sample
        change(&new)
        player.editInstrument { $0.set(new, slot, of: $1) }
    }

    /// Changes the selection, or all of the sample.
    private func change(_ change: SongEditor.SampleChange, _ sample: SongEditor.Sample) {
        player.editInstrument { $0.change(slot, of: $1, change, in: selection ?? 0..<sample.length) }
    }

    private func apply(_ tool: SongEditor.SampleTool, _ amounts: [Int], _ sample: SongEditor.Sample) {
        player.editInstrument { $0.apply(tool, amounts, to: slot, of: $1, in: selection ?? 0..<sample.length) }
    }

    private func copy(_ sample: SongEditor.Sample) {
        canPaste = player.read { $0.copy(selection ?? 0..<sample.length, from: slot, of: $1) } ?? false
    }

    /// Replaces the selection, or goes to the end. Mixing starts at the
    /// selection, or at the start.
    private func paste(_ sample: SongEditor.Sample?, mixing: Bool) {
        let end = sample?.length ?? 0
        let place = selection ?? (mixing ? 0..<0 : end..<end)
        player.editInstrument { $0.paste(into: place, mixing: mixing, slot, of: $1) }
    }

    private func loop(_ loop: SongEditor.Sample.Loop, _ sample: SongEditor.Sample, over range: Range<Int>) {
        set(sample) {
            $0.loop = loop
            $0.loopRange = range.isEmpty ? selection ?? 0..<sample.length : range
        }
    }

    private func load(_ url: URL) {
        Task {
            do {
                let file = try await Task.detached { try SampleFile(url: url) }.value
                player.editInstrument { $0.load(file, into: slot, of: $1) }
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func record() {
        if recorder.isRecording {
            do {
                if let file = try recorder.finish() { player.editInstrument { $0.load(file, into: slot, of: $1) } }
            } catch {
                problem = error.localizedDescription
            }
            return
        }
        player.silence()
        Task {
            do { try await recorder.start() } catch { problem = error.localizedDescription }
        }
    }
}

private struct Waveform: View {
    let player: Player
    let slot: Int
    let sample: SongEditor.Sample
    let shown: Range<Int>
    @Binding var selection: Range<Int>?
    /// The end of the selection that stays where it is during a drag.
    @State private var anchor: Int?

    /// How near a drag must start to an end of the selection to move it.
    private static let reach: CGFloat = 22

    var body: some View {
        GeometryReader { area in
            let width = max(area.size.width, 1)
            ZStack(alignment: .topLeading) {
                Color.clear
                if sample.loop != .none { mark(sample.loopRange, width, strength: 0.10, dash: [3, 4]) }
                Wave(player: player, instrument: player.instrument, slot: slot, shown: shown)
                if let selection { mark(selection, width, strength: 0.22) }
            }
            .clipped()
            .contentShape(.rect)
            .onTapGesture { selection = nil }
            .gesture(DragGesture(minimumDistance: 6)
                .onChanged { drag in
                    let start = anchor ?? fixedEnd(for: drag.startLocation.x, width)
                    anchor = start
                    let end = frame(at: drag.location.x, width)
                    selection = start == end ? nil : min(start, end)..<max(start, end)
                }
                .onEnded { _ in anchor = nil })
        }
        .accessibilityElement()
        .accessibilityLabel("Waveform")
        .accessibilityValue(selection.map { "Selected \($0.count) of \(sample.length) frames" } ?? "Nothing selected")
    }

    /// A lit part with a line at either end.
    private func mark(_ range: Range<Int>, _ width: CGFloat, strength: Double, dash: [CGFloat] = []) -> some View {
        Canvas { context, size in
            context.band(place(of: range.lowerBound, width), place(of: range.upperBound, width), size.height, strength: strength, dash: dash)
        }
        .allowsHitTesting(false)
    }

    private func place(of frame: Int, _ width: CGFloat) -> CGFloat {
        CGFloat(frame - shown.lowerBound) / CGFloat(max(shown.count, 1)) * width
    }

    private func frame(at x: CGFloat, _ width: CGFloat) -> Int {
        shown.lowerBound + Int((min(max(x / width, 0), 1) * CGFloat(shown.count)).rounded())
    }

    private func fixedEnd(for x: CGFloat, _ width: CGFloat) -> Int {
        if let selection {
            if abs(place(of: selection.lowerBound, width) - x) < Self.reach { return selection.upperBound }
            if abs(place(of: selection.upperBound, width) - x) < Self.reach { return selection.lowerBound }
        }
        return frame(at: x, width)
    }
}

/// The wave alone, so that it is not measured again while a selection is dragged.
private struct Wave: View {
    let player: Player
    let instrument: Int
    let slot: Int
    let shown: Range<Int>

    /// The way of the beam: up and down through all that is played in each column.
    private static func path(_ peaks: [ClosedRange<Float>], _ height: CGFloat) -> [CGPoint] {
        let middle = height / 2, reach = middle - 8
        var points: [CGPoint] = []
        points.reserveCapacity(peaks.count * 2)
        for (x, peak) in peaks.enumerated() {
            let top = CGPoint(x: CGFloat(x) + 0.5, y: middle - CGFloat(peak.upperBound) * reach)
            let bottom = CGPoint(x: CGFloat(x) + 0.5, y: middle - CGFloat(peak.lowerBound) * reach)
            if bottom.y - top.y < 0.5 { points.append(top); continue }
            // The nearer end first.
            let last = points.last?.y ?? middle
            points += abs(last - top.y) < abs(last - bottom.y) ? [top, bottom] : [bottom, top]
        }
        return points
    }

    private var isLive: Bool { player.isPlaying || player.isPreviewing }

    var body: some View {
        GeometryReader { area in
            let columns = Int(area.size.width)
            let peaks = player.read { $0.peaks(slot, of: $1, in: shown, columns: columns) } ?? []
            let points = Self.path(peaks, area.size.height)
            Trace(points: points, strength: isLive ? 0.6 : 1, width: 1.3)
                .overlay { LiveBeam(player: player, slot: slot, shown: shown, points: points, isLive: isLive) }
        }
        .allowsHitTesting(false)
    }
}

/// The beam where the sample is being played, with what it passed still glowing.
private struct LiveBeam: View {
    let player: Player
    let slot: Int
    let shown: Range<Int>
    let points: [CGPoint]
    let isLive: Bool

    /// How long the phosphor glows on, in seconds.
    private static let glow = 0.12
    private static let parts = 6

    var body: some View {
        TimelineView(.animation(paused: !isLive)) { time in
            Canvas { context, size in
                // A canvas that does not use the time is not drawn again.
                _ = time.date
                guard isLive, !points.isEmpty else { return }
                for place in player.places(of: slot) {
                    let scale = size.width / CGFloat(max(shown.count, 1))
                    let x = CGFloat(place.frame - Double(shown.lowerBound)) * scale
                    let strength = 0.35 + 0.65 * min(place.level.squareRoot() * 1.4, 1)
                    let reach = CGFloat(place.speed * Self.glow) * scale
                    if reach > size.width * 1.5 {
                        // Too quick to follow: all of it glows, as on a real one.
                        context.beam(points, strength: strength, width: 2)
                        // A strobe shows it slowed down, one round a second.
                        let round = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
                        context.spot(points[min(Int(round * Double(points.count)), points.count - 1)], isPicked: false, strength: strength)
                        continue
                    }
                    for part in 0..<Self.parts {
                        let (from, to) = (x - reach * CGFloat(part + 1) / CGFloat(Self.parts), x - reach * CGFloat(part) / CGFloat(Self.parts))
                        context.beam(points.filter { $0.x >= from - 1 && $0.x <= to + 1 }, strength: strength * (1 - Double(part) / Double(Self.parts)), width: 2)
                    }
                    if let spot = points.min(by: { abs($0.x - x) < abs($1.x - x) }), (0...size.width).contains(x) {
                        context.spot(spot, isPicked: false, strength: strength)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
