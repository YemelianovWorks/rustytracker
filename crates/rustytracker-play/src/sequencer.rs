use rustytracker_core::{Module, Note, PatternCell};

use crate::channel::{note_delay_ticks, PlaybackChannelState};
use crate::cursor::{row_cells, PLAYBACK_FIRST_ORDER_INDEX, PLAYBACK_FIRST_ROW};
use crate::effects::{
    RowTick, EFFECT_GLOBAL_VOLUME, EFFECT_GLOBAL_VOLUME_SLIDE, EFFECT_MEMORY_REUSE_OPERAND,
    EFFECT_PATTERN_DELAY, EFFECT_PATTERN_LOOP,
};
use crate::error::PlaybackResult;
use crate::filter::FilterSettings;
use crate::{PlaybackClock, PlaybackPosition, TickAdvance};
use crate::{
    EFFECT_PATTERN_BREAK, EFFECT_POSITION_JUMP, EFFECT_SET_SPEED_BPM, SPEED_BPM_THRESHOLD,
};

const GLOBAL_VOLUME_SLIDE_SCALE: u8 = 4;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SequencerCommand {
    Trigger {
        channel: u16,
        sample_index: usize,
        instrument_index: usize,
        note: Note,
        instrument: u8,
        volume: u8,
        panning: u8,
        period: u32,
        offset: Option<usize>,
    },
    Update {
        channel: u16,
        sample_index: Option<usize>,
        volume: u8,
        panning: u8,
        period: u32,
        /// Added to `period`, in 256ths.
        period_offset: i32,
        volume_envelope_val: u16,
        panning_envelope_val: u16,
        fadeout_volume: u32,
        keyon: bool,
        filter: Option<FilterSettings>,
    },
    Stop {
        channel: u16,
    },
}

impl SequencerCommand {
    /// Brings a voice up to date with its channel, at a volume of its own.
    pub(crate) fn update(channel: &PlaybackChannelState, volume: u8) -> Self {
        Self::Update {
            channel: channel.channel,
            sample_index: channel.sample_index,
            volume,
            panning: channel.panning,
            period: channel.period,
            period_offset: channel.period_offset,
            volume_envelope_val: channel.volume_envelope_val,
            panning_envelope_val: channel.panning_envelope_val,
            fadeout_volume: channel.fadeout_volume,
            keyon: channel.keyon,
            filter: channel.filter_settings,
        }
    }
}

/// Order targets past the end of the song go to the restart position. Files can
/// store an invalid restart position, in which case the song restarts at order 0.
fn order_or_restart(module: &Module, order_index: usize) -> usize {
    let order_count = module.orders.len();
    if order_index < order_count {
        return order_index;
    }

    let restart = usize::from(module.header.restart_position);
    if restart < order_count {
        restart
    } else {
        PLAYBACK_FIRST_ORDER_INDEX
    }
}

/// What follows the last row of the song, or of the pattern being played.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum Repeat {
    /// The song plays once.
    #[default]
    Off,
    /// The song goes on from its restart position.
    Song,
    /// The pattern starts again, whatever position it jumps or breaks to.
    Pattern,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Sequencer {
    pub clock: PlaybackClock,
    pub channels: Vec<PlaybackChannelState>,
    pub song_ended: bool,
    pub global_volume: u8,
    pub global_volume_slide_memory: u8,
    /// Ticks the current row still lasts after its normal end (`EEx`).
    pub pattern_delay_ticks: u16,
    /// Ticks since the current row began, counting on during a pattern delay.
    pub row_tick: u16,
    /// Row on which FT2 starts the next pattern after a finished pattern loop.
    pub next_pattern_row: Option<u16>,
    /// Takes effect from the next row on.
    pub repeat: Repeat,
}

impl Sequencer {
    pub fn start_with_config(module: &Module) -> PlaybackResult<Self> {
        Self::start_from(module, PlaybackClock::start(module)?)
    }

    pub(crate) fn start_from(module: &Module, clock: PlaybackClock) -> PlaybackResult<Self> {
        let channels = row_cells(module, clock.position(module)?)?
            .map(|(channel, _)| PlaybackChannelState::empty(channel))
            .collect();
        let mut seq = Self {
            clock,
            channels,
            song_ended: false,
            global_volume: module.header.main_volume.min(u16::from(u8::MAX)) as u8,
            global_volume_slide_memory: EFFECT_MEMORY_REUSE_OPERAND,
            pattern_delay_ticks: 0,
            row_tick: 0,
            next_pattern_row: None,
            repeat: Repeat::Off,
        };
        seq.trigger_current_row(module)?;
        Ok(seq)
    }

    /// Advances one tick; `commands` then describes its effect on the mixer.
    pub fn advance_tick(&mut self, module: &Module) -> PlaybackResult<TickAdvance> {
        if self.song_ended {
            return Ok(TickAdvance::SongEnd);
        }

        // Reset transient flags
        for ch in &mut self.channels {
            ch.triggered = None;
            ch.retriggered = false;
            ch.stopped = false;
        }

        let advance = if self.row_is_held() {
            self.pattern_delay_ticks -= 1;
            TickAdvance::SameRow
        } else {
            self.clock.advance_tick(module)?
        };
        match advance {
            TickAdvance::NextRow => self.trigger_current_row(module)?,
            TickAdvance::NextOrder => {
                for channel in &mut self.channels {
                    channel.pattern_loop_start = 0;
                    channel.pattern_loop_count = 0;
                }
                self.trigger_current_row(module)?;
            }
            TickAdvance::SameRow => {
                self.row_tick = self.row_tick.saturating_add(1);
                self.process_tick(module)?;
            }
            TickAdvance::SongEnd => {
                self.song_ended = true;
            }
        }

        Ok(advance)
    }

    /// Mixer commands of the current tick. Yielding them one by one keeps the
    /// audio callback from allocating a list on every tick.
    pub fn commands(&self) -> impl Iterator<Item = SequencerCommand> + '_ {
        self.channels
            .iter()
            .flat_map(|channel| {
                [
                    self.channel_command(channel),
                    self.retrigger_update(channel),
                ]
            })
            .flatten()
    }

    /// A trigger starts the voice with fresh envelopes. After a retrigger they
    /// may already be fading, so the voice gets their real values right away.
    fn retrigger_update(&self, channel: &PlaybackChannelState) -> Option<SequencerCommand> {
        (channel.retriggered && channel.active).then(|| self.update_command(channel))
    }

    fn update_command(&self, channel: &PlaybackChannelState) -> SequencerCommand {
        SequencerCommand::update(channel, self.scaled_channel_volume(channel.volume))
    }

    fn channel_command(&self, channel: &PlaybackChannelState) -> Option<SequencerCommand> {
        if channel.stopped {
            Some(SequencerCommand::Stop {
                channel: channel.channel,
            })
        } else if let Some(offset) = channel.triggered {
            Some(SequencerCommand::Trigger {
                channel: channel.channel,
                sample_index: channel.sample_index?,
                instrument_index: channel.instrument_index?,
                note: channel.note,
                instrument: channel.instrument,
                volume: self.scaled_channel_volume(channel.volume),
                panning: channel.panning,
                period: channel.period,
                offset,
            })
        } else if channel.active {
            Some(self.update_command(channel))
        } else {
            None
        }
    }

    pub fn generate_initial_commands(&self) -> Vec<SequencerCommand> {
        let mut commands = Vec::new();
        for channel in &self.channels {
            if channel.active {
                if let (Some(sample_index), Some(instrument_index)) =
                    (channel.sample_index, channel.instrument_index)
                {
                    commands.push(SequencerCommand::Trigger {
                        channel: channel.channel,
                        sample_index,
                        instrument_index,
                        note: channel.note,
                        instrument: channel.instrument,
                        volume: self.scaled_channel_volume(channel.volume),
                        panning: channel.panning,
                        period: channel.period,
                        offset: if channel.sample_frame > 0 {
                            Some(channel.sample_frame)
                        } else {
                            None
                        },
                    });
                    // A filter already shapes the first tick.
                    if channel.filter_settings.is_some() {
                        commands.push(self.update_command(channel));
                    }
                }
            }
        }
        commands
    }

    /// A pattern delay keeps the row going after its last normal tick.
    fn row_is_held(&self) -> bool {
        self.pattern_delay_ticks > 0
            && self.clock.tick().saturating_add(1) >= self.clock.timing().ticks_per_row()
    }

    fn is_last_tick(&self) -> bool {
        self.pattern_delay_ticks == 0
            && self.clock.tick().saturating_add(1) >= self.clock.timing().ticks_per_row()
    }

    fn process_tick(&mut self, module: &Module) -> PlaybackResult<()> {
        let tick = self.row_tick;
        let speed = self.clock.timing().ticks_per_row();
        let is_last = self.is_last_tick();
        let repeats_row = tick >= speed && tick.is_multiple_of(speed);

        // A note delayed past the end of the row is never played.
        let cell_starts =
            |channel: &PlaybackChannelState| channel.note_delay == Some(tick) && tick < speed;
        if self.channels.iter().any(cell_starts) {
            let cells = row_cells(module, self.clock.position(module)?)?;
            for (channel, (_, cell)) in self.channels.iter_mut().zip(cells) {
                let starts_cell = cell_starts(channel);
                if starts_cell {
                    channel.apply_cell(module, cell)?;
                }
                channel.process_tick_effects(
                    module,
                    RowTick {
                        tick,
                        starts_cell,
                        repeats_row,
                        speed,
                        is_last,
                    },
                );
            }
        } else {
            for channel in &mut self.channels {
                channel.process_tick_effects(
                    module,
                    RowTick {
                        tick,
                        starts_cell: false,
                        repeats_row,
                        speed,
                        is_last,
                    },
                );
            }
        }
        self.process_global_effects(tick);
        Ok(())
    }

    /// Runs the row's `E6x` commands. Returns the row to go back to, if any.
    fn process_pattern_loops<'a>(
        &mut self,
        module: &Module,
        row: u16,
        cells: impl Iterator<Item = (u16, &'a PatternCell)>,
    ) -> Option<u16> {
        let mut loop_row = None;
        for (channel, cell) in cells {
            let channel = &mut self.channels[usize::from(channel)];
            for effect in &cell.effects {
                if effect.effect != EFFECT_PATTERN_LOOP {
                    continue;
                }
                if effect.operand == 0 {
                    channel.pattern_loop_start = row;
                } else if channel.pattern_loop_count == effect.operand {
                    if !module.header.is_mod {
                        self.next_pattern_row = Some(channel.pattern_loop_start);
                    }
                    channel.pattern_loop_start = 0;
                    channel.pattern_loop_count = 0;
                } else {
                    channel.pattern_loop_count += 1;
                    loop_row = Some(channel.pattern_loop_start);
                }
            }
        }
        loop_row
    }

    fn trigger_current_row(&mut self, module: &Module) -> PlaybackResult<()> {
        let position = self.clock.position(module)?;
        let cells = row_cells(module, position)?;
        let mut requested_order = None;
        let mut requested_row = None;
        let mut row_repeats = 0;

        for (_, cell) in cells.clone() {
            for effect in &cell.effects {
                if effect.effect == EFFECT_SET_SPEED_BPM {
                    if effect.operand == 0 {
                        self.song_ended = true;
                    } else if effect.operand < SPEED_BPM_THRESHOLD {
                        self.clock.set_tick_speed(u16::from(effect.operand))?;
                    } else {
                        self.clock.set_bpm(u16::from(effect.operand))?;
                    }
                } else if effect.effect == EFFECT_POSITION_JUMP {
                    requested_order = Some(usize::from(effect.operand));
                } else if effect.effect == EFFECT_PATTERN_BREAK {
                    let bcd = effect.operand;
                    let row = u16::from(bcd >> 4) * 10 + u16::from(bcd & 0x0f);
                    requested_row = Some(row);
                } else if effect.effect == EFFECT_PATTERN_DELAY {
                    row_repeats = u16::from(effect.operand);
                }
            }
        }

        if requested_order.is_some() || requested_row.is_some() {
            if self.repeat == Repeat::Pattern {
                requested_order = Some(position.order_index);
                requested_row = None;
            }
            let target_order = match requested_order {
                Some(order) => order,
                None => position.order_index + 1,
            };
            let target_order = order_or_restart(module, target_order);
            let target_row = requested_row.unwrap_or_default();
            self.clock.set_jump_target(PlaybackPosition {
                order_index: target_order,
                pattern_index: usize::from(module.orders[target_order]),
                row: target_row,
            });
            self.next_pattern_row = None;
        }
        self.row_tick = 0;
        self.pattern_delay_ticks = self
            .clock
            .timing()
            .ticks_per_row()
            .saturating_mul(row_repeats);
        self.set_pattern_loop_target(module, position, cells.clone());
        let speed = self.clock.timing().ticks_per_row();
        let is_last = self.is_last_tick();

        for (channel, cell) in cells {
            let ch_state = &mut self.channels[usize::from(channel)];
            let delay = note_delay_ticks(cell);
            if delay > 0 {
                ch_state.delay_cell(delay);
            } else {
                ch_state.apply_cell(module, cell)?;
            }
            ch_state.process_tick_effects(
                module,
                RowTick {
                    tick: 0,
                    starts_cell: delay == 0,
                    repeats_row: false,
                    speed,
                    is_last,
                },
            );
        }
        self.process_global_effects(0);

        Ok(())
    }

    fn set_pattern_loop_target<'a>(
        &mut self,
        module: &Module,
        position: PlaybackPosition,
        cells: impl Iterator<Item = (u16, &'a PatternCell)>,
    ) {
        let loop_row = self.process_pattern_loops(module, position.row, cells);
        let jump = self.clock.jump_target();
        // Leaving for another order cancels the loop.
        let stays = jump.is_none_or(|target| target.order_index == position.order_index);
        if let Some(row) = loop_row.filter(|_| stays) {
            self.clock
                .set_jump_target(PlaybackPosition { row, ..position });
            return;
        }

        let is_last_row = position.row + 1 >= module.patterns[position.pattern_index].rows();
        let next_order = position.order_index + 1;
        let again = match self.repeat {
            Repeat::Off => None,
            Repeat::Song if next_order < module.orders.len() => None,
            Repeat::Song => Some((
                order_or_restart(module, next_order),
                self.next_pattern_row.unwrap_or_default(),
            )),
            Repeat::Pattern => Some((position.order_index, PLAYBACK_FIRST_ROW)),
        };
        if let Some((order_index, row)) = again.filter(|_| jump.is_none() && is_last_row) {
            self.next_pattern_row = None;
            // The order may stay the same, which would keep the loops.
            for channel in &mut self.channels {
                channel.pattern_loop_start = 0;
                channel.pattern_loop_count = 0;
            }
            self.clock.set_jump_target(PlaybackPosition {
                order_index,
                pattern_index: usize::from(module.orders[order_index]),
                row,
            });
        } else if jump.is_none() && is_last_row && next_order < module.orders.len() {
            if let Some(row) = self.next_pattern_row.take() {
                self.clock.set_jump_target(PlaybackPosition {
                    order_index: next_order,
                    pattern_index: usize::from(module.orders[next_order]),
                    row,
                });
            }
        }
    }

    fn process_global_effects(&mut self, tick: u16) {
        for channel in &self.channels {
            for effect in &channel.active_effects {
                match effect.effect {
                    EFFECT_GLOBAL_VOLUME if tick == 0 => {
                        self.global_volume = effect.operand;
                    }
                    EFFECT_GLOBAL_VOLUME_SLIDE if tick > 0 => {
                        let mut op = effect.operand;
                        if op == EFFECT_MEMORY_REUSE_OPERAND {
                            op = self.global_volume_slide_memory;
                        } else {
                            self.global_volume_slide_memory = op;
                        }

                        let x = op >> 4;
                        let y = op & 0x0f;
                        if x > EFFECT_MEMORY_REUSE_OPERAND {
                            self.global_volume = self
                                .global_volume
                                .saturating_add(x.saturating_mul(GLOBAL_VOLUME_SLIDE_SCALE));
                        } else if y > EFFECT_MEMORY_REUSE_OPERAND {
                            self.global_volume = self
                                .global_volume
                                .saturating_sub(y.saturating_mul(GLOBAL_VOLUME_SLIDE_SCALE));
                        }
                    }
                    _ => {}
                }
            }
        }
    }

    fn scaled_channel_volume(&self, volume: u8) -> u8 {
        ((u16::from(volume) * u16::from(self.global_volume)) / u16::from(u8::MAX)) as u8
    }
}
