use rustytracker_core::{
    Envelope, EnvelopePoint, Instrument, InstrumentName, Module, Sample, SampleData,
    SampleLoopKind, SampleName, Vibrato,
};
use rustytracker_xm::{
    parse_xi_instrument, parse_xm_module, write_xi_instrument, write_xm_module, XmParseError,
};

/// Two samples, the second for the upper half of the keys.
fn song() -> Module {
    let mut module = Module::empty();
    let first = module.samples.len();
    module.samples.push(Sample {
        name: SampleName::new("Low"),
        length: 4,
        loop_start: 1,
        loop_length: 2,
        loop_kind: SampleLoopKind::PingPong,
        finetune: -7,
        relative_note: 12,
        data: SampleData::pcm16(vec![0, 1_000, -30_000, 30_000]),
        ..Sample::default()
    });
    module.samples.push(Sample {
        name: SampleName::new("High"),
        length: 3,
        loop_start: 0,
        panning: 200,
        data: SampleData::pcm8(vec![-128, 127, 5]),
        ..Sample::default()
    });
    let mut instrument = Instrument::empty_without_instrument_samples();
    instrument.name = InstrumentName::new("Two voices");
    instrument.sample_slots[0] = Some(first);
    instrument.sample_slots[1] = Some(first + 1);
    for (key, sample) in instrument.note_sample_map.iter_mut().enumerate() {
        *sample = Some(first + usize::from(key >= 48));
    }
    instrument.volume_envelope = Envelope {
        points: vec![
            EnvelopePoint {
                frame: 0,
                value: 256,
            },
            EnvelopePoint {
                frame: 30,
                value: 0,
            },
        ],
        point_count: 2,
        flags: 1,
        ..Envelope::default()
    };
    instrument.vibrato = Vibrato {
        waveform: 2,
        sweep: 40,
        depth: 16,
        rate: 24,
    };
    instrument.volume_fadeout = 600;
    module.instruments = vec![instrument];
    module
}

#[test]
fn the_header_is_where_other_programs_look_for_it() {
    let module = song();
    let bytes = write_xi_instrument(&module, &module.instruments[0]).unwrap();
    assert_eq!(&bytes[..21], b"Extended Instrument: ");
    assert_eq!(&bytes[21..31], b"Two voices");
    assert_eq!(bytes[43], 0x1a);
    assert_eq!(bytes[64..66], [0x02, 0x01]);
    // The keys, then the first point of the volume envelope.
    assert_eq!((bytes[66 + 47], bytes[66 + 48]), (0, 1));
    assert_eq!(bytes[162..166], [0, 0, 64, 0]);
    // Vibrato, with the depth halved, and fadeout.
    assert_eq!(bytes[268..274], [2, 40, 8, 24, 44, 1]);
    assert_eq!(bytes[296..298], [2, 0]);
    // 8 bytes of 16 bit frames, then 3 of 8 bits, after two headers.
    assert_eq!(bytes[298..302], [8, 0, 0, 0]);
    assert_eq!(bytes.len(), 298 + 2 * 40 + 8 + 3);
}

#[test]
fn an_instrument_comes_back_as_an_xm_file_would_bring_it_back() {
    let module = song();
    let bytes = write_xi_instrument(&module, &module.instruments[0]).unwrap();
    let (instrument, samples) = parse_xi_instrument(&bytes).unwrap();
    assert_eq!(instrument.vibrato, module.instruments[0].vibrato);
    assert_eq!(instrument.volume_fadeout, 600);
    assert_eq!(instrument.note_sample_map[47], Some(0));
    assert_eq!(instrument.note_sample_map[48], Some(1));
    assert_eq!(
        samples[0].data,
        module.samples[module.samples.len() - 2].data
    );
    assert_eq!(samples[0].loop_kind, SampleLoopKind::PingPong);
    assert_eq!((samples[0].loop_start, samples[0].loop_length), (1, 2));

    let xm = parse_xm_module(&write_xm_module(&module).unwrap()).unwrap();
    assert_eq!(instrument, xm.instruments[0]);
    assert_eq!(samples, xm.samples);
}

#[test]
fn an_empty_instrument_makes_a_whole_file() {
    let mut module = Module::empty();
    let mut instrument = Instrument::empty_without_instrument_samples();
    instrument.name = InstrumentName::new("Nothing");
    module.instruments = vec![instrument];
    let bytes = write_xi_instrument(&module, &module.instruments[0]).unwrap();
    assert_eq!(bytes.len(), 298);
    let (read, samples) = parse_xi_instrument(&bytes).unwrap();
    assert_eq!(read.name.as_str(), "Nothing");
    assert!(samples.iter().all(|sample| *sample == Sample::default()));
}

#[test]
fn other_and_damaged_files_are_refused() {
    let module = song();
    let good = write_xi_instrument(&module, &module.instruments[0]).unwrap();
    assert_eq!(
        parse_xi_instrument(b"Extended Module: "),
        Err(XmParseError::InvalidSignature)
    );
    for length in 0..good.len() {
        assert!(parse_xi_instrument(&good[..length]).is_err(), "{length}");
    }
    let mut other_version = good.clone();
    other_version[64] = 1;
    assert_eq!(
        parse_xi_instrument(&other_version),
        Err(XmParseError::UnsupportedVersion(0x0101))
    );
    // Whatever a header says, reading it must not panic.
    for index in 0..298 + 80 {
        for value in [0, 1, 0x7f, 0xff] {
            let mut broken = good.clone();
            broken[index] = value;
            let _ = parse_xi_instrument(&broken);
        }
    }
}
