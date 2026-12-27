// C interface of the Rust playback engine. Implemented in ios/bridge/src/lib.rs.
#ifndef RUSTYTRACKER_IOS_H
#define RUSTYTRACKER_IOS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct RtSong RtSong;

typedef struct {
    uint16_t channels;
    uint16_t orders;
    uint16_t patterns;
    uint8_t is_mod;
} RtSongInfo;

typedef enum : uint32_t {
    RtSongStatePlaying = 0,
    RtSongStateEnded = 1,
    RtSongStateFailed = 2,
} RtSongState;

typedef struct {
    uint16_t order;
    uint16_t row;
    RtSongState state;
} RtSongPosition;

/// Reads an XM or MOD file and gets it ready to play from the start.
/// Returns NULL on failure and writes a NUL-terminated reason into `error`.
RtSong *_Nullable rt_song_open(const uint8_t *_Nullable bytes, size_t length,
                               char *_Nullable error, size_t error_capacity);

/// Frees a song. No other call may be using it, rendering included.
void rt_song_free(RtSong *_Nullable song);

RtSongInfo rt_song_info(const RtSong *_Nonnull song);

/// UTF-8 title, valid until the song is freed.
const char *_Nonnull rt_song_title(const RtSong *_Nonnull song);

/// Writes `frames` stereo frames. Call it from one thread at a time, normally
/// the audio thread; it takes no locks. Silence follows the end of the song.
void rt_song_render(RtSong *_Nonnull song, uint32_t sample_rate,
                    float *_Nonnull left, float *_Nonnull right, size_t frames);

/// Where rendering has got to. Safe to call while another thread renders.
RtSongPosition rt_song_position(const RtSong *_Nonnull song);

/// How long the song plays until it ends or starts over, an hour at most, or 0
/// if it cannot be played. This takes a while; call it off the main thread, and
/// not on a song being updated.
double rt_song_seconds(const RtSong *_Nonnull song);

/// When a row is played for the first time.
typedef struct {
    float seconds;
    uint16_t order;
    uint16_t row;
} RtMark;

/// As rt_song_seconds, which it writes to `length`, and writes when each row is
/// played for the first time. Returns how many were written.
size_t rt_song_timeline(const RtSong *_Nonnull song, RtMark *_Nonnull marks,
                        size_t capacity, double *_Nonnull length);

enum {
    RtHeardStarts = 1,
    RtHeardVibrato = 2,
    RtHeardArpeggio = 4,
    RtHeardRetrigger = 8,
    /// The note starts inside its sample.
    RtHeardOffset = 16,
    RtHeardReleased = 32,
    RtHeardSurround = 64,
};

/// What is heard of a channel in a row: nothing if `instrument` is 0.
typedef struct {
    uint8_t instrument;
    /// How loud it is when the row, or a note in it, starts and when the row ends.
    uint8_t start;
    uint8_t end;
    /// The key at both moments, in half semitones.
    uint8_t pitch;
    uint8_t pitch_end;
    uint8_t flags;
    /// When the note starts in sixteenths of the row, times 16, plus the depth of a vibrato.
    uint8_t detail;
    uint8_t pan;
} RtHeard;

/// As rt_song_timeline for at most `rows` rows, and writes what is heard in them
/// to `heard`, which has room for every channel in each. This takes a while.
size_t rt_song_picture(const RtSong *_Nonnull song, RtMark *_Nonnull marks, size_t rows,
                       RtHeard *_Nonnull heard, double *_Nonnull length);

/// Fills `points`, from -1 to 1, with what a channel plays over the next
/// `seconds`, for drawing. Returns false if it is silent. Safe to call while
/// another thread renders.
bool rt_song_scope(const RtSong *_Nonnull song, uint16_t channel, double seconds,
                   float *_Nonnull points, size_t count);

/// Copies the last `frames` stereo frames rendered, 8192 at most and silence
/// before them, and returns how many were rendered in all. Safe to call while
/// another thread renders.
uint64_t rt_song_heard(const RtSong *_Nonnull song, float *_Nonnull left,
                       float *_Nonnull right, size_t frames);

/// Silences channels, one bit each, from the next render on.
void rt_song_set_muted(const RtSong *_Nonnull song, uint32_t channels);

typedef enum : uint32_t {
    RtRepeatOff = 0,
    /// The song goes on from its restart position.
    RtRepeatSong = 1,
    /// The pattern starts again, whatever it jumps or breaks to.
    RtRepeatPattern = 2,
} RtRepeat;

/// Sets what follows the last row, from about the next row on.
void rt_song_set_repeat(const RtSong *_Nonnull song, RtRepeat repeat);

/// Off, surround sound comes from the middle. One speaker needs that, since the
/// sides are out of phase and would cancel out there. On at first.
void rt_song_set_surround(const RtSong *_Nonnull song, bool isOn);

/// Number of the pattern played at `order`.
uint8_t rt_song_order_pattern(const RtSong *_Nonnull song, uint16_t order);

/// Columns one channel takes in a row's text: 16 for "C-4 01 C40 A0F" and a gap,
/// or 20 for "C-4 01 C40 A0F Z40" if the song's cells have a third effect.
size_t rt_song_cell_columns(const RtSong *_Nonnull song);

/// Rows in the pattern played at `order`, or 0 if there is no such pattern.
uint16_t rt_song_order_rows(const RtSong *_Nonnull song, uint16_t order);

/// Writes one pattern row as ASCII, rt_song_cell_columns per channel, and a NUL.
/// Returns the length without the NUL, or 0 if the row does not exist or
/// `capacity` is too small. Safe to call while another thread renders.
size_t rt_song_row_text(const RtSong *_Nonnull song, uint16_t order, uint16_t row,
                        char *_Nonnull text, size_t capacity);

/// A song being edited, with its undo history. Use it from one thread at a time.
typedef struct RtEditor RtEditor;

typedef struct {
    uint16_t order;
    uint16_t row;
    uint16_t channel;
} RtCell;

#define RT_FIRST_NOTE 1
#define RT_LAST_NOTE 96
#define RT_NOTE_OFF 121

/// As rt_song_open, but for editing.
RtEditor *_Nullable rt_editor_open(const uint8_t *_Nullable bytes, size_t length,
                                   char *_Nullable error, size_t error_capacity);
/// A new song with a few instruments and one empty pattern.
RtEditor *_Nonnull rt_editor_new(void);
void rt_editor_free(RtEditor *_Nullable editor);

/// A copy of the song as it is now, ready to play from a row. If the song never
/// plays that row, it starts at the row's pattern or at the top.
RtSong *_Nullable rt_editor_song(const RtEditor *_Nonnull editor, uint16_t order, uint16_t row,
                                 char *_Nullable error, size_t error_capacity);

/// Plays the song on with the cells and samples as they are in the editor now.
/// Returns false and changes nothing if more was edited than those. Safe to call while another
/// thread renders, but not while one reads rows.
bool rt_song_update(const RtSong *_Nonnull song, const RtEditor *_Nonnull editor);

/// The edits return false and change nothing if the cell or note does not exist.
bool rt_editor_set_note(RtEditor *_Nonnull editor, RtCell cell, uint8_t note, uint8_t instrument);
bool rt_editor_clear_cell(RtEditor *_Nonnull editor, RtCell cell);

/// Instrument 0 is none.
bool rt_editor_set_instrument(RtEditor *_Nonnull editor, RtCell cell, uint8_t instrument);

/// A rectangle of cells, with its last row and channel included.
typedef struct {
    uint16_t order;
    uint16_t first_row;
    uint16_t last_row;
    uint16_t first_channel;
    uint16_t last_channel;
} RtBlock;

bool rt_editor_copy(RtEditor *_Nonnull editor, RtBlock block);
/// Writes the copied cells with their top left corner at `cell`, leaving out
/// what does not fit. Returns false if nothing changed.
bool rt_editor_paste(RtEditor *_Nonnull editor, RtCell cell);
bool rt_editor_clear_block(RtEditor *_Nonnull editor, RtBlock block);
bool rt_editor_transpose(RtEditor *_Nonnull editor, RtBlock block, int8_t semitones);
/// Moves the notes of a block, or of every pattern, by semitones: those of one
/// instrument, or all if it is 0. If any would leave the range, nothing changes
/// and `outside` tells how many.
bool rt_editor_transpose_area(RtEditor *_Nonnull editor, RtBlock block, bool whole_song,
                              uint8_t instrument, int8_t semitones, uint32_t *_Nonnull outside);
/// Writes another instrument number, from 1, in place of an old one.
bool rt_editor_replace_instrument(RtEditor *_Nonnull editor, RtBlock block, bool whole_song,
                                  uint8_t old_number, uint8_t new_number);
/// Multiplies volumes by percentages that go from one to the other over the rows.
bool rt_editor_fade(RtEditor *_Nonnull editor, RtBlock block, float from, float to);
/// Fills empty cells between two volumes, or two effects of the same kind, with
/// the steps from one to the other.
bool rt_editor_fill(RtEditor *_Nonnull editor, RtBlock block);
/// Spreads the rows of the pattern at `order` over twice as many, or keeps every
/// other one.
bool rt_editor_stretch(RtEditor *_Nonnull editor, uint16_t order, bool longer);
/// Swaps two channels in every pattern.
bool rt_editor_swap_channels(RtEditor *_Nonnull editor, uint16_t first, uint16_t second);

/// What to clean, added up.
#define RT_CLEAN_PATTERNS 1      // at no position
#define RT_CLEAN_INSTRUMENTS 2   // in no cell; the rest get new numbers
#define RT_CLEAN_SAMPLES 4       // played by no note
#define RT_CLEAN_TAILS 8         // frames after a loop
#define RT_CLEAN_SIXTEEN_BITS 16 // samples become 8-bit

typedef struct {
    uint32_t patterns;
    uint32_t instruments;
    uint32_t samples;
    uint32_t tails;
    uint32_t sixteen_bits;
} RtCleaning;

/// How much `rt_editor_clean` would change.
RtCleaning rt_editor_count_unused(const RtEditor *_Nonnull editor, uint8_t parts);
bool rt_editor_clean(RtEditor *_Nonnull editor, uint8_t parts);

/// Move the rows below down or up in every channel. The pattern keeps its length.
bool rt_editor_insert_row(RtEditor *_Nonnull editor, uint16_t order, uint16_t row);
bool rt_editor_delete_row(RtEditor *_Nonnull editor, uint16_t order, uint16_t row);
/// Plays another pattern of the song at `order`.
bool rt_editor_set_order_pattern(RtEditor *_Nonnull editor, uint16_t order, uint8_t pattern);

/// Adds a position after `order`, playing a new empty pattern or a copy of the
/// one at `order`.
bool rt_editor_add_pattern(RtEditor *_Nonnull editor, uint16_t order, bool copy);
/// Plays the same pattern once more after `order`.
bool rt_editor_repeat_order(RtEditor *_Nonnull editor, uint16_t order);
/// Removes a position, but not the last one left. Its pattern stays in the song.
bool rt_editor_remove_order(RtEditor *_Nonnull editor, uint16_t order);

/// Changes the length of the pattern at `order`, from 1 to 256 rows, wherever it
/// is played. Rows past the new end are lost.
bool rt_editor_set_rows(RtEditor *_Nonnull editor, uint16_t order, uint16_t rows);
/// Adds an empty channel to every pattern, before `channel` or after the last
/// one. Returns false if the song has 32 already.
bool rt_editor_insert_channel(RtEditor *_Nonnull editor, uint16_t channel);
/// Removes a channel from every pattern, but not the last one left.
bool rt_editor_remove_channel(RtEditor *_Nonnull editor, uint16_t channel);

/// Beats per minute from 32 to 255, and ticks per row from 1 to 31.
typedef struct {
    uint16_t bpm;
    uint16_t speed;
} RtTempo;

RtTempo rt_editor_tempo(const RtEditor *_Nonnull editor);
/// The position the song goes on from when it repeats.
uint16_t rt_editor_restart(const RtEditor *_Nonnull editor);
/// Returns false if nothing changed, or the tempo or position is out of range.
bool rt_editor_set_header(RtEditor *_Nonnull editor, const char *_Nonnull title, RtTempo tempo,
                          uint16_t restart, bool linear);
/// Whether slides are even in pitch, as in most XM files, or follow the Amiga.
bool rt_editor_is_linear(const RtEditor *_Nonnull editor);

/// An effect by its XM number: 0-9, then A = 10 up to X = 33, and Y and Z, which
/// only songs of Impulse Tracker have. Number 0 with
/// operand 0 is no effect. Volumes go up to 0x40.
typedef struct {
    uint8_t number;
    uint8_t operand;
} RtEffect;

#define RT_VOLUME_COLUMN 0
#define RT_EFFECT_COLUMN 1
/// Only there if rt_song_cell_columns says so.
#define RT_THIRD_EFFECT_COLUMN 2
#define RT_EFFECT_VOLUME 12
/// Stands for no such cell, or an effect without a number.
#define RT_EFFECT_UNKNOWN 255

RtEffect rt_editor_effect(const RtEditor *_Nonnull editor, RtCell cell, uint8_t column);
/// The volume column takes only RT_EFFECT_VOLUME or no effect. Returns false
/// if nothing changed.
bool rt_editor_set_effect(RtEditor *_Nonnull editor, RtCell cell, uint8_t column, RtEffect effect);

bool rt_editor_undo(RtEditor *_Nonnull editor);
bool rt_editor_redo(RtEditor *_Nonnull editor);
bool rt_editor_can_undo(const RtEditor *_Nonnull editor);
bool rt_editor_can_redo(const RtEditor *_Nonnull editor);

/// Pattern cells number instruments from 1; `index` counts from 0.
size_t rt_editor_instrument_count(const RtEditor *_Nonnull editor);
void rt_editor_instrument_name(const RtEditor *_Nonnull editor, size_t index,
                               char *_Nonnull name, size_t capacity);

/// Instruments and their sample slots count from 0. The edits return false if
/// nothing changed. A new instrument has no sample; the last one cannot be deleted.
bool rt_editor_add_instrument(RtEditor *_Nonnull editor);
/// Adds a copy, with samples of its own, after the last instrument.
bool rt_editor_duplicate_instrument(RtEditor *_Nonnull editor, size_t index);
/// Swaps the numbers of two instruments, in the cells too.
bool rt_editor_swap_instruments(RtEditor *_Nonnull editor, size_t first, size_t second);
/// Notes of the instrument stay without one, and later numbers move down.
bool rt_editor_delete_instrument(RtEditor *_Nonnull editor, size_t index);
bool rt_editor_rename_instrument(RtEditor *_Nonnull editor, size_t index, const char *_Nonnull name);

#define RT_SAMPLE_SLOTS 16

/// Positions and lengths in frames.
typedef struct {
    /// 0 if there is no sample.
    uint32_t length;
    uint32_t loop_start;
    uint32_t loop_length;
    /// 0 none, 1 forward, 2 back and forth.
    uint8_t loop_kind;
    /// Up to 64.
    uint8_t volume;
    /// 128 is the middle.
    uint8_t panning;
    /// In 128ths of a semitone.
    int8_t finetune;
    int8_t relative_note;
} RtSample;

RtSample rt_editor_sample(const RtEditor *_Nonnull editor, size_t instrument, size_t slot);
void rt_editor_sample_name(const RtEditor *_Nonnull editor, size_t instrument, size_t slot,
                           char *_Nonnull name, size_t capacity);
/// The lowest and highest value, from -1 to 1, in each of `columns` equal parts
/// of the frames from `first` up to `last`.
void rt_editor_sample_peaks(const RtEditor *_Nonnull editor, size_t instrument, size_t slot,
                            uint32_t first, uint32_t last, float *_Nonnull peaks, size_t columns);
/// Sets everything but the length.
bool rt_editor_set_sample(RtEditor *_Nonnull editor, size_t instrument, size_t slot, RtSample settings);

#define RT_SAMPLE_CROP 0
#define RT_SAMPLE_CUT 1
#define RT_SAMPLE_REVERSE 2
#define RT_SAMPLE_NORMALIZE 3
#define RT_SAMPLE_FADE_IN 4
#define RT_SAMPLE_FADE_OUT 5
#define RT_SAMPLE_SILENCE 6

/// Changes the frames from `first` up to `last`.
bool rt_editor_change_sample(RtEditor *_Nonnull editor, size_t instrument, size_t slot,
                             uint8_t change, uint32_t first, uint32_t last);
/// Tools and their amounts. An echo or reverb goes on after the end of a sample
/// that does not loop.
#define RT_TOOL_VOLUME 0     // percent
#define RT_TOOL_LOW_PASS 1   // Hz, as for all frequencies when C-4 is played
#define RT_TOOL_HIGH_PASS 2  // Hz
#define RT_TOOL_EQUALIZER 3  // decibels at 250 Hz and below, 1 kHz, 4 kHz and above
#define RT_TOOL_ECHO 4       // milliseconds, percent left of each repeat
#define RT_TOOL_REVERB 5     // size and mix, both percent
#define RT_TOOL_DISTORTION 6 // gain
#define RT_TOOL_CENTER 7     // takes out a constant offset
#define RT_TOOL_RESAMPLE 8   // new frames per old one, for the whole sample
#define RT_TOOL_SMOOTH_LOOP 9 // blends the end of a forward loop into its start

bool rt_editor_apply_tool(RtEditor *_Nonnull editor, size_t instrument, size_t slot, uint8_t tool,
                          uint32_t first, uint32_t last, float a, float b, float c);

bool rt_editor_copy_frames(RtEditor *_Nonnull editor, size_t instrument, size_t slot,
                           uint32_t first, uint32_t last);
/// Puts the copied frames in place of those from `first` up to `last`, or mixes
/// them in from `first` on. An empty slot gets them as a sample.
bool rt_editor_paste_frames(RtEditor *_Nonnull editor, size_t instrument, size_t slot,
                            uint32_t first, uint32_t last, bool mix);
size_t rt_editor_copied_frames(const RtEditor *_Nonnull editor);

#define RT_WAVE_SINE 0
#define RT_WAVE_TRIANGLE 1
#define RT_WAVE_SAW 2
#define RT_WAVE_SQUARE 3
#define RT_WAVE_NOISE 4

/// Fills the frames from `first` up to `last` with a wave. An empty slot gets a
/// sample of that length, looped and tuned to middle C at C-4.
bool rt_editor_make_wave(RtEditor *_Nonnull editor, size_t instrument, size_t slot, uint8_t wave,
                         float cycles, uint32_t first, uint32_t last);

/// Puts a mono sample into a slot, tuned to play as recorded at C-4.
bool rt_editor_load_sample(RtEditor *_Nonnull editor, size_t instrument, size_t slot,
                           const int16_t *_Nonnull frames, size_t length, uint32_t sample_rate,
                           const char *_Nonnull name);

#define RT_ENVELOPE_POINTS 12
#define RT_ENVELOPE_ON 1
#define RT_ENVELOPE_SUSTAIN 2
#define RT_ENVELOPE_LOOP 4

typedef struct {
    uint16_t tick;
    /// Up to 64.
    uint16_t value;
} RtEnvelopePoint;

/// Points in order of time. The numbers of points count from 0.
typedef struct {
    RtEnvelopePoint points[RT_ENVELOPE_POINTS];
    uint8_t count;
    uint8_t sustain;
    uint8_t loop_start;
    uint8_t loop_end;
    uint8_t flags;
} RtEnvelope;

RtEnvelope rt_editor_envelope(const RtEditor *_Nonnull editor, size_t instrument, bool panning);
bool rt_editor_set_envelope(RtEditor *_Nonnull editor, size_t instrument, bool panning, RtEnvelope envelope);
#define RT_FADEOUT_AT_ONCE 32767

/// How fast a note fades after its key is let go. Trackers offer up to 4095.
uint16_t rt_editor_fadeout(const RtEditor *_Nonnull editor, size_t instrument);
bool rt_editor_set_fadeout(RtEditor *_Nonnull editor, size_t instrument, uint16_t fadeout);

#define RT_KEYS 96
#define RT_NO_SAMPLE 255

/// The slot of the sample that each key plays, from the lowest key, or RT_NO_SAMPLE.
void rt_editor_key_map(const RtEditor *_Nonnull editor, size_t instrument, uint8_t *_Nonnull slots);
/// Gives the keys from `first` up to `last` to the sample in a slot.
bool rt_editor_map_keys(RtEditor *_Nonnull editor, size_t instrument, size_t first, size_t last,
                        size_t slot);
/// Empties a slot. Its keys go to the first sample that is left.
bool rt_editor_remove_sample(RtEditor *_Nonnull editor, size_t instrument, size_t slot);

#define RT_VIBRATO_SINE 0
#define RT_VIBRATO_SQUARE 1
#define RT_VIBRATO_RAMP_DOWN 2
#define RT_VIBRATO_RAMP_UP 3

/// The vibrato an instrument puts on all of its notes. Songs made elsewhere can
/// hold any numbers.
typedef struct {
    uint8_t waveform;
    /// Ticks until the vibrato is at its full depth.
    uint8_t sweep;
    /// Up to 127. Trackers offer up to 15, a little under a quarter of a semitone.
    uint8_t depth;
    /// In 256ths of a wave per tick. Trackers offer up to 63.
    uint8_t rate;
} RtVibrato;

RtVibrato rt_editor_vibrato(const RtEditor *_Nonnull editor, size_t instrument);
bool rt_editor_set_vibrato(RtEditor *_Nonnull editor, size_t instrument, RtVibrato vibrato);

/// Puts the instrument of an XI file in place of another. False and a reason if
/// the file cannot be read, or just false if nothing changed.
bool rt_editor_load_instrument(RtEditor *_Nonnull editor, size_t instrument,
                               const uint8_t *_Nullable bytes, size_t length,
                               char *_Nullable error, size_t error_capacity);
/// The instrument as an XI file, to be freed with rt_bytes_free, or NULL and a reason.
uint8_t *_Nullable rt_editor_write_instrument(const RtEditor *_Nonnull editor, size_t instrument,
                                              size_t *_Nonnull length,
                                              char *_Nullable error, size_t error_capacity);

/// The song and what can be undone, to be freed with rt_bytes_free. Only this app
/// can read it.
uint8_t *_Nonnull rt_editor_write_draft(const RtEditor *_Nonnull editor, size_t *_Nonnull length);
/// The editor as it was when the draft was written, or NULL and a reason.
RtEditor *_Nullable rt_editor_open_draft(const uint8_t *_Nullable bytes, size_t length,
                                         char *_Nullable error, size_t error_capacity);

/// The song as an XM file, to be freed with rt_bytes_free, or NULL and a reason.
/// `losses` gets a line for each thing XM cannot hold, and is empty if there is none.
uint8_t *_Nullable rt_editor_write_xm(const RtEditor *_Nonnull editor, size_t *_Nonnull length,
                                      char *_Nonnull losses, size_t losses_capacity,
                                      char *_Nullable error, size_t error_capacity);
/// The same for a MOD file.
uint8_t *_Nullable rt_editor_write_mod(const RtEditor *_Nonnull editor, size_t *_Nonnull length,
                                       char *_Nonnull losses, size_t losses_capacity,
                                       char *_Nullable error, size_t error_capacity);
void rt_bytes_free(uint8_t *_Nullable bytes, size_t length);

/// Plays single notes with the instruments a song had when this was made.
typedef struct RtPreview RtPreview;

RtPreview *_Nonnull rt_preview_new(const RtEditor *_Nonnull editor);
void rt_preview_free(RtPreview *_Nullable preview);

/// Starts a note in place of the last one; note 0 is silence. Safe to call
/// while another thread renders.
void rt_preview_note(const RtPreview *_Nonnull preview, uint8_t instrument, uint8_t note);

/// Where a sample is being played, in frames, frames a second and from 0 to 1.
typedef struct {
    uint32_t frame;
    float speed;
    float level;
} RtPlace;

/// Writes where the sample in `slot` is being played, and returns how many
/// places there are. Safe to call while another thread renders.
size_t rt_song_sample_places(const RtSong *_Nonnull song, const RtEditor *_Nonnull editor,
                             size_t instrument, size_t slot, RtPlace *_Nonnull places,
                             size_t capacity);
size_t rt_preview_sample_places(const RtPreview *_Nonnull preview,
                                const RtEditor *_Nonnull editor, size_t instrument,
                                size_t slot, RtPlace *_Nonnull places, size_t capacity);

/// As rt_song_scope.
bool rt_preview_scope(const RtPreview *_Nonnull preview, double seconds,
                      float *_Nonnull points, size_t count);

/// As rt_song_render.
void rt_preview_render(RtPreview *_Nonnull preview, uint32_t sample_rate,
                       float *_Nonnull left, float *_Nonnull right, size_t frames);

#endif
