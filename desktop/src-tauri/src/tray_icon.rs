//! 动态托盘图标：把所选指标的百分比画成圆角色块上的白色数字。
//! 用内置的 5 × 7 点阵字形加超采样抗锯齿，不依赖系统字体，Windows 与 Linux 画出来一致。

/// 平时的色块颜色：深灰，在浅色与深色任务栏上都看得清白字。
pub const NEUTRAL: [u8; 3] = [0x3a, 0x3a, 0x3c];

const GLYPH_W: usize = 5;
const GLYPH_H: usize = 7;
/// 每条 5 位，最高位在左；从上到下 7 行。
const DIGITS: [[u8; GLYPH_H]; 10] = [
    [0b01110, 0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b01110],
    [0b00100, 0b01100, 0b00100, 0b00100, 0b00100, 0b00100, 0b01110],
    [0b01110, 0b10001, 0b00001, 0b00010, 0b00100, 0b01000, 0b11111],
    [0b11111, 0b00010, 0b00100, 0b00010, 0b00001, 0b10001, 0b01110],
    [0b00010, 0b00110, 0b01010, 0b10010, 0b11111, 0b00010, 0b00010],
    [0b11111, 0b10000, 0b11110, 0b00001, 0b00001, 0b10001, 0b01110],
    [0b00110, 0b01000, 0b10000, 0b11110, 0b10001, 0b10001, 0b01110],
    [0b11111, 0b00001, 0b00010, 0b00100, 0b01000, 0b01000, 0b01000],
    [0b01110, 0b10001, 0b10001, 0b01110, 0b10001, 0b10001, 0b01110],
    [0b01110, 0b10001, 0b10001, 0b01111, 0b00001, 0b00010, 0b01100],
];
const DASH: [u8; GLYPH_H] = [0, 0, 0, 0b11111, 0, 0, 0];

/// 图标上显示的文字：四舍五入后的整数百分比，没有读数时显示两条短横。
pub fn label(percent: Option<f64>) -> String {
    match percent {
        Some(value) if value.is_finite() => format!("{}", value.round().clamp(0.0, 100.0) as u32),
        _ => "--".to_string(),
    }
}

fn glyph(ch: char) -> &'static [u8; GLYPH_H] {
    match ch.to_digit(10) {
        Some(d) => &DIGITS[d as usize],
        None => &DASH,
    }
}

/// 把 `#rrggbb` 转成 RGB；格式不对时用常规色。
pub fn parse_color(hex: &str) -> [u8; 3] {
    let channel = |i: usize| hex.get(i..i + 2).and_then(|h| u8::from_str_radix(h, 16).ok());
    match (hex.len(), hex.starts_with('#'), channel(1), channel(3), channel(5)) {
        (7, true, Some(r), Some(g), Some(b)) => [r, g, b],
        _ => NEUTRAL,
    }
}

/// 画出 `size × size` 的 RGBA 图标。
pub fn render(text: &str, background: [u8; 3], size: u32) -> Vec<u8> {
    const SAMPLES: usize = 4;
    let size_f = size as f64;
    let chars: Vec<char> = text.chars().collect();
    let count = chars.len().max(1);
    // 字间留一个点阵单元；横向撑满内边距内的宽度，纵向不超过可用高度，三位数时字会小一些。
    let pad = size_f * 0.1;
    let units = (count * GLYPH_W + count - 1) as f64;
    let cell_w = (size_f - 2.0 * pad) / units;
    let cell_h = (cell_w * 1.35).min((size_f - 2.0 * pad) / GLYPH_H as f64);
    let text_w = cell_w * units;
    let text_h = cell_h * GLYPH_H as f64;
    let left = (size_f - text_w) / 2.0;
    let top = (size_f - text_h) / 2.0;
    let radius = size_f * 0.22;

    let cell = |x: f64, y: f64| -> bool {
        if x < left || y < top {
            return false;
        }
        let column = ((x - left) / cell_w) as usize;
        let row = ((y - top) / cell_h) as usize;
        let (index, offset) = (column / (GLYPH_W + 1), column % (GLYPH_W + 1));
        if row >= GLYPH_H || index >= chars.len() || offset >= GLYPH_W {
            return false;
        }
        glyph(chars[index])[row] >> (GLYPH_W - 1 - offset) & 1 == 1
    };
    // 笔画向右加粗半个单元，缩到 16 像素时仍有整像素宽的笔画。
    let bold = cell_w * 0.5;
    let ink = |x: f64, y: f64| cell(x, y) || cell(x - bold, y);
    // 圆角矩形色块：四角按圆弧裁掉。
    let inside = |x: f64, y: f64| -> bool {
        let dx = (radius - x).max(x - (size_f - radius)).max(0.0);
        let dy = (radius - y).max(y - (size_f - radius)).max(0.0);
        dx * dx + dy * dy <= radius * radius
    };

    let mut pixels = Vec::with_capacity((size * size * 4) as usize);
    for py in 0..size {
        for px in 0..size {
            let (mut fill, mut text_hits) = (0usize, 0usize);
            for sy in 0..SAMPLES {
                for sx in 0..SAMPLES {
                    let x = px as f64 + (sx as f64 + 0.5) / SAMPLES as f64;
                    let y = py as f64 + (sy as f64 + 0.5) / SAMPLES as f64;
                    if inside(x, y) {
                        fill += 1;
                        if ink(x, y) {
                            text_hits += 1;
                        }
                    }
                }
            }
            let total = (SAMPLES * SAMPLES) as f64;
            let alpha = fill as f64 / total;
            // 白字盖在色块上；颜色用未预乘的值，边缘只靠 alpha 过渡。
            let white = if fill == 0 { 0.0 } else { text_hits as f64 / fill as f64 };
            for channel in background {
                pixels.push((channel as f64 + (255.0 - channel as f64) * white).round() as u8);
            }
            pixels.push((alpha * 255.0).round() as u8);
        }
    }
    pixels
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn labels_round_and_clamp() {
        assert_eq!(label(Some(12.4)), "12");
        assert_eq!(label(Some(99.6)), "100");
        assert_eq!(label(Some(140.0)), "100");
        assert_eq!(label(None), "--");
        assert_eq!(label(Some(f64::NAN)), "--");
    }

    #[test]
    fn parses_colors() {
        assert_eq!(parse_color("#ff453a"), [0xff, 0x45, 0x3a]);
        assert_eq!(parse_color("red"), NEUTRAL);
    }

    #[test]
    fn renders_background_and_white_digits() {
        let size = 32;
        let pixels = render("88", [0x10, 0x20, 0x30], size);
        assert_eq!(pixels.len(), (size * size * 4) as usize);
        let at = |x: u32, y: u32| &pixels[((y * size + x) * 4) as usize..][..4];
        // 角落在圆角之外，完全透明；色块边上不压字的地方是背景色。
        assert_eq!(at(0, 0)[3], 0);
        assert_eq!(at(16, 1), &[0x10, 0x20, 0x30, 255]);
        // 至少有一部分像素是纯白的字。
        assert!(pixels.chunks(4).any(|p| p == [255, 255, 255, 255]));
    }
}
