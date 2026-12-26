use std::fmt;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum S3mParseError {
    NotS3m,
    Truncated,
    /// More instruments or patterns than a song can have.
    TooLarge,
    /// An instrument that is not a readable sample.
    NotASample,
}

impl fmt::Display for S3mParseError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::NotS3m => "not an S3M file",
            Self::Truncated => "the file ends too early",
            Self::TooLarge => "too many instruments or patterns",
            Self::NotASample => "the instrument is not a sample",
        })
    }
}

impl std::error::Error for S3mParseError {}
