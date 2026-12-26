import SwiftUI

/// The stations.
struct RadioView: View {
    let open: (NextSong) -> Void

    var body: some View {
        List {
            Section {
                ForEach(Station.allCases) { station in
                    Button { open(.radio(station)) } label: { Label(station.rawValue, systemImage: station.symbol) }
                }
            } footer: {
                Text("Plays random songs from Modland without a break. It has no genres, so most stations go by the names of songs.")
            }
        }
        .navigationTitle("Radio")
    }
}

/// What the radio plays, above everything else while it is on.
struct RadioBar: View {
    let radio: Radio
    let player: Player

    var body: some View {
        if let station = radio.station {
            HStack(spacing: 0) {
                HStack(spacing: 8) {
                    if radio.isChanging { ProgressView().controlSize(.small) } else { Image(systemName: station.symbol).foregroundStyle(Theme.effect) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(radio.pick?.name ?? "Finding a song…").font(.footnote.bold()).foregroundStyle(Theme.note)
                        Text([station.rawValue, radio.pick?.info.artist].compactMap(\.self).joined(separator: ": "))
                            .font(.caption2).foregroundStyle(Theme.instrument)
                    }
                    .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .modifier(Bevel())
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("radio")
                Button("Next song", systemImage: "forward.fill") { radio.next() }.disabled(radio.isChanging)
                Button("Turn off the radio", systemImage: "xmark") { radio.turnOff(); player.pause() }
            }
            .buttonStyle(BevelButtonStyle(minWidth: 44))
            .frame(height: 38)
            .background(Theme.shade)
        }
    }
}
