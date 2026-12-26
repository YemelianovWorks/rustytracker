use crate::reader::{text, Reader};
use crate::ImportError;
use rustytracker_core::{Sample, SampleData, SampleLoopKind, SampleName};

const PCM_INSTRUMENT: u8 = 1;
const NAME_OFFSET: usize = 0x30;
const NAME_LEN: usize = 28;
const LOOP_FLAG: u8 = 1;
pub(crate) const STEREO_FLAG: u8 = 2;
pub(crate) const WIDE_FLAG: u8 = 4;
pub(crate) const UNPACKED: u8 = 0;
pub(crate) const ADPCM: u8 = 4;
const ADPCM_TABLE_LEN: usize = 16;
const MIDDLE_C_RATE: f64 = 8363.0;
const FINETUNES_PER_NOTE: f64 = 7.5;
const FINETUNE_STEP: f64 = 16.0;

/// The name and the sample of an instrument. One without sound still has a name.
pub(crate) fn read_instrument(
    bytes: &[u8],
    offset: usize,
    is_unsigned: bool,
) -> Result<(String, Sample), ImportError> {
    let mut head = Reader::at(bytes, offset);
    let kind = head.u8()?;
    let _file_name = head.bytes(12)?;
    let [high, low, middle] = head.array()?;
    let data_offset = usize::from(high) << 20 | usize::from(middle) << 12 | usize::from(low) << 4;
    let [length, loop_start, loop_end] = [head.u32()?, head.u32()?, head.u32()?];
    let [volume, _, packing, flags] = head.array()?;
    let rate = head.u32()?;
    let name = text(Reader::at(bytes, offset + NAME_OFFSET).bytes(NAME_LEN)?);
    if offset == 0 {
        return Err(ImportError::NotASample);
    }
    if kind != PCM_INSTRUMENT || !matches!(packing, UNPACKED | ADPCM) {
        // Comments in empty instruments are part of many songs.
        return Ok((name, Sample::default()));
    }

    let data = read_data(
        &mut Reader::at(bytes, data_offset),
        length as usize,
        flags,
        packing,
        is_unsigned,
    );
    let length = data.frame_count() as u32;
    let loop_end = loop_end.min(length);
    let loops = flags & LOOP_FLAG != 0 && loop_start < loop_end;
    let (relative_note, finetune) = tuning(rate);
    let sample = Sample {
        name: SampleName::new(&name),
        length,
        loop_start: if loops { loop_start } else { 0 },
        loop_length: if loops { loop_end - loop_start } else { 0 },
        loop_kind: if loops {
            SampleLoopKind::Forward
        } else {
            SampleLoopKind::None
        },
        volume: crate::effects::volume_255(volume),
        relative_note,
        finetune,
        data,
        ..Sample::default()
    };
    Ok((name, sample))
}

pub(crate) fn read_data(
    data: &mut Reader,
    length: usize,
    flags: u8,
    packing: u8,
    is_unsigned: bool,
) -> SampleData {
    let is_wide = flags & WIDE_FLAG != 0;
    let channels = if flags & STEREO_FLAG != 0 { 2 } else { 1 };
    if packing == ADPCM {
        return unpack_adpcm(data, length);
    }
    // The left side comes first, then the right.
    if is_wide {
        let flip = if is_unsigned { i16::MIN } else { 0 };
        let mut sides = (0..channels).map(|_| {
            data.up_to(length.saturating_mul(2))
                .as_chunks::<2>()
                .0
                .iter()
                .map(|pair| i16::from_le_bytes(*pair) ^ flip)
                .collect::<Vec<_>>()
        });
        let mut samples = sides.next().unwrap_or_default();
        for (left, right) in samples.iter_mut().zip(sides.next().unwrap_or_default()) {
            *left = ((i32::from(*left) + i32::from(right)) / 2) as i16;
        }
        return if samples.is_empty() {
            SampleData::Empty
        } else {
            SampleData::pcm16(samples)
        };
    }
    let flip = if is_unsigned { i8::MIN } else { 0 };
    let mut sides = (0..channels).map(|_| {
        let bytes = data.up_to(length).iter();
        bytes.map(|&byte| byte as i8 ^ flip).collect::<Vec<_>>()
    });
    let mut samples = sides.next().unwrap_or_default();
    for (left, right) in samples.iter_mut().zip(sides.next().unwrap_or_default()) {
        *left = ((i16::from(*left) + i16::from(right)) / 2) as i8;
    }
    if samples.is_empty() {
        SampleData::Empty
    } else {
        SampleData::pcm8(samples)
    }
}

/// Four bits per frame, which pick the change from a table.
fn unpack_adpcm(data: &mut Reader, length: usize) -> SampleData {
    let Ok(table) = data.array::<ADPCM_TABLE_LEN>() else {
        return SampleData::Empty;
    };
    let mut value = 0u8;
    let samples = data
        .up_to(length.div_ceil(2))
        .iter()
        .flat_map(|byte| [byte & 0x0f, byte >> 4])
        .take(length)
        .map(|index| {
            value = value.wrapping_add(table[usize::from(index)]);
            value as i8
        })
        .collect::<Vec<_>>();
    if samples.is_empty() {
        SampleData::Empty
    } else {
        SampleData::pcm8(samples)
    }
}

/// The relative note and finetune that play middle C at `rate`. Amiga periods
/// have 16 finetunes, each 16/15 of an eighth of a note apart.
pub(crate) fn tuning(rate: u32) -> (i8, i8) {
    if rate == 0 {
        return (0, 0);
    }
    let notes = (f64::from(rate) / MIDDLE_C_RATE).log2() * 12.0;
    let note = notes.round();
    let finetune = ((notes - note) * FINETUNES_PER_NOTE).round() * FINETUNE_STEP;
    (note.clamp(-96.0, 95.0) as i8, finetune as i8)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rates_become_notes_and_finetunes() {
        assert_eq!(tuning(8363), (0, 0));
        assert_eq!(tuning(16726), (12, 0));
        assert_eq!(tuning(4181), (-12, 0));
        let (note, finetune) = tuning(22050);
        assert_eq!((note, finetune), (17, -32));
    }

    #[test]
    fn reads_every_kind_of_data() {
        let read = |bytes: &[u8], length, flags, packing, is_unsigned| {
            read_data(
                &mut Reader::at(bytes, 0),
                length,
                flags,
                packing,
                is_unsigned,
            )
        };
        assert_eq!(
            read(&[0x80, 0xff, 0x00], 3, 0, 0, true),
            SampleData::pcm8(vec![0, 127, -128])
        );
        assert_eq!(
            read(&[1, 0xff], 5, 0, 0, false),
            SampleData::pcm8(vec![1, -1])
        );
        assert_eq!(
            read(&[0, 0x80, 0, 0], 2, WIDE_FLAG, 0, true),
            SampleData::pcm16(vec![0, i16::MIN])
        );
        assert_eq!(
            read(&[10, 20, 30, 40], 2, STEREO_FLAG, 0, false),
            SampleData::pcm8(vec![20, 30])
        );
        let mut packed = vec![0, 1, 2, 255];
        packed.resize(ADPCM_TABLE_LEN, 0);
        packed.extend([0x21, 0x03]);
        assert_eq!(
            read(&packed, 3, 0, ADPCM, false),
            SampleData::pcm8(vec![1, 3, 2])
        );
        assert_eq!(read(&[], 3, 0, 0, false), SampleData::Empty);
    }
}
