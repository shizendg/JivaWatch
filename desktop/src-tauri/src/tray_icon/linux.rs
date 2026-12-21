//! GNOME 默认把图标缩到 16 × 16。先在这个网格上排字，再把每一笔放大为完整的 2 × 2 像素。

use super::{Glyph, Reading, glyph, rate};
use crate::{Prefs, Snapshot, TRAY_ICON_SIZE, TrayItem, tray_reading};

type Panel = [[[u8; 4]; 16]; 16];

/// 用最终显示的读数作缓存键，原始数值变化但显示精度内相同时不重画。
#[derive(Debug, PartialEq, Eq)]
pub enum Badge {
    Metric {
        reading: Reading,
        caption: &'static str,
        alert: Option<[u8; 3]>,
    },
    Network {
        upload: String,
        download: String,
    },
}

/// 四字符读数的数字宽三列，K、M、G 宽四列。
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

/// 字间留一列，整行居中并对齐到 bottom 之前。百分比占八行，简称和单向网速各占七行。
fn draw_text(panel: &mut Panel, text: &str, bottom: usize, color: [u8; 4], is_caption: bool) {
    let glyphs: Vec<_> = text
        .chars()
        .map(|ch| match ch {
            _ if is_caption => caption_glyph(ch),
            '%' => (4, [0b1101, 0b1101, 0b0010, 0b0110, 0b0100, 0b1011, 0b1011]),
            '0'..='9' if text.len() < 4 => glyph(ch),
            _ => narrow_glyph(ch),
        })
        .collect();
    let width: usize = glyphs.iter().map(|(w, _)| w + 1).sum::<usize>().saturating_sub(1);
    debug_assert!(width <= 16, "托盘读数过宽：{text}");
    let mut left = 16_usize.saturating_sub(width) / 2;
    // 与 Windows 相同，将七行点阵的中间一行重复一次，放大百分比时保留完整像素。
    let scanlines: &[usize] = if text.ends_with('%') {
        &[0, 1, 2, 3, 3, 4, 5, 6]
    } else {
        &[0, 1, 2, 3, 4, 5, 6]
    };
    let band = &mut panel[bottom - scanlines.len()..bottom];
    for (width, rows) in glyphs {
        for (&source, row) in scanlines.iter().zip(band.iter_mut()) {
            let bits = rows[source];
            for (column, pixel) in row.iter_mut().skip(left).take(width).enumerate() {
                if bits & (1 << (width - column - 1)) != 0 {
                    *pixel = color;
                }
            }
        }
        left += width + 1;
    }
}

impl Badge {
    /// 复用通用读数和告警判定。网速按方向分别换算，缓存保留两行，合计不变也能刷新。
    pub fn new(item: TrayItem, prefs: &Prefs, snapshot: &Snapshot) -> Self {
        if item == TrayItem::Network {
            let speed = |value| match rate(value) {
                text if text == "--" => "—".into(),
                text => text,
            };
            return Self::Network {
                upload: speed(snapshot.upload),
                download: speed(snapshot.download),
            };
        }
        let (mut reading, caption, mut alert) = tray_reading(item, prefs, snapshot);
        if let Reading::Text(value) = &mut reading {
            if value == "--" {
                *value = "—".into();
                alert = None;
            } else {
                value.push('%');
            }
        }
        Self::Metric {
            reading,
            caption: if item == TrayItem::Disk { "DISK" } else { caption },
            alert,
        }
    }

    /// 输出透明底、未预乘的 RGBA。常规简称用高对比度浅灰色，告警时两行都用用户设置的颜色。
    pub fn render(&self) -> Vec<u8> {
        let mut panel = [[[0; 4]; 16]; 16];
        match self {
            Self::Metric {
                reading,
                caption,
                alert,
            } => {
                let [r, g, b] = alert.unwrap_or([255; 3]);
                let color = [r, g, b, 255];
                let muted = if alert.is_some() {
                    color
                } else {
                    [0xdf, 0xdf, 0xe3, 255]
                };
                draw_text(&mut panel, caption, 16, muted, true);
                match reading {
                    Reading::Text(text) => draw_text(&mut panel, text, 8, color, false),
                    Reading::Level(level) => {
                        // 原型柱高 40%、60%、80%、100%，在七行网格上取整，未点亮的柱保留 28% 不透明度。
                        for (index, height) in [3, 4, 6, 7].into_iter().enumerate() {
                            let alpha = if index <= usize::from(*level) { 255 } else { 71 };
                            let left = 2 + index * 3;
                            for row in &mut panel[8 - height..8] {
                                row[left..left + 2].fill([r, g, b, alpha]);
                            }
                        }
                    }
                }
            }
            Self::Network { upload, download } => {
                draw_text(&mut panel, upload, 7, [0xff, 0xaa, 0x52, 255], false);
                draw_text(&mut panel, download, 16, [0x65, 0xd9, 0x7d, 255], false);
            }
        }

        let size = TRAY_ICON_SIZE as usize;
        let mut pixels = Vec::with_capacity(size * size * 4);
        for y in 0..size {
            for x in 0..size {
                pixels.extend_from_slice(&panel[y * 16 / size][x * 16 / size]);
            }
        }
        pixels
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ThermalReading;
    use monitor_core::ThermalLevel;

    const CAPTION: [u8; 4] = [0xdf, 0xdf, 0xe3, 255];

    /// 从最终 RGBA 还原 16 像素托盘，逐格验证所有 2 × 2 像素同色，缩小后没有半个笔画。
    fn panel_for(badge: &Badge) -> Panel {
        let pixels = badge.render();
        assert_eq!(pixels.len(), 32 * 32 * 4);
        std::array::from_fn(|y| {
            std::array::from_fn(|x| {
                let start = (y * 2 * 32 + x * 2) * 4;
                let color = &pixels[start..start + 4];
                for offset in [4, 128, 132] {
                    assert_eq!(&pixels[start + offset..start + offset + 4], color);
                }
                color.try_into().unwrap()
            })
        })
    }

    /// 检查每行只含指定的前景色和透明空隙，并返回笔画位置。
    fn mask(row: &[[u8; 4]; 16], color: [u8; 4]) -> String {
        row.iter()
            .map(|pixel| {
                if *pixel == [0; 4] {
                    '.'
                } else {
                    assert_eq!(*pixel, color);
                    '#'
                }
            })
            .collect()
    }

    #[test]
    fn percentages_and_captions_fill_eight_and_seven_rows_with_a_gap() {
        let snapshot = Snapshot {
            cpu: Some(8.4),
            memory_used: Some(88),
            memory_total: Some(100),
            disk_available: Some(0),
            disk_total: Some(100),
            ..Snapshot::default()
        };
        for (item, text, caption, first_line, caption_line) in [
            (TrayItem::Cpu, "8%", "CPU", "....###..##.#...", ".###..###..#...#"),
            (TrayItem::Memory, "88%", "MEM", ".###...###..##.#", "#...#.####.#...#"),
            (TrayItem::Disk, "100%", "DISK", ".#...#...#..##.#", "###..#..###.#..#"),
        ] {
            let badge = Badge::new(item, &Prefs::default(), &snapshot);
            assert_eq!(
                badge,
                Badge::Metric {
                    reading: Reading::Text(text.into()),
                    caption,
                    alert: None
                }
            );
            let panel = panel_for(&badge);
            assert_eq!(mask(&panel[0], [255; 4]), first_line);
            assert_eq!(mask(&panel[9], CAPTION), caption_line);
            assert!(panel[..8].iter().all(|row| mask(row, [255; 4]).contains('#')));
            assert_eq!(panel[8], [[0; 4]; 16]);
            assert!(panel[9..].iter().all(|row| mask(row, CAPTION).contains('#')));
            if item == TrayItem::Memory {
                // 两个 M 各有五列，斜笔在第三行汇合。
                assert_eq!(mask(&panel[10], CAPTION), "##.##.#....##.##");
                assert_eq!(mask(&panel[11], CAPTION), "#.#.#.#....#.#.#");
            }
        }
    }

    #[test]
    fn every_percentage_keeps_the_percent_sign_and_caption_separate() {
        for value in 0..=100 {
            let panel = panel_for(&Badge::Metric {
                reading: Reading::Text(format!("{value}%")),
                caption: "CPU",
                alert: None,
            });
            let left = if value < 10 { 9 } else { 12 };
            for (row, expected) in panel
                .iter()
                .zip(["##.#", "##.#", "..#.", ".##.", ".##.", ".#..", "#.##", "#.##"])
            {
                assert_eq!(&mask(row, [255; 4])[left..left + 4], expected, "{value}%");
            }
            assert_eq!(panel[8], [[0; 4]; 16]);
        }
    }

    #[test]
    fn rounded_threshold_colors_both_rows_and_invalidates_cache() {
        let mut prefs = Prefs::default();
        let snapshot = Snapshot {
            cpu: Some(89.5),
            ..Snapshot::default()
        };
        let normal = Badge::new(TrayItem::Cpu, &prefs, &snapshot);
        prefs.alerts.cpu.enabled = true;
        // 使用与色块常规色相同的 RGB，仍必须区分未告警与告警。
        prefs.alerts.cpu.color = "#3a3a3c".into();
        let alert = Badge::new(TrayItem::Cpu, &prefs, &snapshot);
        assert_ne!(alert, normal);
        let panel = panel_for(&alert);
        for row in &panel {
            mask(row, [0x3a, 0x3a, 0x3c, 255]);
        }
        assert_ne!(panel[0], [[0; 4]; 16]);
        assert_eq!(panel[8], [[0; 4]; 16]);
        assert_ne!(panel[15], [[0; 4]; 16]);
        prefs.alerts.cpu.threshold = 91;
        assert_eq!(Badge::new(TrayItem::Cpu, &prefs, &snapshot), normal);
    }

    #[test]
    fn pending_and_unavailable_readings_are_single_dashes() {
        let prefs = Prefs::default();
        let mut snapshot = Snapshot::default();
        for item in [TrayItem::Cpu, TrayItem::Memory, TrayItem::Disk, TrayItem::Thermal] {
            let panel = panel_for(&Badge::new(item, &prefs, &snapshot));
            assert_eq!(mask(&panel[4], [255; 4]), ".....#####......");
            assert_eq!(panel[..9].iter().flatten().filter(|p| p[3] != 0).count(), 5);
        }
        let pending = Badge::new(TrayItem::Thermal, &prefs, &snapshot);
        snapshot.thermal = ThermalReading::Unavailable;
        assert_eq!(Badge::new(TrayItem::Thermal, &prefs, &snapshot), pending);

        let network = panel_for(&Badge::new(TrayItem::Network, &prefs, &snapshot));
        assert_eq!(mask(&network[3], [0xff, 0xaa, 0x52, 255]), ".....#####......");
        assert_eq!(mask(&network[12], [0x65, 0xd9, 0x7d, 255]), ".....#####......");
        assert_eq!(network.iter().flatten().filter(|p| p[3] != 0).count(), 10);
    }

    #[test]
    fn network_keeps_independent_rates_colors_and_missing_directions() {
        let rates = |upload, download| {
            Badge::new(
                TrayItem::Network,
                &Prefs::default(),
                &Snapshot {
                    upload,
                    download,
                    ..Snapshot::default()
                },
            )
        };
        let (up, down) = (Some(1_240_000.0), Some(5e12));
        let badge = rates(up, down);
        assert_eq!(
            badge,
            Badge::Network {
                upload: "1.2M".into(),
                download: "999G".into()
            }
        );
        assert_ne!(badge, rates(down, up));
        let panel = panel_for(&badge);
        assert_eq!(mask(&panel[6], [0xff, 0xaa, 0x52, 255]), ".###.#.###.#..#.");
        assert_eq!(mask(&panel[9], [0x65, 0xd9, 0x7d, 255]), ".#...#...#...###");
        assert_eq!(&panel[7..9], &[[[0; 4]; 16]; 2]);

        let missing = panel_for(&rates(None, None));
        let upload_only = panel_for(&rates(up, None));
        let download_only = panel_for(&rates(None, down));
        assert_eq!(&upload_only[..8], &panel[..8]);
        assert_eq!(&upload_only[8..], &missing[8..]);
        assert_eq!(&download_only[..8], &missing[..8]);
        assert_eq!(&download_only[8..], &panel[8..]);
    }

    #[test]
    fn thermal_lights_one_to_four_bars_and_tints_the_caption() {
        let mut prefs = Prefs::default();
        prefs.alerts.thermal.enabled = true;
        prefs.alerts.thermal.color = "#123456".into();
        for level in [
            ThermalLevel::Nominal,
            ThermalLevel::Fair,
            ThermalLevel::Serious,
            ThermalLevel::Critical,
        ] {
            let snapshot = Snapshot {
                thermal: ThermalReading::Level(level),
                ..Snapshot::default()
            };
            let panel = panel_for(&Badge::new(TrayItem::Thermal, &prefs, &snapshot));
            let is_alert = level >= ThermalLevel::Serious;
            let [r, g, b] = if is_alert { [0x12, 0x34, 0x56] } else { [255; 3] };
            for (i, height) in [3, 4, 6, 7].into_iter().enumerate() {
                let x = 2 + i * 3;
                let alpha = if i <= level as usize { 255 } else { 71 };
                assert_eq!(panel[7][x], [r, g, b, alpha]);
                assert_eq!(panel[..8].iter().filter(|row| row[x][3] > 0).count(), height);
                assert_eq!(panel[7][x + 2], [0; 4]);
            }
            let caption = if is_alert { [r, g, b, 255] } else { CAPTION };
            assert_eq!(panel[8], [[0; 4]; 16]);
            assert_eq!(mask(&panel[9], caption), "#####.#...#.###.");
            assert!(panel[9..].iter().all(|row| mask(row, caption).contains('#')));
        }
    }
}
