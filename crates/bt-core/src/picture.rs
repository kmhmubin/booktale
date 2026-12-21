//! Chapter illustrations are kept at most 1600 px wide (spec §7.4): phones show them column-wide, and full-size
//! scans bloat storage and decode slowly.

use std::io::Cursor;

use image::codecs::jpeg::JpegEncoder;
use image::imageops::FilterType;
use image::ImageFormat;

const MAX_WIDTH: u32 = 1600;

/// `bytes` scaled down to 1600 px wide and re-encoded (JPEG, or PNG when it has transparency), with its extension.
/// `None` keeps the original: already small, animated (GIF), unreadable, or not smaller once re-encoded.
// ponytail: JPEG/PNG out, not webp: the image crate only writes lossless webp, which comes out bigger.
pub fn shrink(bytes: &[u8]) -> Option<(Vec<u8>, &'static str)> {
    let format = image::guess_format(bytes).ok()?;
    if format == ImageFormat::Gif {
        return None;
    }
    let img = image::load_from_memory_with_format(bytes, format).ok()?;
    if img.width() <= MAX_WIDTH {
        return None;
    }
    let img = img.resize(MAX_WIDTH, u32::MAX, FilterType::Triangle);
    let mut out = Vec::new();
    let ext = if img.color().has_alpha() {
        img.write_to(&mut Cursor::new(&mut out), ImageFormat::Png).ok()?;
        "png"
    } else {
        JpegEncoder::new_with_quality(&mut out, 85).encode_image(&img.to_rgb8()).ok()?;
        "jpg"
    };
    (out.len() < bytes.len()).then_some((out, ext))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn png(w: u32, h: u32) -> Vec<u8> {
        let img = image::RgbImage::from_fn(w, h, |x, y| image::Rgb([(x * 7 % 256) as u8, (y * 13 % 256) as u8, ((x ^ y) % 256) as u8]));
        let mut out = Vec::new();
        img.write_to(&mut Cursor::new(&mut out), ImageFormat::Png).unwrap();
        out
    }

    #[test]
    fn wide_pictures_shrink_small_ones_stay() {
        let (out, ext) = shrink(&png(3200, 400)).expect("shrunk");
        assert_eq!(ext, "jpg");
        let back = image::load_from_memory(&out).unwrap();
        assert_eq!((back.width(), back.height()), (1600, 200));
        assert!(shrink(&png(800, 400)).is_none());
        assert!(shrink(b"not a picture").is_none());
    }
}
