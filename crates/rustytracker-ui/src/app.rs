use eframe::egui;
use rustytracker_core::{
    Envelope, Instrument, InstrumentName, Module, Sample, SampleLoopKind, SampleName,
};
use rustytracker_edit::ModuleEditor;
use rustytracker_play::{MixerTrackControl, PlaybackMixerMode};
use std::path::Path;

use crate::io;
use crate::playback::{AudioPlaybackEngine, PlaybackStatusSnapshot};
use crate::tracker_ui;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum ActiveField {
    Note,
    Instrument,
    Effect0,
    Effect1,
    /// Only cells of Impulse Tracker songs have it.
    Effect2,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum ViewMode {
    PatternEditor,
    InstrumentEditor,
}

#[derive(Debug, Clone, Copy, Default)]
pub(crate) struct TrackerUiSettings {
    pub(crate) palette: tracker_ui::TrackerPalette,
}

#[derive(Default)]
pub(crate) struct InstrumentEditorEdits {
    pub(crate) instrument_name: Option<InstrumentName>,
    pub(crate) instrument_volume_fadeout: Option<u16>,
    pub(crate) volume_envelope: Option<Envelope>,
    pub(crate) panning_envelope: Option<Envelope>,
    pub(crate) sample_name: Option<SampleName>,
    pub(crate) sample_volume: Option<u8>,
    pub(crate) sample_panning: Option<u8>,
    pub(crate) sample_finetune: Option<i8>,
    pub(crate) sample_relative_note: Option<i8>,
    pub(crate) sample_loop_kind: Option<SampleLoopKind>,
    pub(crate) sample_loop_start: Option<u32>,
    pub(crate) sample_loop_length: Option<u32>,
}

impl InstrumentEditorEdits {
    pub(crate) fn has_changes(&self) -> bool {
        self.instrument_name.is_some()
            || self.instrument_volume_fadeout.is_some()
            || self.volume_envelope.is_some()
            || self.panning_envelope.is_some()
            || self.sample_name.is_some()
            || self.sample_volume.is_some()
            || self.sample_panning.is_some()
            || self.sample_finetune.is_some()
            || self.sample_relative_note.is_some()
            || self.sample_loop_kind.is_some()
            || self.sample_loop_start.is_some()
            || self.sample_loop_length.is_some()
    }

    pub(crate) fn apply(self, instrument: &mut Instrument, sample: Option<&mut Sample>) {
        if let Some(name) = self.instrument_name {
            instrument.name = name;
        }
        if let Some(volume_fadeout) = self.instrument_volume_fadeout {
            instrument.volume_fadeout = volume_fadeout;
        }
        if let Some(volume_envelope) = self.volume_envelope {
            instrument.volume_envelope = volume_envelope;
        }
        if let Some(panning_envelope) = self.panning_envelope {
            instrument.panning_envelope = panning_envelope;
        }

        if let Some(sample) = sample {
            if let Some(name) = self.sample_name {
                sample.name = name;
            }
            if let Some(volume) = self.sample_volume {
                sample.volume = volume;
            }
            if let Some(panning) = self.sample_panning {
                sample.panning = panning;
            }
            if let Some(finetune) = self.sample_finetune {
                sample.finetune = finetune;
            }
            if let Some(relative_note) = self.sample_relative_note {
                sample.relative_note = relative_note;
            }
            if let Some(loop_kind) = self.sample_loop_kind {
                sample.loop_kind = loop_kind;
            }
            if let Some(loop_start) = self.sample_loop_start {
                sample.loop_start = loop_start;
            }
            if let Some(loop_length) = self.sample_loop_length {
                sample.loop_length = loop_length;
            }
        }
    }
}

pub struct RustyTrackerApp {
    pub(crate) editor: ModuleEditor,
    pub(crate) audio_engine: AudioPlaybackEngine,
    pub(crate) tracker_resources: tracker_ui::TrackerUiResources,
    pub(crate) ui_settings: TrackerUiSettings,
    pub(crate) edit_mode: bool,
    pub(crate) mixer_mode: PlaybackMixerMode,
    pub(crate) last_file_operation: Option<io::FileOperationStatus>,

    // Cursor position
    pub(crate) active_order_index: usize,
    pub(crate) active_row: u16,
    pub(crate) active_channel: u16,
    pub(crate) active_track: Option<u16>,
    /// The audio thread has yet to act on a stop; until then it reports the old position.
    pub(crate) awaiting_stop: bool,
    /// Commands were still on their way to the audio thread in the last frame.
    commands_in_flight: bool,
    pub(crate) active_field: ActiveField,

    pub(crate) track_controls: Vec<MixerTrackControl>,
    pub(crate) track_activity_mask: u32,

    // Input state
    pub(crate) selected_instrument: u8,
    pub(crate) octave: u8,
    pub(crate) view_mode: ViewMode,
    pub(crate) pressed_keys: Vec<egui::Key>,
}

impl RustyTrackerApp {
    fn track_controls_for_channel_count(channel_count: usize) -> Vec<MixerTrackControl> {
        vec![MixerTrackControl::default(); channel_count]
    }

    pub fn new(ctx: &egui::Context) -> Self {
        let editor = ModuleEditor::new(Module::empty());
        let audio_engine = AudioPlaybackEngine::new();
        let tracker_resources = tracker_ui::TrackerUiResources::new(ctx);
        let ui_settings = TrackerUiSettings {
            palette: tracker_resources.palette(),
        };
        let track_controls =
            Self::track_controls_for_channel_count(editor.module().header.channel_count as usize);
        audio_engine.update_module(editor.module().clone());
        audio_engine.set_track_controls(track_controls.clone());

        Self {
            editor,
            audio_engine,
            tracker_resources,
            ui_settings,
            edit_mode: false,
            mixer_mode: PlaybackMixerMode::default(),
            last_file_operation: None,
            active_order_index: 0,
            active_row: 0,
            active_channel: 0,
            active_track: None,
            awaiting_stop: false,
            commands_in_flight: false,
            active_field: ActiveField::Note,
            track_controls,
            track_activity_mask: 0,
            selected_instrument: 1,
            octave: 4,
            view_mode: ViewMode::PatternEditor,
            pressed_keys: Vec::new(),
        }
    }

    pub(crate) fn last_file_operation_status(&self) -> Option<&io::FileOperationStatus> {
        self.last_file_operation.as_ref()
    }

    pub(crate) fn commit_edit_to_audio(&mut self) {
        self.audio_engine
            .update_module(self.editor.module().clone());
    }

    pub(crate) fn sync_track_controls_to_audio(&mut self) {
        let channel_count = self.editor.module().header.channel_count as usize;
        if self.track_controls.len() != channel_count {
            self.track_controls = Self::track_controls_for_channel_count(channel_count);
        }
        self.audio_engine
            .set_track_controls(self.track_controls.clone());
    }

    pub(crate) fn sync_playhead_position(&mut self) {
        self.follow_playhead(self.audio_engine.playback_status());
    }

    fn follow_playhead(&mut self, playback_status: PlaybackStatusSnapshot) {
        self.track_activity_mask = playback_status.track_activity_mask;
        self.active_track = playback_status.active_track.map(u16::from);

        if !playback_status.transport.is_playing() {
            self.awaiting_stop = false;
        } else if !self.awaiting_stop {
            let (order_index, row) = (playback_status.order_index, playback_status.row);
            self.active_order_index = order_index;
            self.active_row = row;
            if let Some(active_track) = playback_status.active_track {
                self.active_channel = u16::from(active_track);
            }
        }
    }

    /// Returns whether to draw another frame: while commands wait, and once more
    /// after the audio thread took them, to show what they changed.
    fn follow_commands(&mut self, waiting: bool) -> bool {
        std::mem::replace(&mut self.commands_in_flight, waiting) || waiting
    }

    pub(crate) fn load_module_file(&mut self, path: &Path) {
        match io::load_module_file(path) {
            Ok(module) => {
                self.editor = ModuleEditor::new(module);
                let channel_count = self.editor.module().header.channel_count as usize;
                self.active_row = 0;
                self.active_order_index = 0;
                self.active_channel = 0;
                self.active_track = None;
                self.awaiting_stop = true;
                self.track_controls = Self::track_controls_for_channel_count(channel_count);
                self.audio_engine
                    .replace_song(self.editor.module().clone(), self.track_controls.clone());
                self.last_file_operation = Some(io::FileOperationStatus::success(
                    io::FileOperation::LoadModule,
                    path,
                    "Loaded module",
                ));
            }
            Err(err) => {
                let message = file_operation_error_message("Failed to load module", &err);
                eprintln!("{message}");
                self.last_file_operation = Some(io::FileOperationStatus::failure(
                    io::FileOperation::LoadModule,
                    path,
                    message,
                ));
            }
        }
    }

    pub(crate) fn export_to_wav_file(&mut self, path: &Path) {
        match io::export_to_wav_file(self.editor.module(), self.mixer_mode, path) {
            Ok(()) => {
                self.last_file_operation = Some(io::FileOperationStatus::success(
                    io::FileOperation::ExportWav,
                    path,
                    "Exported WAV",
                ));
            }
            Err(err) => {
                let message = file_operation_error_message("Failed to export WAV", &err);
                eprintln!("{message}");
                self.last_file_operation = Some(io::FileOperationStatus::failure(
                    io::FileOperation::ExportWav,
                    path,
                    message,
                ));
            }
        }
    }

    /// Calls `agrees` with what the file would lack, if anything, and leaves the
    /// disk alone if the answer is no.
    pub(crate) fn save_module_file(&mut self, path: &Path, agrees: impl FnOnce(&[String]) -> bool) {
        let file = io::make_module_file(self.editor.module(), path);
        if let Ok(file) = &file {
            if !file.losses.is_empty() && !agrees(&file.losses) {
                return;
            }
        }
        let saved = file.and_then(|file| {
            std::fs::write(path, &file.bytes).map_err(|e| format!("{e:?}"))?;
            let losses = file.losses.into_iter().map(|loss| format!("Lost: {loss}."));
            Ok(losses.chain(file.warnings).collect::<Vec<_>>())
        });
        match saved {
            Ok(warnings) => {
                for warning in &warnings {
                    eprintln!("WARNING: {warning}");
                }
                self.last_file_operation = Some(io::FileOperationStatus::success_with_details(
                    io::FileOperation::SaveModule,
                    path,
                    "Saved module",
                    warnings,
                ));
            }
            Err(err) => {
                let message = file_operation_error_message("Failed to save module", &err);
                eprintln!("{message}");
                self.last_file_operation = Some(io::FileOperationStatus::failure(
                    io::FileOperation::SaveModule,
                    path,
                    message,
                ));
            }
        }
    }
}

fn file_operation_error_message(prefix: &str, err: &str) -> String {
    if err.starts_with(prefix) {
        err.to_string()
    } else {
        format!("{prefix}: {err}")
    }
}

impl eframe::App for RustyTrackerApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        // 1. Sync visual cursor with playhead position
        self.sync_playhead_position();
        self.keep_field_in_cell();

        // 2. Render GUI
        egui::TopBottomPanel::top("top_menu").show(ctx, |ui| {
            self.render_menu_bar(ui);
        });

        egui::TopBottomPanel::top("controls_panel").show(ctx, |ui| {
            self.render_controls_bar(ui);
        });

        egui::SidePanel::left("left_order_panel")
            .resizable(true)
            .default_width(180.0)
            .show(ctx, |ui| {
                self.render_order_list(ui);
            });

        egui::SidePanel::right("right_instrument_panel")
            .resizable(true)
            .default_width(220.0)
            .show(ctx, |ui| {
                self.render_track_controls(ui);
                ui.separator();
                self.render_instrument_list(ui);
            });

        egui::CentralPanel::default().show(ctx, |ui| match self.view_mode {
            ViewMode::PatternEditor => self.render_pattern_editor(ui),
            ViewMode::InstrumentEditor => self.render_instrument_editor(ui),
        });

        // 3. Process keyboard input
        self.handle_keyboard_input(ctx);

        // Keep requesting repaint if audio is playing to scroll playhead smoothly
        let is_playing = self.audio_engine.is_playing();

        if is_playing {
            ctx.request_repaint();
        }
        // The audio thread answers after this frame. Without another one, the window
        // would show the old state until the next input.
        if self.follow_commands(self.audio_engine.has_waiting_commands()) {
            ctx.request_repaint_after(std::time::Duration::from_millis(50));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::playback::PlaybackTransportState;
    use rustytracker_core::Module;

    #[test]
    fn test_app_save_and_export_validations() {
        let ctx = egui::Context::default();
        let mut app = RustyTrackerApp::new(&ctx);

        let temp_dir = std::env::temp_dir();
        let invalid_path = temp_dir.join("non_existent_dir_12345/module.invalid");

        // This should return early without creating any file
        app.save_module_file(&invalid_path, |_| true);
        assert!(!invalid_path.exists());

        app.export_to_wav_file(&invalid_path);
        assert!(!invalid_path.exists());
    }

    #[test]
    fn a_new_song_does_not_take_the_old_playhead() {
        let ctx = egui::Context::default();
        let mut app = RustyTrackerApp::new(&ctx);
        let path = unique_temp_path("playhead.xm");
        app.save_module_file(&path, |_| true);
        let old_song = PlaybackStatusSnapshot {
            transport: PlaybackTransportState::Playing,
            order_index: 7,
            row: 9,
            ..app.audio_engine.playback_status()
        };
        app.follow_playhead(old_song);
        assert_eq!((app.active_order_index, app.active_row), (7, 9));

        app.load_module_file(&path);
        std::fs::remove_file(&path).unwrap();
        // The callback has not seen the stop yet.
        app.follow_playhead(old_song);
        assert_eq!((app.active_order_index, app.active_row), (0, 0));

        app.follow_playhead(PlaybackStatusSnapshot {
            transport: PlaybackTransportState::Stopped,
            ..old_song
        });
        app.follow_playhead(PlaybackStatusSnapshot {
            order_index: 1,
            row: 2,
            ..old_song
        });
        assert_eq!((app.active_order_index, app.active_row), (1, 2));
    }

    #[test]
    fn a_command_is_followed_by_a_frame_that_shows_its_result() {
        let ctx = egui::Context::default();
        let mut app = RustyTrackerApp::new(&ctx);
        app.commands_in_flight = false;
        let frames = [false, true, true, false, false].map(|waiting| app.follow_commands(waiting));
        assert_eq!(frames, [false, true, true, true, false]);
    }

    #[test]
    fn file_status_fits_a_window_of_default_width() {
        let ctx = egui::Context::default();
        let mut app = RustyTrackerApp::new(&ctx);
        let path = unique_temp_path("a-rather-long-song-name.mod");
        app.save_module_file(&path, |_| true);
        std::fs::remove_file(&path).unwrap();
        let screen = egui::Rect::from_min_size(egui::Pos2::ZERO, egui::vec2(1100.0, 750.0));
        for transport in [
            PlaybackTransportState::Stopped,
            PlaybackTransportState::Playing,
            PlaybackTransportState::Paused,
        ] {
            for device_error in [false, true] {
                let mut width = 0.0;
                for _ in 0..2 {
                    let input = egui::RawInput {
                        screen_rect: Some(screen),
                        ..Default::default()
                    };
                    let _ = ctx.run(input, |ctx| {
                        egui::CentralPanel::default().show(ctx, |ui| {
                            app.audio_engine.publish_for_test(transport, device_error);
                            app.render_controls_bar(ui);
                            width = ui.min_rect().right();
                        });
                    });
                }
                assert!(
                    width <= screen.right(),
                    "{transport:?}, error {device_error}: controls end at {width}"
                );
            }
        }
    }

    #[test]
    fn a_damaged_file_is_not_blamed_on_one_format() {
        let path = unique_temp_path("damaged.xm");
        for bytes in [&b"Extended Modul"[..], &[0; 4096][..]] {
            std::fs::write(&path, bytes).unwrap();
            let message = io::load_module_file(&path).unwrap_err();
            assert!(message.contains("XM, MOD, S3M or IT"), "{message}");
        }
        std::fs::remove_file(&path).unwrap();
    }

    #[test]
    fn app_records_file_operation_failures() {
        let ctx = egui::Context::default();
        let mut app = RustyTrackerApp::new(&ctx);
        let invalid_path = unique_temp_path("module.invalid");

        app.save_module_file(&invalid_path, |_| true);
        let status = app.last_file_operation_status().unwrap();
        assert_eq!(status.operation, io::FileOperation::SaveModule);
        assert!(status.is_failure());
        assert_eq!(status.path, invalid_path);
        assert!(status.message.contains("Failed to save module"));
        assert!(status.message.contains("Unsupported file format"));
        assert!(!invalid_path.exists());

        app.export_to_wav_file(&invalid_path);
        let status = app.last_file_operation_status().unwrap();
        assert_eq!(status.operation, io::FileOperation::ExportWav);
        assert!(status.is_failure());
        assert_eq!(status.path, invalid_path);
        assert!(status.message.contains("Failed to export WAV"));
        assert!(status.message.contains("expected '.wav'"));
        assert!(!invalid_path.exists());

        let missing_path = unique_temp_path("missing.xm");
        app.load_module_file(&missing_path);
        let status = app.last_file_operation_status().unwrap();
        assert_eq!(status.operation, io::FileOperation::LoadModule);
        assert!(status.is_failure());
        assert_eq!(status.path, missing_path);
        assert!(status.message.contains("Failed to load module"));
    }

    #[test]
    fn app_records_success_status_and_save_warnings() {
        let ctx = egui::Context::default();
        let mut app = RustyTrackerApp::new(&ctx);
        let path = unique_temp_path("module.xm");

        app.save_module_file(&path, |_| true);
        let status = app.last_file_operation_status().unwrap();
        assert_eq!(status.operation, io::FileOperation::SaveModule);
        assert!(status.is_success());
        assert_eq!(status.path, path);
        assert_eq!(status.message, "Saved module");
        assert!(status
            .details
            .iter()
            .any(|warning| warning == "Module title is empty."));
        assert!(path.exists());

        app.load_module_file(&path);
        let status = app.last_file_operation_status().unwrap();
        assert_eq!(status.operation, io::FileOperation::LoadModule);
        assert!(status.is_success());
        assert_eq!(status.path, path);
        assert_eq!(status.message, "Loaded module");

        std::fs::remove_file(path).ok();
    }

    #[test]
    fn saving_asks_before_something_is_lost() {
        let ctx = egui::Context::default();
        let mut app = RustyTrackerApp::new(&ctx);
        // A cell with a third effect, as Impulse Tracker songs have.
        let mut module = rustytracker_core::Module::empty();
        let old = &module.patterns[0];
        let mut pattern = rustytracker_core::Pattern::new(old.rows(), old.channels(), 3);
        let mut cell = pattern.cell(0, 0).unwrap().clone();
        for (slot, effect) in cell.effects.iter_mut().zip([0x08, 0x04, 0x0a]) {
            slot.effect = effect;
            slot.operand = 0x11;
        }
        pattern.set_cell(0, 0, cell).unwrap();
        module.patterns[0] = pattern;
        app.editor = ModuleEditor::new(module);
        let path = unique_temp_path("asks.xm");

        let mut asked = Vec::new();
        app.save_module_file(&path, |losses| {
            asked = losses.to_vec();
            false
        });
        assert_eq!(asked, ["Notes or effects in 1 cells that XM does not have"]);
        assert!(!path.exists());
        assert!(app.last_file_operation_status().is_none());

        app.save_module_file(&path, |_| true);
        assert!(path.exists());
        std::fs::remove_file(path).ok();
        let status = app.last_file_operation_status().unwrap();
        assert!(status.is_success());
        assert!(status.details[0].starts_with("Lost: Notes or effects in 1 cells"));
    }

    #[test]
    fn saving_as_mod_warns_about_cells_it_cannot_store() {
        let mut module = rustytracker_core::Module::empty();
        module.header.channel_count = 4;
        let mut cell = module.patterns[0].cell(0, 0).unwrap().clone();
        cell.note = rustytracker_core::Note::Off;
        module.patterns[0].set_cell(0, 0, cell).unwrap();
        let path = unique_temp_path("losses.mod");

        let file = io::make_module_file(&module, &path).unwrap();
        assert_eq!(
            file.losses,
            ["Notes or effects in 1 cells that MOD does not have"]
        );
    }

    #[test]
    fn track_controls_for_channel_count_defaults_enabled_tracks() {
        let controls = RustyTrackerApp::track_controls_for_channel_count(4);

        assert_eq!(controls.len(), 4);
        assert!(controls.iter().all(|control| control.armed));
        assert!(controls.iter().all(|control| !control.solo));
        assert!(controls.iter().all(|control| !control.muted));
        assert!(controls.iter().all(|control| !control.stopped));
        assert!(controls.iter().all(|control| control.volume == u8::MAX));
    }

    #[test]
    fn sync_track_controls_resizes_when_channel_count_changes() {
        let ctx = egui::Context::default();
        let mut app = RustyTrackerApp::new(&ctx);
        let expanded = Module::empty_with_channels(8).expect("valid channel count");

        app.track_controls = vec![];
        app.editor = ModuleEditor::new(expanded);
        app.sync_track_controls_to_audio();

        assert_eq!(app.track_controls.len(), 8);
    }

    fn unique_temp_path(file_name: &str) -> std::path::PathBuf {
        let unique = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .expect("system clock should be after Unix epoch")
            .as_nanos();
        std::env::temp_dir().join(format!(
            "rustytracker-ui-{}-{unique}-{file_name}",
            std::process::id()
        ))
    }
}
