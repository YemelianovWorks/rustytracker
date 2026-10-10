use rustytracker_core::{
    EffectCommand, Envelope, EnvelopePoint, Module, Note, Pattern, PatternCell, SampleData,
    SampleLoopKind,
};
use rustytracker_play::{MixerTrackControl, PlaybackState};
fn module() -> Module {
    let mut m = Module::empty_with_channels(2).unwrap();
    m.patterns = vec![Pattern::new(8, 2, 2)];
    for (index, amplitude) in [(0, 6000), (16, 12000)] {
        let s = &mut m.samples[index];
        s.data = SampleData::pcm16(vec![amplitude; 128]);
        s.length = 128;
        s.loop_kind = SampleLoopKind::Forward;
        s.loop_length = 128;
    }
    m.instruments[1].volume_envelope = Envelope {
        points: vec![
            EnvelopePoint {
                frame: 0,
                value: 256,
            },
            EnvelopePoint {
                frame: 20,
                value: 128,
            },
        ],
        point_count: 2,
        flags: 1,
        ..Default::default()
    };
    for (row, note, instrument) in [(0, 49, 1), (1, 55, 2)] {
        m.patterns[0]
            .set_cell(
                0,
                row,
                PatternCell {
                    note: Note::Key(note),
                    instrument,
                    effects: vec![
                        EffectCommand::default(),
                        EffectCommand {
                            effect: 12,
                            operand: 48,
                        },
                    ],
                },
            )
            .unwrap();
    }
    m
}
#[test]
fn muted_and_solo_excluded_tracks_restore_current_voice_state() {
    for solo in [false, true] {
        let m = module();
        let mut reference = PlaybackState::start(&m).unwrap();
        let mut gated = reference.clone();
        gated.set_track_controls(&[
            MixerTrackControl {
                muted: !solo,
                ..Default::default()
            },
            MixerTrackControl {
                solo,
                ..Default::default()
            },
        ]);
        for _ in 0..6000 {
            reference.render_raw_stereo_frame(&m, 44100).unwrap();
            assert_eq!(gated.render_raw_stereo_frame(&m, 44100).unwrap(), (0, 0));
        }
        gated.set_track_controls(&[MixerTrackControl::default(); 2]);
        for _ in 0..1000 {
            assert_eq!(
                gated.render_raw_stereo_frame(&m, 44100).unwrap(),
                reference.render_raw_stereo_frame(&m, 44100).unwrap()
            );
        }
        assert_eq!(gated.channels()[0].sample_index, Some(16));
    }
}

#[test]
fn stopped_and_disarmed_tracks_do_not_restore_muted_voice_state() {
    for control in [
        MixerTrackControl {
            stopped: true,
            ..Default::default()
        },
        MixerTrackControl {
            armed: false,
            ..Default::default()
        },
    ] {
        let module = module();
        let mut playback = PlaybackState::start(&module).unwrap();
        playback.set_track_controls(&[control, MixerTrackControl::default()]);
        for _ in 0..6000 {
            assert_eq!(
                playback.render_raw_stereo_frame(&module, 44100).unwrap(),
                (0, 0)
            );
        }
        playback.set_track_controls(&[MixerTrackControl::default(); 2]);
        for _ in 0..1000 {
            assert_eq!(
                playback.render_raw_stereo_frame(&module, 44100).unwrap(),
                (0, 0)
            );
        }
    }
}
