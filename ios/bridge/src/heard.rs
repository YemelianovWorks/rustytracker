//! The last moments of sound, for meters and pictures. The audio thread writes
//! them in a ring; the drawing thread copies what it needs.

use crate::RtSong;
use std::sync::atomic::{AtomicU64, Ordering};

/// A sixth of a second at 48 kHz.
const FRAMES: usize = 8_192;

/// Both sides of a frame in one number, so that they stay together.
pub struct Heard {
    frames: Box<[AtomicU64]>,
    written: AtomicU64,
}

impl Default for Heard {
    fn default() -> Self {
        Self {
            frames: (0..FRAMES).map(|_| AtomicU64::new(0)).collect(),
            written: AtomicU64::new(0),
        }
    }
}

impl Heard {
    /// Called by the audio thread.
    pub fn note(&self, left: &[f32], right: &[f32]) {
        let written = self.written.load(Ordering::Relaxed);
        for (index, (left, right)) in left.iter().zip(right).enumerate() {
            let place = (written as usize + index) % FRAMES;
            let both = u64::from(left.to_bits()) << 32 | u64::from(right.to_bits());
            self.frames[place].store(both, Ordering::Relaxed);
        }
        self.written
            .store(written + left.len() as u64, Ordering::Release);
    }

    /// Fills both slices with the last frames, after silence if there are fewer.
    /// The oldest may already be newer ones, which cannot be seen.
    fn copy(&self, left: &mut [f32], right: &mut [f32]) -> u64 {
        let written = self.written.load(Ordering::Acquire);
        let count = left.len();
        for (index, (left, right)) in left.iter_mut().zip(right).enumerate() {
            let age = count - index;
            let both = if age > FRAMES || age as u64 > written {
                0
            } else {
                let place = (written as usize - age) % FRAMES;
                self.frames[place].load(Ordering::Relaxed)
            };
            *left = f32::from_bits((both >> 32) as u32);
            *right = f32::from_bits(both as u32);
        }
        written
    }
}

/// # Safety
/// `song` must be a live song from `rt_song_open`, and `left` and `right` must
/// each point to `frames` writable floats that do not overlap.
#[no_mangle]
pub unsafe extern "C" fn rt_song_heard(
    song: *const RtSong,
    left: *mut f32,
    right: *mut f32,
    frames: usize,
) -> u64 {
    let left = std::slice::from_raw_parts_mut(left, frames);
    let right = std::slice::from_raw_parts_mut(right, frames);
    (*song).heard.copy(left, right)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn last(heard: &Heard, count: usize) -> (Vec<f32>, Vec<f32>) {
        let (mut left, mut right) = (vec![9.0; count], vec![9.0; count]);
        heard.copy(&mut left, &mut right);
        (left, right)
    }

    #[test]
    fn keeps_the_last_frames_in_order() {
        let heard = Heard::default();
        assert_eq!(last(&heard, 2), (vec![0.0; 2], vec![0.0; 2]));
        heard.note(&[0.1, 0.2], &[-0.1, -0.2]);
        assert_eq!(
            last(&heard, 3),
            (vec![0.0, 0.1, 0.2], vec![0.0, -0.1, -0.2])
        );
        let long: Vec<f32> = (0..FRAMES + 100).map(|frame| frame as f32).collect();
        heard.note(&long, &long);
        let end = FRAMES as f32 + 100.0;
        assert_eq!(last(&heard, 2).0, [end - 2.0, end - 1.0]);
        let (all, _) = last(&heard, FRAMES + 1);
        assert_eq!((all[0], all[1]), (0.0, 100.0));
    }
}
