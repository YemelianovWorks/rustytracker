//! FastTracker effects, and what songs of every format need of them.

use rustytracker_core::{
    EffectCommand, Module, Pattern, EDITOR_PATTERN_CHANNELS, SAMPLE_DEFAULT_PANNING,
};

/// Higher speeds would set the tempo in an XM.
pub(crate) const MAX_SPEED: u8 = 0x1f;
pub(crate) const MAX_VOLUME: u8 = 64;
pub(crate) const LOW: u8 = 0x0f;
/// Just off the center, which would mean the panning of a MOD channel.
pub(crate) const PAN_CENTER: u8 = 0x7f;
/// As in the volume column of an XM.
pub(crate) const PAN_NIBBLE_SCALE: u8 = 16;

pub(crate) const PORTAMENTO_UP: u8 = 0x01;
pub(crate) const PORTAMENTO_DOWN: u8 = 0x02;
pub(crate) const TONE_PORTAMENTO: u8 = 0x03;
pub(crate) const VIBRATO: u8 = 0x04;
pub(crate) const TONE_PORTAMENTO_VOLUME_SLIDE: u8 = 0x05;
pub(crate) const VIBRATO_VOLUME_SLIDE: u8 = 0x06;
pub(crate) const TREMOLO: u8 = 0x07;
pub(crate) const PANNING: u8 = 0x08;
pub(crate) const SAMPLE_OFFSET: u8 = 0x09;
pub(crate) const VOLUME_SLIDE: u8 = 0x0a;
pub(crate) const POSITION_JUMP: u8 = 0x0b;
pub(crate) const VOLUME: u8 = 0x0c;
pub(crate) const PATTERN_BREAK: u8 = 0x0d;
pub(crate) const SPEED_OR_TEMPO: u8 = 0x0f;
pub(crate) const GLOBAL_VOLUME: u8 = 0x10;
pub(crate) const GLOBAL_VOLUME_SLIDE: u8 = 0x11;
pub(crate) const PAN_SLIDE: u8 = 0x19;
/// What OpenMPT writes for `Yxx`.
pub(crate) const PANBRELLO: u8 = 0x22;
/// What OpenMPT writes for `Zxx`. The engine only follows it in instruments with a filter.
pub(crate) const FILTER: u8 = 0x23;
pub(crate) const MULTI_RETRIG: u8 = 0x1b;
pub(crate) const TREMOR: u8 = 0x1d;
pub(crate) const ARPEGGIO: u8 = 0x20;
pub(crate) const FINE_PORTAMENTO_UP: u8 = 0x31;
pub(crate) const FINE_PORTAMENTO_DOWN: u8 = 0x32;
pub(crate) const GLISSANDO: u8 = 0x33;
pub(crate) const VIBRATO_WAVE: u8 = 0x34;
pub(crate) const FINETUNE: u8 = 0x35;
pub(crate) const PATTERN_LOOP: u8 = 0x36;
pub(crate) const TREMOLO_WAVE: u8 = 0x37;
pub(crate) const FINE_VOLUME_UP: u8 = 0x3a;
pub(crate) const FINE_VOLUME_DOWN: u8 = 0x3b;
pub(crate) const CUT_NOTE: u8 = 0x3c;
pub(crate) const DELAY_NOTE: u8 = 0x3d;
pub(crate) const PATTERN_DELAY: u8 = 0x3e;
pub(crate) const EXTRA_FINE_PORTAMENTO_UP: u8 = 0x41;
pub(crate) const EXTRA_FINE_PORTAMENTO_DOWN: u8 = 0x42;
pub(crate) const ENVELOPES: u8 = rustytracker_core::INTERNAL_EFFECT_ENVELOPES;
pub(crate) const SOUND_CONTROL: u8 = rustytracker_core::INTERNAL_EFFECT_SOUND_CONTROL;

/// The engine's own: the note before goes on in the background. The high half of
/// the operand says which older notes end, the low half what becomes of this one.
pub(crate) const KEEP_NOTE: u8 = 0xf0;
pub(crate) const KEEP_RELEASED: u8 = 0x01;
pub(crate) const KEEP_CHECK_SHIFT: u8 = 4;
pub(crate) const KEEP_RELEASES_SAME: u8 = 0x40;

pub(crate) const NONE: EffectCommand = EffectCommand {
    effect: 0,
    operand: 0,
};

pub(crate) fn command(effect: u8, operand: u8) -> EffectCommand {
    EffectCommand { effect, operand }
}

/// Fine slides do not work together with other effects.
pub(crate) fn plain_slide(high: u8, low: u8) -> u8 {
    match (high, low) {
        (up, 0) => up << 4,
        (0, down) => down,
        (_, LOW) | (LOW, _) => 0,
        (_, down) => down,
    }
}

/// The panning for one of 16 places.
pub(crate) fn pan(nibble: u8) -> u8 {
    // An XM reads the last place as the edge.
    match nibble {
        LOW => u8::MAX,
        _ => off_center(nibble * PAN_NIBBLE_SCALE),
    }
}

/// The very center would mean the panning of a MOD channel.
pub(crate) fn off_center(pan: u8) -> u8 {
    if pan == SAMPLE_DEFAULT_PANNING {
        PAN_CENTER
    } else {
        pan
    }
}

/// After a loop, an XM starts the next pattern at the row the loop started at.
/// A break in the last row prevents that.
pub(crate) fn leave_loops(pattern: &mut Pattern) {
    let last = pattern.rows() - 1;
    let effects = |row: u16| -> Vec<EffectCommand> {
        let cells = (0..pattern.channels()).filter_map(|channel| pattern.cell(channel, row).ok());
        cells.map(|cell| cell.effects[1]).collect()
    };
    let loops = (1..last).any(|row| effects(row).contains(&command(PATTERN_LOOP, 0)));
    let is_flow = |effect: &EffectCommand| {
        matches!(effect.effect, PATTERN_LOOP | PATTERN_BREAK | POSITION_JUMP)
    };
    if !loops || effects(last).iter().any(is_flow) {
        return;
    }
    if let Some(channel) = effects(last).iter().position(|effect| *effect == NONE) {
        let channel = channel as u16;
        let mut cell = pattern
            .cell(channel, last)
            .expect("the channel exists")
            .clone();
        cell.effects[1] = command(PATTERN_BREAK, 0);
        pattern
            .set_cell(channel, last, cell)
            .expect("the channel exists");
    }
}

/// From 64 steps to 255, so that XM files keep it exactly.
pub(crate) fn volume_255(volume: u8) -> u8 {
    let volume = u32::from(volume.min(MAX_VOLUME));
    ((volume * 261_120 + 65_535) >> 16) as u8
}

/// An XM always starts at full volume, so a song that does not says so in its
/// first row, in a channel of its own if the others are taken.
pub(crate) fn set_global_volume(module: &mut Module, volume: u8) {
    if volume >= MAX_VOLUME {
        return;
    }
    let first = usize::from(module.orders[0]);
    let channels = module.header.channel_count;
    let cell = |channel| module.patterns[first].cell(channel, 0).ok();
    let sets_volume = |channel| cell(channel).is_some_and(|c| c.effects[1].effect == GLOBAL_VOLUME);
    if (0..channels).any(sets_volume) {
        return;
    }
    let is_free = |channel: &u16| cell(*channel).is_some_and(|cell| cell.effects[1] == NONE);
    let free = (0..channels).find(is_free);
    let channel = match free {
        Some(channel) => channel,
        None if channels < EDITOR_PATTERN_CHANNELS => {
            for pattern in &mut module.patterns {
                pattern
                    .insert_channel(channels)
                    .expect("there is room for a channel");
            }
            module.header.channel_count += 1;
            channels
        }
        None => {
            module.header.main_volume = volume_255(volume).into();
            return;
        }
    };
    let pattern = &mut module.patterns[first];
    let mut cell = pattern
        .cell(channel, 0)
        .expect("the channel exists")
        .clone();
    cell.effects[1] = command(GLOBAL_VOLUME, volume_255(volume));
    pattern
        .set_cell(channel, 0, cell)
        .expect("the channel exists");
}
