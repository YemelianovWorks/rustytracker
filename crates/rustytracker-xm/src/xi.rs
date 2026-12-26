//! Single instruments in FastTracker II's XI files. After a header of its own,
//! an XI file holds what an instrument in an XM file does, in the same order,
//! so both are read and written by the same code.

use crate::parser::{convert_instrument_to_core, convert_samples_to_core, parse_xm_instrument};
use crate::writer::{write_xm_instrument, write_xm_instrument_extension};
use crate::{
    XmParseError, XmResult, XmWriteResult, ASCII_NUL, XM_INSTRUMENT_EXTENSION_MAX_LEN,
    XM_INSTRUMENT_NAME_LEN, XM_INSTRUMENT_SAMPLE_COUNT_OFFSET, XM_INSTRUMENT_SIZE_LEN, XM_MARKER,
    XM_WRITER_EMPTY_INSTRUMENT_HEADER_SIZE, XM_WRITER_INSTRUMENT_HEADER_SIZE,
    XM_WRITER_INSTRUMENT_TYPE, XM_WRITER_SAMPLE_HEADER_SIZE,
};
use rustytracker_core::{Instrument, Module, Sample};

const XI_SIGNATURE: &[u8; 21] = b"Extended Instrument: ";
const XI_VERSION: u16 = 0x0102;
/// MilkyTracker writes this name too; some programs look for it.
const XI_TRACKER: &[u8; 20] = b"FastTracker v2.00   ";

const NAME: usize = XI_SIGNATURE.len();
const MARKER: usize = NAME + XM_INSTRUMENT_NAME_LEN;
const TRACKER: usize = MARKER + 1;
const VERSION: usize = TRACKER + XI_TRACKER.len();
const EXTENSION: usize = VERSION + 2;
const SAMPLE_COUNT: usize = EXTENSION + XM_INSTRUMENT_EXTENSION_MAX_LEN;
const SAMPLES: usize = SAMPLE_COUNT + 2;

const XM_NAME: usize = XM_INSTRUMENT_SIZE_LEN;
const XM_SAMPLE_COUNT: usize = XM_INSTRUMENT_SIZE_LEN + XM_INSTRUMENT_SAMPLE_COUNT_OFFSET;
const XM_SAMPLES: usize = XM_WRITER_INSTRUMENT_HEADER_SIZE as usize;
const XM_EXTENSION: usize = XM_SAMPLES - XM_INSTRUMENT_EXTENSION_MAX_LEN;

/// Reads an instrument and its samples. The instrument's slots and keys number
/// the samples from the start of the returned list.
pub fn parse_xi_instrument(bytes: &[u8]) -> XmResult<(Instrument, Vec<Sample>)> {
    if !bytes.starts_with(XI_SIGNATURE) {
        return Err(XmParseError::InvalidSignature);
    }
    if bytes.len() < SAMPLES {
        return Err(XmParseError::Truncated {
            expected: SAMPLES,
            actual: bytes.len(),
        });
    }
    if bytes[MARKER] != XM_MARKER {
        return Err(XmParseError::InvalidMarker(bytes[MARKER]));
    }
    let version = u16::from_le_bytes([bytes[VERSION], bytes[VERSION + 1]]);
    if version != XI_VERSION {
        return Err(XmParseError::UnsupportedVersion(version));
    }

    let mut xm = Vec::with_capacity(XM_SAMPLES + bytes.len() - SAMPLES);
    xm.extend_from_slice(&XM_WRITER_INSTRUMENT_HEADER_SIZE.to_le_bytes());
    xm.extend_from_slice(&bytes[NAME..MARKER]);
    xm.push(XM_WRITER_INSTRUMENT_TYPE);
    xm.extend_from_slice(&bytes[SAMPLE_COUNT..SAMPLES]);
    xm.extend_from_slice(&XM_WRITER_SAMPLE_HEADER_SIZE.to_le_bytes());
    xm.extend_from_slice(&bytes[EXTENSION..SAMPLE_COUNT]);
    xm.extend_from_slice(&bytes[SAMPLES..]);

    let instrument = parse_xm_instrument(&xm, 0, 0)?;
    let samples = convert_samples_to_core(std::slice::from_ref(&instrument));
    Ok((convert_instrument_to_core(&instrument), samples))
}

/// Writes one instrument of `module` with its samples.
pub fn write_xi_instrument(module: &Module, instrument: &Instrument) -> XmWriteResult<Vec<u8>> {
    let mut xm = Vec::new();
    write_xm_instrument(&mut xm, module, 0, instrument)?;
    // XM files leave the rest out for an empty instrument, XI files do not.
    if xm.len() == XM_WRITER_EMPTY_INSTRUMENT_HEADER_SIZE as usize {
        xm.resize(XM_SAMPLES, ASCII_NUL);
        write_xm_instrument_extension(&mut xm, XM_EXTENSION, instrument, 0);
    }

    let mut bytes = Vec::with_capacity(SAMPLES + xm.len() - XM_SAMPLES);
    bytes.extend_from_slice(XI_SIGNATURE);
    bytes.extend_from_slice(&xm[XM_NAME..XM_NAME + XM_INSTRUMENT_NAME_LEN]);
    bytes.push(XM_MARKER);
    bytes.extend_from_slice(XI_TRACKER);
    bytes.extend_from_slice(&XI_VERSION.to_le_bytes());
    bytes.extend_from_slice(&xm[XM_EXTENSION..XM_SAMPLES]);
    bytes.extend_from_slice(&xm[XM_SAMPLE_COUNT..XM_SAMPLE_COUNT + 2]);
    bytes.extend_from_slice(&xm[XM_SAMPLES..]);
    Ok(bytes)
}
