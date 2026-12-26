//! The packed samples of Impulse Tracker: differences between frames, in
//! blocks, with a number of bits that changes on the way.

use crate::reader::Reader;

/// Frames of `WIDTH` bits, 8 or 16. A sample that is cut off ends early.
fn unpack<const WIDTH: u32>(data: &mut Reader, length: usize, is_double: bool) -> Vec<i16> {
    let block_frames = 0x8000 * 8 / WIDTH as usize;
    let mut frames = Vec::new();
    while frames.len() < length {
        let Ok(block_len) = data.u16() else { break };
        let mut bits = Bits::new(data.up_to(block_len.into()));
        let end = length.min(frames.len() + block_frames);
        let (mut value, mut sum) = (0i32, 0i32);
        let mut width = WIDTH + 1;
        while frames.len() < end {
            let Some(read) = bits.take(width) else {
                return frames;
            };
            let new_width = if width < 7 {
                // The most negative number announces a new width.
                if read == 1 << (width - 1) {
                    match bits.take(if WIDTH == 8 { 3 } else { 4 }) {
                        Some(next) => Some(next + 1),
                        None => return frames,
                    }
                } else {
                    None
                }
            } else if width <= WIDTH {
                let half = WIDTH / 2;
                let border = (((1u32 << WIDTH) - 1) >> (WIDTH + 1 - width)) - half;
                (read > border && read <= border + WIDTH).then(|| read - border)
            } else {
                // One more bit than a frame has.
                (read >= 1 << WIDTH).then(|| (read + 1) & 0xff)
            };
            if let Some(new) = new_width {
                let is_next = width <= WIDTH && new >= width;
                width = new + u32::from(is_next);
                if width == 0 || width > WIDTH + 1 {
                    return frames;
                }
                continue;
            }
            let shift = 32 - width.min(WIDTH);
            value = value.wrapping_add((read << shift) as i32 >> shift);
            sum = sum.wrapping_add(value);
            let frame = if is_double { sum } else { value };
            frames.push(if WIDTH == 8 {
                (frame as i8).into()
            } else {
                frame as i16
            });
        }
    }
    frames
}

pub(crate) fn unpack8(data: &mut Reader, length: usize, is_double: bool) -> Vec<i8> {
    let frames = unpack::<8>(data, length, is_double);
    frames.into_iter().map(|frame| frame as i8).collect()
}

pub(crate) fn unpack16(data: &mut Reader, length: usize, is_double: bool) -> Vec<i16> {
    unpack::<16>(data, length, is_double)
}

/// Reads numbers of any number of bits, the lowest first.
struct Bits<'a> {
    bytes: &'a [u8],
    held: u32,
    count: u32,
}

impl<'a> Bits<'a> {
    fn new(bytes: &'a [u8]) -> Self {
        Self {
            bytes,
            held: 0,
            count: 0,
        }
    }

    fn take(&mut self, width: u32) -> Option<u32> {
        while self.count < width {
            let (&byte, rest) = self.bytes.split_first()?;
            self.bytes = rest;
            self.held |= u32::from(byte) << self.count;
            self.count += 8;
        }
        let bits = self.held & ((1 << width) - 1);
        self.held >>= width;
        self.count -= width;
        Some(bits)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Packs numbers and their widths, the lowest bits first.
    fn block(numbers: &[(u32, u32)]) -> Vec<u8> {
        let mut bits = Vec::new();
        for (number, width) in numbers {
            bits.extend((0..*width).map(|bit| (number >> bit & 1) as u8));
        }
        let bytes = bits.chunks(8).map(|bits| {
            let bits = bits.iter().enumerate();
            bits.map(|(place, bit)| bit << place).sum::<u8>()
        });
        let bytes = bytes.collect::<Vec<_>>();
        let mut block = (bytes.len() as u16).to_le_bytes().to_vec();
        block.extend(bytes);
        block
    }

    #[test]
    fn adds_up_differences() {
        let data = block(&[(10, 9), (5, 9), (0xff, 9)]);
        assert_eq!(unpack8(&mut Reader::at(&data, 0), 3, false), [10, 15, 14]);
        assert_eq!(unpack8(&mut Reader::at(&data, 0), 3, true), [10, 25, 39]);
        let data = block(&[(1000, 17), (0xffff, 17)]);
        assert_eq!(unpack16(&mut Reader::at(&data, 0), 2, false), [1000, 999]);
    }

    #[test]
    fn changes_the_number_of_bits() {
        // 9 bits to 4, two frames, then to 8 bits, one frame, then to 9.
        let data = block(&[
            (0x100 | 3, 9),
            (3, 4),
            (0xf, 4),
            (8, 4),
            (6, 3),
            (100, 8),
            (0x7f - 4 + 8, 8),
            (1, 9),
        ]);
        assert_eq!(
            unpack8(&mut Reader::at(&data, 0), 4, false),
            [3, 2, 102, 103]
        );
    }

    #[test]
    fn a_cut_off_sample_ends_early() {
        let data = block(&[(10, 9), (5, 9)]);
        assert_eq!(unpack8(&mut Reader::at(&data, 0), 9, false), [10, 15]);
        assert!(unpack16(&mut Reader::at(&data[..1], 0), 9, false).is_empty());
    }
}
