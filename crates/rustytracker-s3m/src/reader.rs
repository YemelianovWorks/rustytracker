use crate::S3mParseError;

/// Reads little-endian values one after another.
pub(crate) struct Reader<'a> {
    rest: &'a [u8],
}

impl<'a> Reader<'a> {
    pub(crate) fn at(bytes: &'a [u8], offset: usize) -> Self {
        Self {
            rest: bytes.get(offset..).unwrap_or_default(),
        }
    }

    pub(crate) fn bytes(&mut self, count: usize) -> Result<&'a [u8], S3mParseError> {
        if count > self.rest.len() {
            return Err(S3mParseError::Truncated);
        }
        let (bytes, rest) = self.rest.split_at(count);
        self.rest = rest;
        Ok(bytes)
    }

    /// At most `count` bytes, for data that may be cut off.
    pub(crate) fn up_to(&mut self, count: usize) -> &'a [u8] {
        let (bytes, rest) = self.rest.split_at(count.min(self.rest.len()));
        self.rest = rest;
        bytes
    }

    pub(crate) fn array<const N: usize>(&mut self) -> Result<[u8; N], S3mParseError> {
        let mut array = [0; N];
        array.copy_from_slice(self.bytes(N)?);
        Ok(array)
    }

    pub(crate) fn u8(&mut self) -> Result<u8, S3mParseError> {
        Ok(self.array::<1>()?[0])
    }

    pub(crate) fn u16(&mut self) -> Result<u16, S3mParseError> {
        Ok(u16::from_le_bytes(self.array()?))
    }

    pub(crate) fn u32(&mut self) -> Result<u32, S3mParseError> {
        Ok(u32::from_le_bytes(self.array()?))
    }
}

/// Text up to the first zero, with anything but ASCII as spaces.
pub(crate) fn text(bytes: &[u8]) -> String {
    let text = bytes
        .iter()
        .take_while(|&&byte| byte != 0)
        .map(|&byte| match byte {
            b' '..=b'~' => char::from(byte),
            _ => ' ',
        })
        .collect::<String>();
    text.trim_end().to_owned()
}
