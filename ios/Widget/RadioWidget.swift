import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct RustyTrackerWidgets: WidgetBundle {
    var body: some Widget { RadioWidget() }
}

struct RadioWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RadioAttributes.self) { context in
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(context.state.station, systemImage: "radio").font(.caption).foregroundStyle(Theme.effect)
                    SongName(state: context.state)
                    SongTime(state: context.state)
                }
                Buttons(state: context.state)
            }
            .padding()
            .activityBackgroundTint(Theme.shade)
            .activitySystemActionForegroundColor(Theme.note)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { SongName(state: context.state) }
                DynamicIslandExpandedRegion(.trailing) { Buttons(state: context.state) }
                DynamicIslandExpandedRegion(.bottom) { SongTime(state: context.state) }
            } compactLeading: {
                Image(systemName: "radio").foregroundStyle(Theme.effect)
            } compactTrailing: {
                Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill").foregroundStyle(Theme.volume)
            } minimal: {
                Image(systemName: "radio").foregroundStyle(Theme.effect)
            }
        }
    }
}

private struct SongName: View {
    let state: RadioAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(state.title).font(.headline).foregroundStyle(Theme.note)
            Text(state.artist).font(.subheadline).foregroundStyle(Theme.instrument)
        }
        .lineLimit(1)
    }
}

private struct SongTime: View {
    let state: RadioAttributes.ContentState

    var body: some View {
        Group {
            if state.isPlaying {
                // Moves by itself, without the app.
                ProgressView(timerInterval: state.time, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
            } else {
                ProgressView(value: state.progress)
            }
        }
        .tint(Theme.volume)
    }
}

private struct Buttons: View {
    let state: RadioAttributes.ContentState

    var body: some View {
        HStack(spacing: 4) {
            Button(intent: ReplayRadioSong()) {
                Image(systemName: "backward.fill").frame(width: 36, height: 36)
            }
            .disabled(!state.canGoBack)
            .opacity(state.canGoBack ? 1 : 0.4)
            .accessibilityLabel("Previous song")
            Button(intent: PlayOrPauseRadio()) {
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill").frame(width: 36, height: 36)
            }
            .accessibilityLabel(state.isPlaying ? "Pause" : "Play")
            Button(intent: SkipRadioSong()) {
                Image(systemName: "forward.fill").frame(width: 36, height: 36)
            }
            .accessibilityLabel("Next song")
        }
        .buttonStyle(.plain)
        .font(.title3)
        .foregroundStyle(Theme.note)
    }
}
