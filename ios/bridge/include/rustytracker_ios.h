// C interface of the Rust playback engine. Implemented in ios/bridge/src/lib.rs.
#ifndef RUSTYTRACKER_IOS_H
#define RUSTYTRACKER_IOS_H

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

#endif
