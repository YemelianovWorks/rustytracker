import SwiftUI
import UniformTypeIdentifiers

/// Changes the picked instrument: its sample, envelopes and vibrato, with a
/// piano to hear it.
struct InstrumentView: View {
    enum Page: String, CaseIterable { case sample = "Sample", keys = "Keys", volume = "Volume", panning = "Panning", vibrato = "Vibrato" }

    let player: Player
    @State private var page = Page.sample
    /// The sample that is changed or given keys.
    @State private var slot = 0
    @State private var octave = 4
    @State private var recorder = SampleRecorder()
    @State private var newName: String?
    @State private var isDeleting = false
    @State private var choosingFile = false
    @State private var fileToSave: InstrumentFile?
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GeometryReader { area in
            let isWide = area.size.width >= 600
            let isShort = area.size.height < 500
            VStack(spacing: 0) {
                if isWide {
                    HStack(spacing: 0) { done; picker; pages.frame(width: 330); tools }.frame(height: isShort ? 36 : 44)
                } else {
                    HStack(spacing: 0) { done; picker; tools }.frame(height: 44)
                    HStack(spacing: 0) { pages }.frame(height: 40)
                }
                Group {
                    switch page {
                    case .sample: SampleEditor(player: player, recorder: recorder, slot: $slot, isWide: isWide)
                    case .keys: KeyMapEditor(player: player, slot: $slot, isWide: isWide)
                    case .volume: EnvelopeEditor(player: player, kind: .volume, isWide: isWide)
                    case .panning: EnvelopeEditor(player: player, kind: .panning, isWide: isWide)
                    case .vibrato: VibratoEditor(player: player, isWide: isWide)
                    }
                }
                // Another instrument starts without the selection of this one.
                .id(player.instrument)
                .frame(maxHeight: .infinity)
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        Button("Octave up", systemImage: "chevron.up") { octave += 1 }.disabled(octave == 7)
                        Text("\(octave)").font(.caption.monospaced()).frame(height: 24)
                        Button("Octave down", systemImage: "chevron.down") { octave -= 1 }.disabled(octave == 0)
                    }
                    Piano(octave: octave, octaves: min(max(Int(area.size.width / 308), 1), 4), enter: { _ in }, press: player.press, letGo: player.letGo)
                        .disabled(recorder.isRecording)
                }
                .frame(height: isShort ? 96 : 150)
            }
        }
        .background(Theme.shade)
        .foregroundStyle(Theme.note)
        .buttonStyle(BevelButtonStyle())
        .preferredColorScheme(.dark)
        .tint(Theme.instrument)
        .defersSystemGestures(on: .bottom)
        .onDisappear { recorder.cancel() }
        .onChange(of: player.instrument) { slot = player.sampleSlots.first ?? 0 }
        .alert("Rename instrument", isPresented: Binding(get: { newName != nil }, set: { if !$0 { newName = nil } })) {
            TextField("Name", text: Binding(get: { newName ?? "" }, set: { newName = $0 }))
            Button("Rename") { [newName] in player.editInstrument { $0.renameInstrument($1, to: newName ?? "") } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this instrument?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { player.editInstrument { $0.deleteInstrument($1) } }
        } message: {
            Text("Its notes stay in the patterns without an instrument.")
        }
        // The engine says whether a file is an instrument, as with songs.
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data]) { result in
            do { try player.loadInstrument(result.get()) } catch { problem = error.localizedDescription }
        }
        .fileExporter(isPresented: Binding(get: { fileToSave != nil }, set: { if !$0 { fileToSave = nil } }),
                      document: fileToSave, contentType: .xiInstrument, defaultFilename: fileName) { result in
            if case .failure(let error) = result { problem = error.localizedDescription }
        }
        .alert("Something went wrong", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    private var name: String {
        player.instruments.indices.contains(player.instrument - 1) ? player.instruments[player.instrument - 1] : ""
    }

    private var fileName: String {
        let name = name.replacing("/", with: "-").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Instrument \(player.instrument)" : name
    }

    private var done: some View {
        Button { dismiss() } label: { Text("Done").font(.subheadline.bold()) }.buttonStyle(BevelButtonStyle(minWidth: 56))
    }

    private var picker: some View {
        @Bindable var player = player
        return Menu {
            Picker("Instrument", selection: $player.instrument) {
                ForEach(player.instruments.indices, id: \.self) { Text(player.instrumentLabel($0 + 1)).tag($0 + 1) }
            }
        } label: {
            Text(player.instrumentLabel(player.instrument))
                .font(.footnote.monospaced())
                .foregroundStyle(Theme.instrument)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .modifier(Bevel())
        }
        .buttonStyle(.plain)
        .disabled(recorder.isRecording)
        .accessibilityLabel("Instrument")
        .accessibilityValue(player.instrumentLabel(player.instrument))
    }

    private var pages: some View {
        HStack(spacing: 0) {
            ForEach(Page.allCases, id: \.self) { choice in
                Button { page = choice } label: { Text(choice.rawValue).font(.footnote) }
                    .buttonStyle(BevelButtonStyle(isOn: page == choice, fills: true))
                    .accessibilityAddTraits(page == choice ? .isSelected : [])
            }
        }
        .disabled(recorder.isRecording)
    }

    private var tools: some View {
        Group {
            Button("Undo", systemImage: "arrow.uturn.backward") { player.undo() }.disabled(!player.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward") { player.redo() }.disabled(!player.canRedo)
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                if player.isPlaying { player.pause() } else { player.play() }
            }
            Menu {
                Button("New instrument", systemImage: "plus") { player.addInstrument() }
                Button("Copy to a new instrument", systemImage: "plus.square.on.square") { player.duplicateInstrument() }
                Menu("Swap number with", systemImage: "arrow.up.arrow.down") {
                    ForEach(player.instruments.indices.filter { $0 + 1 != player.instrument }, id: \.self) { index in
                        Button(player.instrumentLabel(index + 1)) { player.swapInstrument(with: index + 1) }
                    }
                }
                Button("Rename", systemImage: "pencil") { newName = name }
                Section {
                    Button("Replace with XI file", systemImage: "folder") { choosingFile = true }
                    Button("Save as XI file", systemImage: "square.and.arrow.down") {
                        do { fileToSave = InstrumentFile(data: try player.xi()) } catch { problem = error.localizedDescription }
                    }
                }
                Button("Delete", systemImage: "trash", role: .destructive) { isDeleting = true }.disabled(player.instruments.count < 2)
            } label: {
                Image(systemName: "ellipsis").frame(width: 44).frame(maxHeight: .infinity).modifier(Bevel())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Change instruments")
        }
        .disabled(recorder.isRecording)
    }
}

extension UTType {
    static let xiInstrument = UTType(importedAs: "works.yemelianov.rustytracker.xi")
}

/// An XI file on its way to where the user wants it.
struct InstrumentFile: FileDocument {
    static let readableContentTypes: [UTType] = [.xiInstrument]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// A named slider with a button for one step on either side. The value is
/// written when the slider is let go, so a drag is one step to undo.
struct ValueSlider: View {
    let name: String
    let value: Int
    let range: ClosedRange<Int>
    var text: (Int) -> String = { "\($0)" }
    /// The value under the finger, and nil at the end.
    var whileDragging: (Int?) -> Void = { _ in }
    let set: (Int) -> Void
    @State private var dragged: Double?

    var body: some View {
        let shown = dragged.map { Int($0) } ?? value
        HStack(spacing: 6) {
            Text(name).font(.footnote).frame(width: 76, alignment: .leading)
            Button("Less \(name)", systemImage: "minus") { set(max(value - 1, range.lowerBound)) }.disabled(value <= range.lowerBound)
            Slider(value: Binding(get: { dragged ?? Double(min(max(value, range.lowerBound), range.upperBound)) }, set: { dragged = $0; whileDragging(Int($0)) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: 1) { isDragging in
                guard !isDragging, let end = dragged else { return }
                dragged = nil
                whileDragging(nil)
                set(Int(end))
            }
            .accessibilityLabel(name)
            .accessibilityValue(text(shown))
            Button("More \(name)", systemImage: "plus") { set(min(value + 1, range.upperBound)) }.disabled(value >= range.upperBound)
            Text(text(shown)).font(.footnote.monospaced()).frame(width: 58, alignment: .trailing)
        }
        .buttonStyle(BevelButtonStyle(minWidth: 32))
        .frame(height: 32)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}
