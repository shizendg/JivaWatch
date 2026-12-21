//! 动态托盘图标：每项指标一个圆角色块，上行是读数，下行是指标简称，与 Mac 版菜单栏的两行排列一致。
//! 使用内置点阵字形和超采样抗锯齿。Windows 的两行文字和 Linux 的简称按 16 像素托盘对齐。

#[cfg(target_os = "linux")]
mod linux;

/// 平时的色块颜色：深灰，在浅色与深色任务栏上都看得清白字。
pub const NEUTRAL: [u8; 3] = [0x3a, 0x3a, 0x3c];

const GLYPH_H: usize = 7;
/// 字形宽度与 7 行点阵；每行的有效位靠右，最高有效位在左。
type Glyph = (usize, [u8; GLYPH_H]);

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

fn glyph(ch: char) -> Glyph {
    if let Some(d) = ch.to_digit(10) {
        return (5, DIGITS[d as usize]);
    }
    let rows = match ch {
        // 小数点只占一列，四位读数（如 1.2M）仍放得下。
        '.' => return (1, [0, 0, 0, 0, 0, 0, 1]),
        'C' => [0b01110, 0b10001, 0b10000, 0b10000, 0b10000, 0b10001, 0b01110],
        'D' => [0b11100, 0b10010, 0b10001, 0b10001, 0b10001, 0b10010, 0b11100],
        'E' => [0b11111, 0b10000, 0b10000, 0b11110, 0b10000, 0b10000, 0b11111],
        'G' => [0b01110, 0b10001, 0b10000, 0b10111, 0b10001, 0b10001, 0b01111],
        'I' => [0b01110, 0b00100, 0b00100, 0b00100, 0b00100, 0b00100, 0b01110],
        'K' => [0b10001, 0b10010, 0b10100, 0b11000, 0b10100, 0b10010, 0b10001],
        'M' => [0b10001, 0b11011, 0b10101, 0b10101, 0b10001, 0b10001, 0b10001],
        'N' => [0b10001, 0b10001, 0b11001, 0b10101, 0b10011, 0b10001, 0b10001],
        'P' => [0b11110, 0b10001, 0b10001, 0b11110, 0b10000, 0b10000, 0b10000],
        'S' => [0b01111, 0b10000, 0b10000, 0b01110, 0b00001, 0b00001, 0b11110],
        'T' => [0b11111, 0b00100, 0b00100, 0b00100, 0b00100, 0b00100, 0b00100],
        'U' => [0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b01110],
        // 其余字符（含没有读数时的短横）画成居中的一横。
        _ => [0, 0, 0, 0b11111, 0, 0, 0],
    };
    (5, rows)
}

/// Windows 下行的五行点阵。每个字母最多四列，两个字间隙各占一列，左右各留一列。
#[cfg(target_os = "windows")]
fn caption_glyph(ch: char) -> Glyph {
    let rows = match ch {
        'C' => [0b0111, 0b1000, 0b1000, 0b1000, 0b0111],
        'D' => [0b1110, 0b1001, 0b1001, 0b1001, 0b1110],
        'E' => [0b1111, 0b1000, 0b1110, 0b1000, 0b1111],
        'K' => [0b1001, 0b1010, 0b1100, 0b1010, 0b1001],
        'M' => [0b1001, 0b1111, 0b1111, 0b1001, 0b1001],
        'N' => [0b1001, 0b1101, 0b1011, 0b1001, 0b1001],
        'P' => [0b1110, 0b1001, 0b1110, 0b1000, 0b1000],
        'S' => [0b0111, 0b1000, 0b0110, 0b0001, 0b1110],
        'T' => return (3, [0b111, 0b010, 0b010, 0b010, 0b010, 0, 0]),
        'U' => [0b1001, 0b1001, 0b1001, 0b1001, 0b0110],
        _ => return glyph(ch),
    };
    (4, [rows[0], rows[1], rows[2], rows[3], rows[4], 0, 0])
}

/// 三至四字符的读数压窄数字和单位，最长的 999M 连同字间隙正好占 16 列。
#[cfg(target_os = "windows")]
fn narrow_glyph(ch: char) -> Glyph {
    let rows = match ch {
        '0' => [0b010, 0b101, 0b101, 0b101, 0b101, 0b101, 0b010],
        '1' => [0b010, 0b110, 0b010, 0b010, 0b010, 0b010, 0b111],
        '2' => [0b110, 0b001, 0b001, 0b010, 0b100, 0b100, 0b111],
        '3' => [0b110, 0b001, 0b001, 0b010, 0b001, 0b001, 0b110],
        '4' => [0b101, 0b101, 0b101, 0b111, 0b001, 0b001, 0b001],
        '5' => [0b111, 0b100, 0b100, 0b110, 0b001, 0b001, 0b110],
        '6' => [0b011, 0b100, 0b100, 0b110, 0b101, 0b101, 0b010],
        '7' => [0b111, 0b001, 0b001, 0b010, 0b010, 0b100, 0b100],
        '8' => [0b010, 0b101, 0b101, 0b010, 0b101, 0b101, 0b010],
        '9' => [0b010, 0b101, 0b101, 0b011, 0b001, 0b001, 0b110],
        'G' => return (4, [0b0111, 0b1000, 0b1000, 0b1011, 0b1001, 0b1001, 0b0111]),
        'K' => return (4, [0b1001, 0b1001, 0b1010, 0b1100, 0b1010, 0b1001, 0b1001]),
        'M' => return (4, [0b1001, 0b1111, 0b1111, 0b1001, 0b1001, 0b1001, 0b1001]),
        _ => return glyph(ch),
    };
    (3, rows)
}

/// 图标上行显示的内容。
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Reading {
    Text(String),
    /// 热状态等级，0（正常）到 3（危急），画成逐级升高的四根柱，点亮的柱数为等级加一。
    Level(u8),
}

/// 百分比读数：四舍五入后的整数，没有读数时显示两条短横。
pub fn percent(value: Option<f64>) -> String {
    match value {
        Some(value) if value.is_finite() => format!("{}", value.round().clamp(0.0, 100.0) as u32),
        _ => "--".to_string(),
    }
}

/// 网速读数：上传与下载之和，十进制单位，最多四个字符，如 0K、8.4K、356K、1.2M、48M。
pub fn rate(bytes_per_second: Option<f64>) -> String {
    let Some(value) = bytes_per_second.filter(|v| v.is_finite() && *v >= 0.0) else {
        return "--".to_string();
    };
    if value < 50.0 {
        return "0K".to_string();
    }
    // 不到 9.95 时保留一位小数；取整后不到 1000 时用整数；否则进位到下一个单位，避免出现 1000K。
    for (unit, scale) in [("K", 1e3), ("M", 1e6)] {
        let scaled = value / scale;
        if scaled < 9.95 {
            return format!("{scaled:.1}{unit}");
        }
        if scaled.round() < 1_000.0 {
            return format!("{}{unit}", scaled.round());
        }
    }
    let gigabytes = value / 1e9;
    if gigabytes < 9.95 {
        format!("{gigabytes:.1}G")
    } else {
        format!("{}G", gigabytes.round().min(999.0))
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

/// 一行点阵文字的排版：从 `left`、`top` 起，每个点阵单元 `cell_w × cell_h`。
struct TextRow {
    glyphs: Vec<Glyph>,
    left: f64,
    top: f64,
    cell_w: f64,
    cell_h: f64,
    /// 笔画向右加粗的比例（以单元宽度计）。
    bold: f64,
}

impl TextRow {
    /// 32 像素图标中每个笔画和字间隙都占完整的 2 × 2 像素，缩小一半后仍有实心像素。
    #[cfg(target_os = "windows")]
    fn windows_row(text: &str, is_caption: bool) -> Self {
        let shape = if is_caption {
            caption_glyph
        } else if text.len() > 2 {
            narrow_glyph
        } else {
            glyph
        };
        let glyphs: Vec<_> = text.chars().map(shape).collect();
        let left = ((16.0 - Self::units(&glyphs)) / 2.0).floor() * 2.0;
        Self {
            glyphs,
            left,
            top: if is_caption { 20.0 } else { 4.0 },
            cell_w: 2.0,
            cell_h: 2.0,
            bold: 0.0,
        }
    }

    /// 字间留一个单元；单元宽度先撑满可用宽度，再受高度、宽高比和 `max_cell` 限制，最后水平居中。
    fn layout(text: &str, size: f64, top: f64, height: f64, max_cell: f64, bold: f64) -> Self {
        let glyphs: Vec<Glyph> = text.chars().map(glyph).collect();
        let units = Self::units(&glyphs);
        let pad = size * 0.09;
        let cell_w = ((size - 2.0 * pad) / units).min(max_cell);
        let cell_h = (cell_w * 1.3).min(height / GLYPH_H as f64);
        // 单元不宽于高的 1.1 倍：一位数的读数保持正常字形并居中，不会被横向拉满。
        let cell_w = cell_w.min(cell_h * 1.1);
        let left = (size - cell_w * units) / 2.0;
        let top = top + (height - cell_h * GLYPH_H as f64) / 2.0;
        Self {
            glyphs,
            left,
            top,
            cell_w,
            cell_h,
            bold,
        }
    }

    fn units(glyphs: &[Glyph]) -> f64 {
        let width: usize = glyphs.iter().map(|(w, _)| w + 1).sum();
        width.saturating_sub(1).max(1) as f64
    }

    fn cell(&self, x: f64, y: f64) -> bool {
        if x < self.left || y < self.top {
            return false;
        }
        let row = ((y - self.top) / self.cell_h) as usize;
        if row >= GLYPH_H {
            return false;
        }
        let mut column = ((x - self.left) / self.cell_w) as usize;
        for (width, rows) in &self.glyphs {
            if column < *width {
                return rows[row] >> (width - 1 - column) & 1 == 1;
            }
            if column == *width {
                return false;
            }
            column -= width + 1;
        }
        false
    }

    /// 读数向右加粗半个单元，缩到 16 像素时仍有整像素宽的笔画；简称加粗得少，M、N 的斜笔不会糊成一块。
    fn ink(&self, x: f64, y: f64) -> bool {
        self.cell(x, y) || self.cell(x - self.cell_w * self.bold, y)
    }
}

/// 上行内容在图标中的落笔方式：亮度 0 到 1，0 表示露出底色。
enum Upper {
    Text(TextRow),
    Bars {
        lit: u8,
        left: f64,
        top: f64,
        width: f64,
        height: f64,
    },
}

impl Upper {
    fn shade(&self, x: f64, y: f64) -> f64 {
        match self {
            Self::Text(row) => f64::from(u8::from(row.ink(x, y))),
            Self::Bars {
                lit,
                left,
                top,
                width,
                height,
            } => {
                // 四根等宽柱、三道间隙，柱宽是间隙的两倍；柱高从 40% 升到 100%。
                let unit = width / 11.0;
                let offset = x - left;
                if offset < 0.0 || offset >= *width || y >= top + height {
                    return 0.0;
                }
                let index = (offset / (unit * 3.0)) as u8;
                if offset - f64::from(index) * unit * 3.0 >= unit * 2.0 || index > 3 {
                    return 0.0;
                }
                let bar_top = top + height * (1.0 - (0.4 + 0.2 * f64::from(index)));
                if y < bar_top {
                    0.0
                } else if index < *lit {
                    1.0
                } else {
                    // 未点亮的柱保留淡淡的轮廓，看得出总共四级。
                    0.3
                }
            }
        }
    }
}

/// 画出 `size × size` 的 RGBA 图标：上行读数，下行简称。
pub fn render(reading: &Reading, caption: &str, background: [u8; 3], size: u32) -> Vec<u8> {
    const SAMPLES: usize = 4;
    let size_f = size as f64;
    let pad = size_f * 0.09;
    let inner = size_f - 2.0 * pad;
    // 下行约占三分之一高度；简称统一三个字母，按三个字符的宽度定字号，各项图标的简称一样大。
    let caption_h = inner * 0.34;
    let gap = inner * 0.05;
    let upper_h = inner - caption_h - gap;
    let text_row = |text: &str, is_caption: bool| {
        #[cfg(target_os = "windows")]
        if size == 32 {
            return TextRow::windows_row(text, is_caption);
        }
        if is_caption {
            TextRow::layout(text, size_f, pad + upper_h + gap, caption_h, inner / 17.0, 0.3)
        } else {
            TextRow::layout(text, size_f, pad, upper_h, f64::INFINITY, 0.5)
        }
    };
    #[cfg(target_os = "linux")]
    let caption_row = linux::caption_row(caption, size_f);
    #[cfg(not(target_os = "linux"))]
    let caption_row = text_row(caption, true);
    let upper = match reading {
        Reading::Text(text) => Upper::Text(text_row(text, false)),
        Reading::Level(level) => {
            let width = inner * 0.72;
            Upper::Bars {
                lit: level.min(&3) + 1,
                left: (size_f - width) / 2.0,
                top: pad + upper_h * 0.08,
                width,
                height: upper_h * 0.84,
            }
        }
    };
    let radius = size_f * 0.22;
    // 圆角矩形色块：四角按圆弧裁掉。
    let inside = |x: f64, y: f64| -> bool {
        let dx = (radius - x).max(x - (size_f - radius)).max(0.0);
        let dy = (radius - y).max(y - (size_f - radius)).max(0.0);
        dx * dx + dy * dy <= radius * radius
    };
    // 简称比读数稍暗，读数是视觉重点。
    let shade = |x: f64, y: f64| upper.shade(x, y).max(if caption_row.ink(x, y) { 0.8 } else { 0.0 });

    let mut pixels = Vec::with_capacity((size * size * 4) as usize);
    for py in 0..size {
        for px in 0..size {
            let (mut fill, mut white) = (0usize, 0.0);
            for sy in 0..SAMPLES {
                for sx in 0..SAMPLES {
                    let x = px as f64 + (sx as f64 + 0.5) / SAMPLES as f64;
                    let y = py as f64 + (sy as f64 + 0.5) / SAMPLES as f64;
                    if inside(x, y) {
                        fill += 1;
                        white += shade(x, y);
                    }
                }
            }
            let alpha = fill as f64 / (SAMPLES * SAMPLES) as f64;
            // 白字盖在色块上；颜色用未预乘的值，边缘只靠 alpha 过渡。
            let white = if fill == 0 { 0.0 } else { white / fill as f64 };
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
    fn percents_round_and_clamp() {
        assert_eq!(percent(Some(12.4)), "12");
        assert_eq!(percent(Some(99.6)), "100");
        assert_eq!(percent(Some(140.0)), "100");
        assert_eq!(percent(None), "--");
        assert_eq!(percent(Some(f64::NAN)), "--");
    }

    #[test]
    fn rates_fit_in_four_characters() {
        assert_eq!(rate(None), "--");
        assert_eq!(rate(Some(20.0)), "0K");
        assert_eq!(rate(Some(840.0)), "0.8K");
        assert_eq!(rate(Some(8_449.0)), "8.4K");
        assert_eq!(rate(Some(9_960.0)), "10K");
        assert_eq!(rate(Some(356_400.0)), "356K");
        assert_eq!(rate(Some(999_600.0)), "1.0M");
        assert_eq!(rate(Some(1_240_000.0)), "1.2M");
        assert_eq!(rate(Some(48_000_000.0)), "48M");
        assert_eq!(rate(Some(2_500_000_000.0)), "2.5G");
        for value in [
            0.0,
            51.0,
            9_949.0,
            99_499.0,
            999_499.0,
            9_949_999.0,
            999_499_999.0,
            5e12,
        ] {
            assert!(
                rate(Some(value)).chars().count() <= 4,
                "{value} → {}",
                rate(Some(value))
            );
        }
    }

    #[test]
    fn parses_colors() {
        assert_eq!(parse_color("#ff453a"), [0xff, 0x45, 0x3a]);
        assert_eq!(parse_color("red"), NEUTRAL);
    }

    #[test]
    fn renders_background_reading_and_caption() {
        let size = 32;
        let pixels = render(&Reading::Text("88".into()), "MEM", [0x10, 0x20, 0x30], size);
        assert_eq!(pixels.len(), (size * size * 4) as usize);
        let at = |x: u32, y: u32| &pixels[((y * size + x) * 4) as usize..][..4];
        // 角落在圆角之外，完全透明；色块边上不压字的地方是背景色。
        assert_eq!(at(0, 0)[3], 0);
        assert_eq!(at(16, 1), &[0x10, 0x20, 0x30, 255]);
        let white_rows = |range: std::ops::Range<u32>| {
            range
                .filter(|y| (0..size).any(|x| at(x, *y) == [255, 255, 255, 255]))
                .count()
        };
        // 上半部有纯白的读数；下半部的简称较暗，不出现纯白。
        assert!(white_rows(0..20) > 0);
        assert_eq!(white_rows(24..32), 0);
        assert!((24..32).any(|y| (0..size).any(|x| at(x, y)[0] > 0x80)));
    }

    /// 将实际 RGBA 图标按 2 × 2 取均值，检查 100% 缩放时是否保留实心笔画和完整字间隙。
    #[cfg(target_os = "windows")]
    fn half_size_rows(text: &str, caption: &str) -> Vec<String> {
        let pixels = render(&Reading::Text(text.into()), caption, NEUTRAL, 32);
        (0..16)
            .map(|y| {
                (0..16)
                    .map(|x| {
                        let start = (y * 2 * 32 + x * 2) * 4;
                        let sum: u16 = [0, 4, 128, 132].map(|i| u16::from(pixels[start + i])).iter().sum();
                        match sum / 4 {
                            210.. => '#',
                            0..=60 => '.',
                            _ => '?',
                        }
                    })
                    .collect()
            })
            .collect()
    }

    #[cfg(target_os = "windows")]
    #[test]
    fn windows_percent_and_caption_keep_solid_strokes() {
        let rows = half_size_rows("88", "MEM");
        assert_eq!(rows[2], "...###...###....");
        assert_eq!(rows[3], "..#...#.#...#...");
        assert_eq!(rows[9], "................");
        assert_eq!(rows[10], ".#..#.####.#..#.");
        for caption in ["CPU", "MEM", "DSK", "TMP", "NET"] {
            let rows = half_size_rows("100", caption);
            assert!(
                rows[10..15]
                    .iter()
                    .all(|line| line.contains('#') && !line.contains('?'))
            );
        }
    }

    #[cfg(target_os = "windows")]
    #[test]
    fn windows_four_char_rates_keep_decimal_point_and_unit() {
        let rows = half_size_rows("178K", "NET");
        assert_eq!(rows[2], ".#..###..#..#..#");
        assert_eq!(rows[10], ".#..#.####.###..");
        let rows = half_size_rows("1.2M", "NET");
        assert_eq!(rows[8], ".###.#.###.#..#.");
        assert!(rows[2..8].iter().all(|line| line.as_bytes()[5] == b'.'));
    }

    #[test]
    fn single_digit_keeps_its_proportions() {
        let size = 32;
        let ink_columns = |text: &str| {
            let pixels = render(&Reading::Text(text.into()), "CPU", NEUTRAL, size);
            (0..size)
                .filter(|x| (0..18).any(|y| pixels[((y * size + x) * 4) as usize] == 255))
                .count()
        };
        // 一位数不被拉满整个图标，占的宽度明显少于两位数。
        assert!(ink_columns("8") * 3 < ink_columns("88") * 2);
    }

    #[test]
    fn level_lights_bars_from_the_left() {
        let size = 32;
        let lit = |level| {
            let pixels = render(&Reading::Level(level), "TMP", NEUTRAL, size);
            (0..size)
                .filter(|x| (0..20).any(|y| pixels[((y * size + x) * 4) as usize] == 255))
                .count()
        };
        // 等级越高，点亮的柱越多，纯白像素覆盖的列越多。
        assert!(lit(0) < lit(1) && lit(1) < lit(2) && lit(2) < lit(3));
    }
}
