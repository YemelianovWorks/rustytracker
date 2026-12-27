import SwiftUI

enum SaveFormat { case xm, mod, wav }

/// The whole tracker on one screen. Wide screens get the positions beside the
/// pattern and all tools in one row.
struct TrackerView: View {
    let player: Player
    let song: Song
    let openSongs: () -> Void
    let openSettings: () -> Void
    let openInstrument: () -> Void
    let save: (SaveFormat) -> Void

    @State private var octave = 4
    @State private var showsInput = true
    @AppStorage("showsScopes") private var showsScopes = true

    var body: some View {
        GeometryReader { area in
            let isWide = area.size.width >= 600
            let isShort = area.size.height < 500
            VStack(spacing: 0) {
                if isWide {
                    HStack(spacing: 0) { files; title; transport; status }.frame(height: isShort ? 36 : 44)
                } else {
                    HStack(spacing: 0) { files; title }.frame(height: 44)
                    HStack(spacing: 0) { transport; status }.frame(height: 40)
                    OrderList(player: player, axis: .horizontal).frame(height: 36)
                }
                // A phone on its side has no height to spare.
                if showsScopes, !isShort {
                    ScopesView(player: player, song: song).frame(height: ScopesView.height(channels: song.channels))
                }
                HStack(spacing: 0) {
                    if isWide { OrderList(player: player, axis: .vertical).frame(width: 74) }
                    PatternView(player: player, channels: song.channels)
                }
                if isWide {
                    HStack(spacing: 0) { HStack(spacing: 0) { sound }.frame(width: area.size.width * 0.45); editing }.frame(height: isShort ? 36 : 44)
                } else {
                    HStack(spacing: 0) { sound }.frame(height: 40)
                    HStack(spacing: 0) { editing }.frame(height: 40)
                }
                if showsInput {
                    InputPanel(player: player, octave: octave, octaves: min(max(Int(area.size.width / 308), 1), 4))
                        .frame(height: isShort ? 108 : 170)
                }
            }
        }
        .background { Chassis() }
        .modifier(MenuHost())
        .foregroundStyle(Theme.note)
        .buttonStyle(KeyStyle())
        .defersSystemGestures(on: .bottom)
    }

    // MARK: Top

    private var files: some View {
        Group {
            Button("Songs", systemImage: "music.note.list", action: openSongs)
            Button("Song settings", systemImage: "slider.horizontal.3", action: openSettings)
            PanelMenu {
                Button("Save as XM", systemImage: "square.and.arrow.down") { save(.xm) }
                Button("Save as MOD", systemImage: "square.and.arrow.down") { save(.mod) }
                Button("Export as WAV", systemImage: "waveform") { save(.wav) }
            } label: {
                Image(systemName: "square.and.arrow.down").frame(width: 44).frame(maxHeight: .infinity).modifier(Key())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Save or export")
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 0) {
            Lamps(text: song.title.isEmpty ? "Untitled" : song.title, color: Theme.effect)
                .accessibilityIdentifier("title")
            Lamps(text: "\(song.format), \(song.channels) channels\(player.hasUnsavedChanges ? ", Edited" : "")",
                  color: player.hasUnsavedChanges ? Theme.cursor : Theme.volume, dot: 1, number: 301)
                .accessibilityIdentifier("details")
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .modifier(Display())
    }

    private var transport: some View {
        Group {
            Button("Stop", systemImage: "stop.fill") { player.stop() }
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                if player.isPlaying { player.pause() } else { player.play() }
            }
            .buttonStyle(KeyStyle(isOn: player.isPlaying, minWidth: 56))
            RepeatMenu(player: player)
        }
    }

    private var status: some View {
        HStack(spacing: 10) {
            reading("Pos", String(format: "%02X/%02X", player.cursor.order, song.orders))
                .accessibilityLabel("Position \(player.cursor.order + 1) of \(song.orders)")
                .accessibilityIdentifier("position")
            reading("Row", String(format: "%02X", player.cursor.row))
                .accessibilityLabel("Row \(player.cursor.row)")
                .accessibilityIdentifier("row")
            reading("BPM", "\(player.tempo.bpm)")
            reading("Spd", "\(player.tempo.speed)")
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .modifier(Display())
    }

    private func reading(_ name: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(name).font(.panel(10, relativeTo: .caption2)).foregroundStyle(Theme.light).fixedSize()
            Segments(text: value, color: Theme.volume).equatable()
        }
        .accessibilityElement()
        .accessibilityLabel("\(name) \(value)")
        .accessibilityAddTraits(.isStaticText)
    }

    // MARK: Tools

    @ViewBuilder private var sound: some View {
        @Bindable var player = player
        PanelMenu {
            MenuChoice(choices: Array(1...max(player.instruments.count, 1)), chosen: $player.instrument) { player.instrumentLabel($0) }
        } label: {
            Lamps(text: player.instrumentLabel(player.instrument), color: Theme.instrument)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(Display())
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Instrument")
        .accessibilityValue(player.instrumentLabel(player.instrument))
        Button("Edit instrument", systemImage: "waveform", action: openInstrument)
        NumberControl(name: "Oct", spokenName: "Octave", value: $octave, range: 0...7)
        NumberControl(name: "Add", spokenName: "Rows to move after a note", value: $player.step, range: 0...16)
    }

    @ViewBuilder private var editing: some View {
        fill(Button("Undo", systemImage: "arrow.uturn.backward") { player.undo() }.disabled(!player.canUndo))
        fill(Button("Redo", systemImage: "arrow.uturn.forward") { player.redo() }.disabled(!player.canRedo))
        fill(Button("Left", systemImage: "arrowtriangle.left.fill") { player.moveField(by: -1) }.buttonRepeatBehavior(.enabled))
        fill(Button("Up", systemImage: "arrowtriangle.up.fill") { player.moveCursor(row: player.cursor.row - 1) }.buttonRepeatBehavior(.enabled))
        fill(Button("Down", systemImage: "arrowtriangle.down.fill") { player.moveCursor(row: player.cursor.row + 1) }.buttonRepeatBehavior(.enabled))
        fill(Button("Right", systemImage: "arrowtriangle.right.fill") { player.moveField(by: 1) }.buttonRepeatBehavior(.enabled))
        BlockMenu(player: player)
        fill(Button("Note off", systemImage: "nosign") { player.enter(note: SongEditor.noteOff) })
        fill(Button("Erase", systemImage: "delete.left") { player.erase() })
        fill(Button(showsInput ? "Hide keyboard" : "Show keyboard", systemImage: "pianokeys") { showsInput.toggle() }
            .buttonStyle(KeyStyle(isOn: showsInput, minWidth: 28, fills: true)))
    }

    /// Shares the width of the row evenly.
    private func fill(_ button: some View) -> some View {
        button.buttonStyle(KeyStyle(minWidth: 28, fills: true)).font(.panel(13, relativeTo: .footnote))
    }
}

/// A number with a button on either side.
private struct NumberControl: View {
    let name: String
    let spokenName: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack(spacing: 0) {
            Button("Less", systemImage: "minus") { value -= 1 }.disabled(value == range.lowerBound)
            HStack(spacing: 3) {
                Text(name).font(.panel(10, relativeTo: .caption2)).foregroundStyle(Theme.light).fixedSize()
                Segments(text: String(format: "%2d", value), color: Theme.effect, height: 14).equatable()
            }
                .frame(width: 46)
                .frame(maxHeight: .infinity)
                .modifier(Display())
            Button("More", systemImage: "plus") { value += 1 }.disabled(value == range.upperBound)
        }
        .buttonStyle(KeyStyle(minWidth: 30))
        .font(.panel(13, relativeTo: .footnote))
        .accessibilityElement()
        .accessibilityLabel(spokenName)
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            value = min(max(value + (direction == .increment ? 1 : -1), range.lowerBound), range.upperBound)
        }
    }
}

/// What follows the last row.
private struct RepeatMenu: View {
    @Bindable var player: Player

    var body: some View {
        PanelMenu {
            MenuChoice(choices: Song.Repeat.allCases, chosen: $player.repeats, name: name)
        } label: {
            Image(systemName: icon(player.repeats))
                .foregroundStyle(player.repeats == .off ? Theme.note : Theme.engraving)
                .frame(width: 40)
                .frame(maxHeight: .infinity)
                .modifier(Key(isOn: player.repeats != .off))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Repeat")
        .accessibilityValue(name(player.repeats))
    }

    private func name(_ repeats: Song.Repeat) -> String {
        switch repeats {
        case .off: "Play once"
        case .song: "Repeat song"
        case .pattern: "Repeat this pattern"
        }
    }

    private func icon(_ repeats: Song.Repeat) -> String {
        switch repeats {
        case .off: "arrow.right.to.line"
        case .song: "repeat"
        case .pattern: "repeat.1"
        }
    }
}

/// What can be done with a block of cells, or with whole rows.
private struct BlockMenu: View {
    let player: Player
    @State private var tool: NoteTool?

    var body: some View {
        PanelMenu {
            // The three used most share a row, so the menu fits a phone on its side.
            MenuKeys {
                Button("Cut", systemImage: "scissors") { player.cutBlock() }.disabled(player.block == nil)
                Button("Copy", systemImage: "doc.on.doc") { player.copyBlock() }.disabled(player.block == nil)
                Button("Paste", systemImage: "doc.on.clipboard") { player.paste() }.disabled(!player.canPaste)
            }
            if player.block == nil {
                Button("Mark from here", systemImage: "selection.pin.in.out") { player.startBlock() }
                Button("Mark channel", systemImage: "rectangle.portrait") { player.mark(.channel) }
                Button("Mark pattern", systemImage: "rectangle") { player.mark(.pattern) }
            } else {
                Button("Unmark", systemImage: "xmark") { player.unmark() }
                Button("Clear block", systemImage: "eraser") { player.clearBlock() }
                MenuFold(title: "Transpose", image: "arrow.up.arrow.down") {
                    Button("Octave up") { player.transposeBlock(by: 12) }
                    Button("Semitone up") { player.transposeBlock(by: 1) }
                    Button("Semitone down") { player.transposeBlock(by: -1) }
                    Button("Octave down") { player.transposeBlock(by: -12) }
                }
            }
            MenuFold(title: "Tools", image: "wand.and.stars") {
                Button("Transpose…", systemImage: "arrow.up.arrow.down") { tool = .transpose }
                Button("Change instrument…", systemImage: "arrow.triangle.swap") { tool = .instrument }
                Button("Fade volume…", systemImage: "speaker.wave.2") { tool = .fade }
                Button("Fill in steps", systemImage: "stairs") { player.fillBlock() }.disabled(player.block == nil)
            }
            MenuFold(title: "Rows", image: "list.number") {
                Button("Insert row", systemImage: "arrow.down.to.line") { player.insertRow() }
                Button("Delete row", systemImage: "arrow.up.to.line") { player.deleteRow() }
            }
            MenuFold(title: "Channels", image: "rectangle.split.3x1") { ChannelButtons(player: player, channel: player.cursor.channel) }
        } label: {
            Image(systemName: player.block == nil ? "selection.pin.in.out" : "rectangle.dashed.badge.record")
                .font(.panel(13, relativeTo: .footnote))
                .foregroundStyle(player.block == nil ? Theme.note : Theme.engraving)
                .frame(minWidth: 28, maxWidth: .infinity, maxHeight: .infinity)
                .modifier(Key(isOn: player.block != nil))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Block")
        .sheet(item: $tool) { NoteToolView(player: player, tool: $0) }
    }
}

/// The order the patterns are played in: position and pattern number.
private struct OrderList: View {
    let player: Player
    let axis: Axis.Set
    @State private var askingForLength = false
    @State private var showsDisc = false
    @State private var length = ""

    var body: some View {
        let layout = axis == .vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ScrollViewReader { scroll in
                ScrollView(axis, showsIndicators: false) {
                    if axis == .vertical { LazyVStack(spacing: 0) { positions } } else { LazyHStack(spacing: 0) { positions } }
                }
                .onChange(of: player.cursor.order, initial: true) { scroll.scrollTo(player.cursor.order, anchor: .center) }
            }
            .modifier(Display())
            Button("Song disc", systemImage: "opticaldisc") { showsDisc = true }
                .buttonStyle(KeyStyle(minWidth: 38, fills: axis == .vertical))
                .frame(height: axis == .vertical ? 34 : nil)
            menu
        }
        .sheet(isPresented: $showsDisc) { DiscView(player: player) }
        .asks("Pattern length", "From 1 to 256 rows. Rows past the end are deleted.", when: $askingForLength,
              field: .init(name: "Rows", text: $length, keyboard: .numberPad),
              answers: [.cancel, .init(title: "Change") {
                  if let rows = Int(length), SongEditor.patternLengths.contains(rows) {
                      player.set(rows: rows)
                  } else {
                      player.errorMessage = "A pattern has 1 to 256 rows."
                  }
              }])
    }

    private func cells(_ order: Int, _ pattern: Int, _ isCurrent: Bool) -> DotCells {
        var cells = DotCells(columns: 5)
        cells.add(String(format: "%02X", order), isCurrent ? .note : .faint)
        cells.addGap()
        cells.add(String(format: "%02X", pattern), .effect)
        return cells
    }

    private var positions: some View {
        ForEach(Array(player.orderPatterns.enumerated()), id: \.offset) { order, pattern in
            let isCurrent = order == player.cursor.order
            Button { player.jump(to: order) } label: {
                DotText(cells: cells(order, pattern, isCurrent), dot: 4 / 3, number: 200 + order)
                    .frame(maxWidth: .infinity)
                    .frame(width: 62)
                    .frame(height: axis == .vertical ? 28 : 34)
                    .background(isCurrent ? Theme.playing : .clear)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Position \(order + 1), pattern \(pattern)")
            .id(order)
        }
    }

    private var menu: some View {
        PanelMenu {
            Button("Add empty pattern", systemImage: "plus") { player.addPattern(copying: false) }
            Button("Add copy of pattern", systemImage: "plus.square.on.square") { player.addPattern(copying: true) }
            Button("Repeat pattern", systemImage: "repeat") { player.repeatPattern() }
            MenuLine()
            Button("Use next pattern", systemImage: "chevron.right") { player.changePattern(by: 1) }
            Button("Use previous pattern", systemImage: "chevron.left") { player.changePattern(by: -1) }
            MenuFold(title: "Pattern length: \(player.pattern.rows.count)", image: "arrow.up.and.down") {
                ForEach([16, 32, 48, 64, 96, 128, 256], id: \.self) { rows in
                    Button("\(rows) rows") { player.set(rows: rows) }.disabled(rows == player.pattern.rows.count)
                }
                Button("Twice as long, spread out") { player.stretchPattern(longer: true) }
                    .disabled(player.pattern.rows.count * 2 > SongEditor.patternLengths.upperBound)
                Button("Half as long, every other row") { player.stretchPattern(longer: false) }
                    .disabled(player.pattern.rows.count < 2)
                Button("Other…") {
                    length = "\(player.pattern.rows.count)"
                    askingForLength = true
                }
            }
            MenuLine()
            Button("Remove position", systemImage: "trash", role: .destructive) { player.removePosition() }
                .disabled(player.orderPatterns.count == 1)
        } label: {
            Image(systemName: "ellipsis")
                .frame(maxWidth: axis == .vertical ? .infinity : 44, maxHeight: axis == .vertical ? 34 : .infinity)
                .modifier(Key())
        }
        .buttonStyle(.plain)
        .disabled(player.isPlaying)
        .accessibilityLabel("Change positions")
    }
}
