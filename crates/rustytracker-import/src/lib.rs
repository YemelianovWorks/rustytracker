//! Reads Scream Tracker 3 and Impulse Tracker songs as modules that can be
//! played, edited and saved as XM. Effects become the FastTracker ones that
//! sound the same.

mod effects;
mod error;
mod it;
mod orders;
mod reader;
mod s3m;

use rustytracker_core::Module;

pub use error::ImportError;

/// Reads a song in a format of this crate, or `None` if `bytes` are not one.
pub fn import(bytes: &[u8]) -> Option<Result<Module, ImportError>> {
    if s3m::is_s3m(bytes) {
        Some(s3m::parse(bytes))
    } else if it::is_it(bytes) {
        Some(it::parse(bytes))
    } else {
        None
    }
}
