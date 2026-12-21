//! GNOME 默认把图标缩到 16 × 16，简称只有五个像素高。每一笔占用整数个显示像素。

use super::{Glyph, TextRow};

/// M、N 需要五列分开斜笔，最宽的 MEM 含两个空隙共十五列。
fn letter(ch: char) -> Glyph {
    let (width, [a, b, c, d, e]) = match ch {
        'C' => (3, [0b111, 0b100, 0b100, 0b100, 0b111]),
        'D' => (4, [0b1110, 0b1001, 0b1001, 0b1001, 0b1110]),
        'E' => (3, [0b111, 0b100, 0b111, 0b100, 0b111]),
        'K' => (3, [0b101, 0b101, 0b110, 0b101, 0b101]),
        'M' => (5, [0b10001, 0b11011, 0b10101, 0b10001, 0b10001]),
        'N' => (5, [0b10001, 0b11001, 0b10101, 0b10011, 0b10001]),
        'P' => (3, [0b111, 0b101, 0b111, 0b100, 0b100]),
        'S' => (3, [0b111, 0b100, 0b111, 0b001, 0b111]),
        'T' => (3, [0b111, 0b010, 0b010, 0b010, 0b010]),
        'U' => (3, [0b101, 0b101, 0b101, 0b101, 0b111]),
        _ => return super::glyph(ch),
    };
    (width, [a, b, c, d, e, 0, 0])
}

/// 在 32 像素原图上用 2 × 2 的整块画一个点，缩小后字间仍有一整列空白。
pub(super) fn caption_row(caption: &str, size: f64) -> TextRow {
    let glyphs: Vec<_> = caption.chars().map(letter).collect();
    let cell = size / 16.0;
    TextRow {
        left: ((16.0 - TextRow::units(&glyphs)) / 2.0).floor() * cell,
        top: 10.0 * cell,
        cell_w: cell,
        cell_h: cell,
        bold: 0.0,
        glyphs,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn captions_fit_five_rows_on_the_panel_grid() {
        for caption in ["CPU", "MEM", "DSK", "TMP", "NET"] {
            let row = caption_row(caption, 32.0);
            assert!(row.left >= 0.0 && TextRow::units(&row.glyphs) <= 16.0);
            for (_, rows) in &row.glyphs {
                assert!(rows[..5].iter().all(|bits| *bits != 0));
                assert_eq!(&rows[5..], &[0, 0]);
            }
            for y in 10..15 {
                for x in 0..16 {
                    let (x, y) = (2.0 * x as f64, 2.0 * y as f64);
                    assert_eq!(row.ink(x + 0.1, y + 0.1), row.ink(x + 1.9, y + 1.9));
                }
            }
        }
    }
}
