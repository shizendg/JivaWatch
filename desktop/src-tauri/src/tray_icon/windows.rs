//! Windows 任务栏上的透明双行图标。颜色跟随系统任务栏，与应用窗口的外观设置独立。

use super::{Glyph, Reading, TextRow, Upper, glyph, rate};
use crate::{Prefs, Snapshot, TRAY_ICON_SIZE, TrayItem, tray_reading};

type Color = [u8; 3];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Palette {
    text: Color,
    muted: Color,
    up: Color,
    down: Color,
}

impl Palette {
    const LIGHT: Self = Self {
        text: [0x1d, 0x1d, 0x1f],
        muted: [0x38, 0x38, 0x3d],
        up: [0xa5, 0x48, 0x00],
        down: [0x13, 0x73, 0x33],
    };
    const DARK: Self = Self {
        text: [0xf1, 0xf1, 0xf2],
        muted: [0xdf, 0xdf, 0xe3],
        up: [0xff, 0xaa, 0x52],
        down: [0x65, 0xd9, 0x7d],
    };

    /// 每轮刷新只读一次系统主题；旧版 Windows 没有此项时沿用深色任务栏配色。
    pub fn taskbar() -> Self {
        #[link(name = "advapi32")]
        unsafe extern "system" {
            fn RegGetValueA(
                key: isize,
                path: *const std::ffi::c_char,
                name: *const std::ffi::c_char,
                flags: u32,
                kind: *mut u32,
                value: *mut std::ffi::c_void,
                size: *mut u32,
            ) -> u32;
        }
        let mut light = 0u32;
        let mut size = size_of::<u32>() as u32;
        // 键名均为固定 ASCII 串，只允许读 DWORD，缓冲区在调用期间始终有效。
        let status = unsafe {
            RegGetValueA(
                0x8000_0001u32 as i32 as isize, // HKEY_CURRENT_USER
                cr"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize".as_ptr(),
                c"SystemUsesLightTheme".as_ptr(),
                0x10, // RRF_RT_REG_DWORD
                std::ptr::null_mut(),
                std::ptr::from_mut(&mut light).cast(),
                &mut size,
            )
        };
        if status == 0 && light != 0 {
            Self::LIGHT
        } else {
            Self::DARK
        }
    }
}

/// 缓存包含两行最终显示内容和颜色。同一读数下切换系统主题、告警色或图标顺序也会触发重画。
#[derive(Debug, PartialEq, Eq)]
pub enum Badge {
    Metric {
        reading: Reading,
        caption: &'static str,
        text: Color,
        muted: Color,
    },
    Network {
        upload: String,
        download: String,
        palette: Palette,
    },
}

impl Badge {
    /// 复用百分比与阈值判定，网速按方向分别换算，任一方向缺失都不影响另一行。
    pub fn new(item: TrayItem, prefs: &Prefs, snapshot: &Snapshot, palette: Palette) -> Self {
        if item == TrayItem::Network {
            let speed = |value| match rate(value) {
                text if text == "--" => "—".into(),
                text => text,
            };
            return Self::Network {
                upload: speed(snapshot.upload),
                download: speed(snapshot.download),
                palette,
            };
        }
        let (mut reading, caption, alert) = tray_reading(item, prefs, snapshot);
        if let Reading::Text(value) = &mut reading {
            if value == "--" {
                *value = "—".into();
            } else {
                value.push('%');
            }
        }
        Self::Metric {
            reading,
            caption: if item == TrayItem::Disk { "DISK" } else { caption },
            text: alert.unwrap_or(palette.text),
            muted: alert.unwrap_or(palette.muted),
        }
    }

    /// 在 16 × 16 网格上排版，再放大成 32 × 32 RGBA，100% 缩放时笔画和间隙仍占完整像素。
    pub fn render(&self) -> Vec<u8> {
        let (upper, lower, top_color, bottom_color) = match self {
            Self::Metric {
                reading,
                caption,
                text,
                muted,
            } => {
                let upper = match reading {
                    Reading::Text(value) => Upper::Text(row(value, 0, false)),
                    Reading::Level(level) => Upper::Bars {
                        lit: level.min(&3) + 1,
                        left: 2.0,
                        top: 1.0,
                        width: 11.0,
                        height: 7.0,
                    },
                };
                (upper, row(caption, 9, true), text, muted)
            }
            Self::Network {
                upload,
                download,
                palette,
            } => (
                Upper::Text(row(upload, 0, false)),
                row(download, 9, false),
                &palette.up,
                &palette.down,
            ),
        };
        let mut pixels = Vec::with_capacity((TRAY_ICON_SIZE * TRAY_ICON_SIZE * 4) as usize);
        let center = |index: u32| f64::from(index * 16 / TRAY_ICON_SIZE) + 0.5;
        for y in (0..TRAY_ICON_SIZE).map(center) {
            for x in (0..TRAY_ICON_SIZE).map(center) {
                let (color, alpha) = if lower.cell(x, y) {
                    (bottom_color, 255)
                } else {
                    match upper.shade(x, y) {
                        0.0 => (&[0, 0, 0], 0),
                        1.0 => (top_color, 255),
                        _ => (top_color, 71), // 未点亮的热状态柱保留 28% 不透明度。
                    }
                };
                pixels.extend_from_slice(color);
                pixels.push(alpha);
            }
        }
        pixels
    }
}

/// 百分比高 8 行，简称高 7 行，中间留 1 行。网速上下各 7 行，方向之间留 2 行。
fn row(text: &str, top: u8, is_caption: bool) -> TextRow {
    let glyphs: Vec<_> = text
        .chars()
        .map(|ch| match ch {
            '—' => (8, [0, 0, 0, 0xff, 0, 0, 0]),
            '%' => (4, [0b1101, 0b1101, 0b0010, 0b0110, 0b0100, 0b1011, 0b1011]),
            _ if is_caption => caption_glyph(ch),
            // 84K 只收窄单位，1.2M 的小数点省出空间可用全宽 M。100% 和 999M 均需窄数字。
            'K' | 'M' | 'G' if text.len() >= 3 && !text.contains('.') => narrow_glyph(ch),
            '0'..='9' if text.len() == 4 => narrow_glyph(ch),
            _ => glyph(ch),
        })
        .collect();
    TextRow {
        left: ((16.0 - TextRow::units(&glyphs)) / 2.0).floor(),
        top: f64::from(top),
        glyphs,
        cell_w: 1.0,
        cell_h: if text.ends_with('%') { 8.0 / 7.0 } else { 1.0 },
        bold: 0.0,
    }
}

/// 简称与读数共用七行点阵。CPU、MEM、TMP 只收窄一个字母，DISK 的 I 只占一列，
/// 四种简称都能在 16 列内保留完整的一列字间距。
fn caption_glyph(ch: char) -> Glyph {
    let rows = match ch {
        'D' => [0b1110, 0b1001, 0b1001, 0b1001, 0b1001, 0b1001, 0b1110],
        'E' => [0b1111, 0b1000, 0b1000, 0b1110, 0b1000, 0b1000, 0b1111],
        'I' => return (1, [1; 7]),
        'K' => return narrow_glyph(ch),
        'P' => [0b1110, 0b1001, 0b1001, 0b1110, 0b1000, 0b1000, 0b1000],
        'S' => [0b0111, 0b1000, 0b1000, 0b0110, 0b0001, 0b0001, 0b1110],
        _ => return glyph(ch),
    };
    (4, rows)
}

/// 三至四字符的读数压窄数字和单位，最长的 999M 连同字间隙正好占 16 列。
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

#[cfg(test)]
mod tests {
    use super::*;

    /// 检查实际 RGBA 中每个 2 × 2 区块颜色相同，缩到 16 像素后只留下指定前景色和透明像素。
    fn half_size_rows(badge: &Badge, top: Color, bottom: Color) -> Vec<String> {
        let pixels = badge.render();
        assert_eq!(pixels.len(), 32 * 32 * 4);
        (0..16)
            .map(|y| {
                (0..16)
                    .map(|x| {
                        let start = (y * 2 * 32 + x * 2) * 4;
                        let pixel = &pixels[start..start + 4];
                        for offset in [4, 128, 132] {
                            assert_eq!(&pixels[start + offset..][..4], pixel);
                        }
                        if pixel == [0; 4] {
                            '.'
                        } else {
                            assert_eq!(pixel[3], 255);
                            assert_eq!(pixel[..3], if y < 8 { top } else { bottom });
                            '#'
                        }
                    })
                    .collect()
            })
            .collect()
    }

    #[test]
    fn percentages_and_captions_fill_the_icon_with_a_clear_gap() {
        let snapshot = Snapshot {
            cpu: Some(7.0),
            memory_used: Some(88),
            memory_total: Some(100),
            disk_available: Some(0),
            disk_total: Some(100),
            ..Snapshot::default()
        };
        let palette = Palette::LIGHT;
        let rows = |item| {
            half_size_rows(
                &Badge::new(item, &Prefs::default(), &snapshot, palette),
                palette.text,
                palette.muted,
            )
        };
        for item in [TrayItem::Cpu, TrayItem::Memory, TrayItem::Disk, TrayItem::Thermal] {
            let pixels = rows(item);
            if item != TrayItem::Thermal {
                assert!(pixels[..8].iter().all(|line| line.contains('#')));
            }
            assert_eq!(pixels[8], "................");
            assert!(pixels[9..].iter().all(|line| line.contains('#')));
        }
        let memory = rows(TrayItem::Memory);
        assert_eq!(memory[0], ".###...###..##.#");
        // M 的两条斜笔在第二行留白，到第三行才在中间一列相交。
        assert_eq!(memory[9], "#...#.####.#...#");
        assert_eq!(memory[10], "##.##.#....##.##");
        assert_eq!(memory[11], "#.#.#.#....#.#.#");
        let disk = rows(TrayItem::Disk);
        assert_eq!(disk[0], ".#...#...#..##.#");
        assert_eq!(disk[9], "###..#..###.#..#");
    }

    #[test]
    fn system_theme_refreshes_both_rows_and_alert_overrides_them() {
        let snapshot = Snapshot {
            cpu: Some(89.5),
            ..Snapshot::default()
        };
        let mut prefs = Prefs::default();
        let cpu = |prefs: &Prefs, palette| Badge::new(TrayItem::Cpu, prefs, &snapshot, palette);
        let light = cpu(&prefs, Palette::LIGHT);
        let dark = cpu(&prefs, Palette::DARK);
        assert_ne!(light, dark);
        assert_eq!(
            half_size_rows(&light, Palette::LIGHT.text, Palette::LIGHT.muted),
            half_size_rows(&dark, Palette::DARK.text, Palette::DARK.muted)
        );
        prefs.alerts.cpu.enabled = true;
        prefs.alerts.cpu.threshold = 90;
        prefs.alerts.cpu.color = "#123abc".into();
        let color = [0x12, 0x3a, 0xbc];
        let rows = half_size_rows(&cpu(&prefs, Palette::LIGHT), color, color);
        assert!(rows[1].contains('#') && rows[10].contains('#'));
    }

    #[test]
    fn upload_and_download_keep_independent_rates_and_colors() {
        let mut snapshot = Snapshot {
            upload: Some(1_200_000.0),
            download: Some(178_000.0),
            ..Snapshot::default()
        };
        for palette in [Palette::LIGHT, Palette::DARK] {
            let badge = Badge::new(TrayItem::Network, &Prefs::default(), &snapshot, palette);
            let rows = half_size_rows(&badge, palette.up, palette.down);
            assert_eq!(rows[6], "###.#.###.#...#.");
            assert_eq!(rows[9], ".#..###..#..#..#");
            assert!(rows[..6].iter().all(|line| line.as_bytes()[4] == b'.'));
        }
        let palette = Palette::DARK;
        snapshot.upload = Some(84_000.0);
        snapshot.download = None;
        let badge = Badge::new(TrayItem::Network, &Prefs::default(), &snapshot, palette);
        let rows = half_size_rows(&badge, palette.up, palette.down);
        assert_eq!(rows[0], ".###.....#..#..#");
        assert_eq!(rows[12], "....########....");
    }

    #[test]
    fn missing_thermal_level_displays_a_single_dash() {
        let palette = Palette::DARK;
        let badge = Badge::new(TrayItem::Thermal, &Prefs::default(), &Snapshot::default(), palette);
        let rows = half_size_rows(&badge, palette.text, palette.muted);
        assert_eq!(rows[3], "....########....");
        assert_eq!(rows[9], "#####.#...#.###.");
    }
}
