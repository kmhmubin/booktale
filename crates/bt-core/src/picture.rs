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
    // The header alone says how wide it is: most pictures need no decoding.
    if image::ImageReader::with_format(Cursor::new(bytes), format).into_dimensions().ok()?.0 <= MAX_WIDTH {
        return None;
    }
    let img = image::load_from_memory_with_format(bytes, format).ok()?;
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

/// [shrink] every picture in place, a few at a time.
// ponytail: four at once: each decoded scan takes tens of MB.
pub fn shrink_all(images: &mut [(String, Vec<u8>)]) {
    let queue = std::sync::Mutex::new(images.iter_mut());
    std::thread::scope(|s| {
        for _ in 0..4 {
            s.spawn(|| loop {
                let next = queue.lock().unwrap().next();
                let Some((_, bytes)) = next else { break };
                if let Some((small, _)) = shrink(bytes) {
                    *bytes = small;
                }
            });
        }
    });
}

/// A source's logo as PNG, at most 192 px a side. `None` when it isn't a picture (a site's error page).
pub fn logo(bytes: &[u8]) -> Option<Vec<u8>> {
    let mut img = image::load_from_memory(bytes).ok()?;
    if img.width().max(img.height()) > 192 {
        img = img.resize(192, 192, FilterType::Triangle);
    }
    let mut out = Vec::new();
    img.into_rgba8().write_to(&mut Cursor::new(&mut out), ImageFormat::Png).ok()?;
    Some(out)
}

/// A cover cropped to 2:3 and shrunk to `w` x `h` RGBA pixels, for reading its colours. `None` when it isn't a picture
/// this library decodes (SVG).
pub fn cover_pixels(bytes: &[u8], w: u32, h: u32) -> Option<Vec<u8>> {
    let img = image::load_from_memory(bytes).ok()?;
    Some(img.thumbnail(w * 4, h * 4).resize_to_fill(w, h, FilterType::Triangle).into_rgba8().into_raw())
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

    #[test]
    fn shrink_all_keeps_names_and_order() {
        let mut all: Vec<_> = (0..9).map(|i| (i.to_string(), png(if i % 2 == 0 { 2000 } else { 300 }, 40))).collect();
        shrink_all(&mut all);
        for (i, (name, bytes)) in all.iter().enumerate() {
            let img = image::load_from_memory(bytes).unwrap();
            assert_eq!((name.as_str(), img.width()), (i.to_string().as_str(), if i % 2 == 0 { 1600 } else { 300 }));
        }
    }

    #[test]
    fn logos_come_out_as_small_png() {
        let side = |b: &[u8]| image::load_from_memory_with_format(&logo(b).unwrap(), ImageFormat::Png).unwrap().width();
        assert_eq!((side(&png(600, 600)), side(&png(96, 96))), (192, 96));
        let mut ico = Cursor::new(Vec::new());
        image::RgbaImage::new(48, 48).write_to(&mut ico, ImageFormat::Ico).unwrap();
        assert_eq!(side(ico.get_ref()), 48);
        assert!(logo(b"<!doctype html>").is_none());
    }

    #[test]
    fn cover_pixels_keep_colour_and_place() {
        // Red left half, blue right half.
        let img = image::RgbImage::from_fn(300, 450, |x, _| image::Rgb(if x < 150 { [200, 0, 0] } else { [0, 0, 200] }));
        let mut png = std::io::Cursor::new(Vec::new());
        img.write_to(&mut png, ImageFormat::Png).unwrap();
        let px = cover_pixels(png.get_ref(), 64, 96).unwrap();
        assert_eq!(px.len(), 64 * 96 * 4);
        assert_eq!(px[..4], [200, 0, 0, 255]);
        assert_eq!(px[63 * 4..64 * 4], [0, 0, 200, 255]);
        assert!(cover_pixels(b"<svg/>", 64, 96).is_none());
    }
}
