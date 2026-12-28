//! What ClickMic writes to the helper: a frame with a JSON object and maybe sound.

use std::io::{self, Read};

const MAX_JSON: u32 = 1 << 20;
const MAX_SOUND: u32 = 64 << 20;

#[derive(Debug, Default, PartialEq)]
pub struct Frame {
    pub json: Vec<u8>,
    pub sound: Vec<u8>,
}

/// The next frame, or None if the input ended after the one before it.
pub fn read_frame(input: &mut impl Read) -> Result<Option<Frame>, String> {
    let mut lengths = Vec::with_capacity(8);
    input.take(8).read_to_end(&mut lengths).map_err(unreadable)?;
    if lengths.is_empty() {
        return Ok(None);
    }
    let Ok([a, b, c, d, e, f, g, h]) = <[u8; 8]>::try_from(lengths) else { return Err(cut_off()) };
    let (json, sound) = (u32::from_le_bytes([a, b, c, d]), u32::from_le_bytes([e, f, g, h]));
    if json > MAX_JSON {
        return Err(format!("a JSON of {json} bytes is too long"));
    }
    if sound > MAX_SOUND {
        return Err(format!("a sound of {sound} bytes is too long"));
    }
    Ok(Some(Frame { json: read_part(input, json)?, sound: read_part(input, sound)? }))
}

fn read_part(input: &mut impl Read, length: u32) -> Result<Vec<u8>, String> {
    let mut part = Vec::with_capacity(length as usize);
    input.take(length.into()).read_to_end(&mut part).map_err(unreadable)?;
    if part.len() == length as usize { Ok(part) } else { Err(cut_off()) }
}

fn unreadable(error: io::Error) -> String {
    format!("the input cannot be read: {error}")
}

fn cut_off() -> String {
    "the input ended inside a frame".into()
}

/// 16-bit samples as the recognizer wants them. None if the last sample is not complete.
pub fn samples(sound: &[u8]) -> Option<Vec<f32>> {
    let (pairs, rest) = sound.as_chunks::<2>();
    rest.is_empty().then(|| pairs.iter().map(|pair| i16::from_le_bytes(*pair) as f32 / 32768.0).collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn frame(json: &[u8], sound: &[u8]) -> Vec<u8> {
        [&(json.len() as u32).to_le_bytes()[..], &(sound.len() as u32).to_le_bytes(), json, sound].concat()
    }

    /// Gives one byte at a time, as a slow pipe can.
    struct Slow<'a>(&'a [u8]);

    impl Read for Slow<'_> {
        fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
            let n = self.0.len().min(1).min(buffer.len());
            self.0.read(&mut buffer[..n])
        }
    }

    #[test]
    fn reads_frames_one_after_the_other() {
        let input = [frame(b"{}", b"\x01\x02"), frame(b"{\"a\":1}", b""), frame(b"", b"")].concat();
        let mut input = Slow(&input);
        assert_eq!(read_frame(&mut input).unwrap(), Some(Frame { json: b"{}".into(), sound: vec![1, 2] }));
        assert_eq!(read_frame(&mut input).unwrap(), Some(Frame { json: b"{\"a\":1}".into(), sound: vec![] }));
        assert_eq!(read_frame(&mut input).unwrap(), Some(Frame::default()));
        assert_eq!(read_frame(&mut input).unwrap(), None);
    }

    #[test]
    fn an_input_that_ends_inside_a_frame_is_an_error() {
        let whole = frame(b"{}", b"\x01\x02");
        for length in 1..whole.len() {
            assert!(read_frame(&mut &whole[..length]).is_err(), "{length}");
        }
    }

    #[test]
    fn lengths_over_the_limit_are_an_error() {
        let header = |json: u32, sound: u32| [json.to_le_bytes(), sound.to_le_bytes()].concat();
        assert!(read_frame(&mut &header(MAX_JSON + 1, 0)[..]).unwrap_err().contains("too long"));
        assert!(read_frame(&mut &header(0, MAX_SOUND + 1)[..]).unwrap_err().contains("too long"));
        assert!(read_frame(&mut &header(u32::MAX, u32::MAX)[..]).unwrap_err().contains("too long"));
        let longest = vec![b' '; MAX_JSON as usize];
        assert_eq!(read_frame(&mut &frame(&longest, b"")[..]).unwrap().unwrap().json.len(), longest.len());
    }

    #[test]
    fn samples_are_little_endian() {
        assert_eq!(samples(&[0, 0, 0, 0x40, 0, 0x80]), Some(vec![0.0, 0.5, -1.0]));
        assert_eq!(samples(&[]), Some(vec![]));
        assert_eq!(samples(&[1, 2, 3]), None);
    }
}
