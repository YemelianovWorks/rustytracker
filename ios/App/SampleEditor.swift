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

    var body: some View {
        let sample = player.read { $0.sample(slot, of: $1) } ?? nil
        let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            VStack(spacing: 0) {
                if let sample {
                    let shown = zoom ?? 0..<sample.length
                    Waveform(player: player, slot: slot, sample: sample, shown: shown, selection: $selection)
                    Text(caption(sample)).font(.caption2.monospaced()).foregroundStyle(Theme.light).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).frame(height: 20)
                        .accessibilityIdentifier("sample")
                } else {
                    Text(recorder.isRecording ? "Recording" : "No sample yet. Load a sound or record one.")
                        .font(.footnote).foregroundStyle(Theme.light)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.ink)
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

    // MARK: Tools

    @ViewBuilder private func tools(_ sample: SongEditor.Sample?) -> some View {
        Group {
            Button("Load a sound", systemImage: "folder") { choosingFile = true }.buttonStyle(BevelButtonStyle(fills: true))
                .disabled(recorder.isRecording)
            Button(recorder.isRecording ? "Stop recording" : "Record", systemImage: recorder.isRecording ? "stop.circle.fill" : "mic.fill", action: record)
                .buttonStyle(BevelButtonStyle(isOn: recorder.isRecording, fills: true))
        }
        if let sample {
            Group {
                menu("Change sample", "wand.and.stars") {
                    Button("Normalize", systemImage: "waveform") { change(.normalize, sample) }
                    Button("Fade in", systemImage: "chevron.left") { change(.fadeIn, sample) }
                    Button("Fade out", systemImage: "chevron.right") { change(.fadeOut, sample) }
                    Button("Reverse", systemImage: "arrow.left.arrow.right") { change(.reverse, sample) }
                    Button("Silence", systemImage: "speaker.slash") { change(.silence, sample) }
                    if selection != nil {
                        ControlGroup {
                            Button("Keep only this", systemImage: "crop") { change(.crop, sample) }
                            Button("Cut out", systemImage: "scissors") { change(.cut, sample) }
                        }
                    }
                }
                menu("Loop", "repeat") {
                    Picker("Loop", selection: Binding(get: { sample.loop }, set: { loop($0, sample, over: sample.loopRange) })) {
                        Text("No loop").tag(SongEditor.Sample.Loop.none)
                        Text("Forward").tag(SongEditor.Sample.Loop.forward)
                        Text("Back and forth").tag(SongEditor.Sample.Loop.pingPong)
                    }
                    if let selection {
                        Button("Loop the selection", systemImage: "repeat") { loop(sample.loop == .none ? .forward : sample.loop, sample, over: selection) }
                    }
                }
                Button(zoom == nil ? "Zoom to selection" : "Show all", systemImage: zoom == nil ? "plus.magnifyingglass" : "minus.magnifyingglass") {
                    zoom = zoom == nil ? selection : nil
                }
                .buttonStyle(BevelButtonStyle(isOn: zoom != nil, fills: true))
                .disabled(zoom == nil && selection == nil)
            }
            .disabled(recorder.isRecording)
        }
        let slots = player.sampleSlots
        if !slots.isEmpty {
            menu("Samples", "square.stack") {
                Picker("Samples", selection: Binding(get: { slot }, set: pick)) {
                    ForEach(slots, id: \.self) { slot in Text("\(slot + 1) \(player.read { $0.sampleName(slot, of: $1) } ?? "")").tag(slot) }
                }
                Section {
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

    private func pick(_ new: Int) {
        slot = new
        selection = nil
        zoom = nil
    }

    private func menu(_ name: String, _ image: String, @ViewBuilder _ content: () -> some View) -> some View {
        Menu(content: content) {
            Image(systemName: image).frame(maxWidth: .infinity, maxHeight: .infinity).modifier(Bevel())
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
                Theme.ink
                if sample.loop != .none { mark(sample.loopRange, Theme.volume, width) }
                Wave(player: player, instrument: player.instrument, slot: slot, shown: shown)
                if let selection { mark(selection, Theme.cursor, width) }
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

    /// A tinted part with a line at either end.
    private func mark(_ range: Range<Int>, _ color: Color, _ width: CGFloat) -> some View {
        let (start, end) = (place(of: range.lowerBound, width), place(of: range.upperBound, width))
        return color.opacity(0.22)
            .overlay(alignment: .leading) { color.frame(width: 1) }
            .overlay(alignment: .trailing) { color.frame(width: 1) }
            .frame(width: max(end - start, 1))
            .offset(x: start)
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

    var body: some View {
        GeometryReader { area in
            let columns = Int(area.size.width)
            let peaks = player.read { $0.peaks(slot, of: $1, in: shown, columns: columns) } ?? []
            Canvas { context, size in
                let middle = size.height / 2
                var line = Path()
                for (x, peak) in peaks.enumerated() {
                    let top = middle - CGFloat(peak.upperBound) * middle
                    let bottom = middle - CGFloat(peak.lowerBound) * middle
                    line.move(to: CGPoint(x: CGFloat(x) + 0.5, y: min(top, middle - 0.5)))
                    line.addLine(to: CGPoint(x: CGFloat(x) + 0.5, y: max(bottom, middle + 0.5)))
                }
                context.stroke(line, with: .color(Theme.instrument))
            }
        }
        .allowsHitTesting(false)
    }
}
