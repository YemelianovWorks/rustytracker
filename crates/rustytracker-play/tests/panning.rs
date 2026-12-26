use rustytracker_core::{
    EffectCommand, Envelope, EnvelopePoint, FrequencyTable, Module, Note, Pattern, PatternCell,
    SampleData, SampleLoopKind,
};
use rustytracker_play::{
    MixerTrackControl, PlaybackMixerMode, PlaybackSettings, PlaybackState, PreviewVoice,
    EFFECT_PANNING,
};

fn sounding_module(panning: u8) -> Module {
    let mut module = Module::empty_with_channels(1).unwrap();
    module.patterns = vec![Pattern::new(4, 1, 2)];
    module.samples[0].data = SampleData::pcm16(vec![12_000; 128]);
    module.samples[0].length = 128;
    module.samples[0].loop_kind = SampleLoopKind::Forward;
    module.samples[0].loop_length = 128;
    module.samples[0].panning = panning;
    module.patterns[0]
        .set_cell(
            0,
            0,
            PatternCell {
                note: Note::Key(49),
                instrument: 1,
                ..PatternCell::default()
            },
        )
        .unwrap();
    module
}

#[test]
fn neutral_track_controls_preserve_hard_sample_panning_in_every_mixer() {
    for mode in PlaybackMixerMode::ALL {
        for pan in [0, 255] {
            let module = sounding_module(pan);
            let mut playback = PlaybackState::start_with_mixer_mode(&module, mode).unwrap();
            playback.set_track_controls(&[MixerTrackControl::default()]);
            let (left, right) = playback.render_raw_stereo_frame(&module, 44_100).unwrap();
            if pan == 0 {
                assert!(left > 0, "{mode:?}");
                assert_eq!(right, 0, "{mode:?}");
            } else {
                assert_eq!(left, 0, "{mode:?}");
                assert!(right > 0, "{mode:?}");
            }
        }
    }
}

#[test]
fn panning_effect_reaches_stereo_output() {
    let mut module = sounding_module(255);
    let mut cell = module.patterns[0].cell(0, 0).unwrap().clone();
    cell.effects[1] = EffectCommand {
        effect: EFFECT_PANNING,
        operand: 0,
    };
    module.patterns[0].set_cell(0, 0, cell).unwrap();
    let mut playback = PlaybackState::start(&module).unwrap();
    let (left, right) = playback.render_raw_stereo_frame(&module, 44_100).unwrap();
    assert!(left > 0);
    assert_eq!(right, 0);
}

#[test]
fn panning_envelope_reaches_stereo_output_after_tick_update() {
    let mut module = sounding_module(128);
    module.instruments[0].panning_envelope = Envelope {
        points: vec![EnvelopePoint { frame: 0, value: 0 }],
        point_count: 1,
        flags: 1,
        ..Envelope::default()
    };
    let mut playback = PlaybackState::start(&module).unwrap();
    let frames = playback
        .render_raw_stereo_pcm(&module, 44_100, 1_000)
        .unwrap();
    let (left, right) = frames[999];
    assert!(left > 0);
    assert_eq!(right, 0);
}

#[test]
fn track_pan_adjustment_is_relative_to_the_voice_pan() {
    let module = sounding_module(64);
    let mut playback = PlaybackState::start(&module).unwrap();
    playback.set_track_controls(&[MixerTrackControl {
        pan: 192,
        ..MixerTrackControl::default()
    }]);
    let frame = playback.render_raw_stereo_frame(&module, 44_100).unwrap();
    let centered = sounding_module(128);
    let mut reference = PlaybackState::start(&centered).unwrap();
    assert_eq!(
        frame,
        reference
            .render_raw_stereo_frame(&centered, 44_100)
            .unwrap()
    );
}

#[test]
fn instrument_preview_preserves_sample_panning() {
    let module = sounding_module(0);
    let mut preview = PreviewVoice::new();
    preview
        .note_on(&module, 1, 49, PlaybackSettings::default())
        .unwrap();
    let (left, right) = preview.render_stereo_frame(&module, 44_100).unwrap();
    assert!(left > 0);
    assert_eq!(right, 0);
}

#[test]
fn songs_on_amiga_periods_keep_the_panning_of_samples() {
    // 128 is the center, which leaves the first channel on the left like a MOD.
    for (panning, is_right) in [(255, true), (128, false)] {
        let mut module = sounding_module(panning);
        module.header.frequency_table = FrequencyTable::Amiga;
        let mut playback = PlaybackState::start(&module).unwrap();
        let (left, right) = playback.render_raw_stereo_frame(&module, 44_100).unwrap();
        assert_eq!(right > left, is_right, "{panning}: {left} {right}");
    }
}
