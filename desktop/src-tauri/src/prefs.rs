//! 用户偏好：保存在系统用户配置目录的 preferences.json，字段含义与 Mac 版一致。
//!
//! 读取时逐项校验，缺失或非法的字段回到默认值，不会因为文件损坏而丢掉其余设置。

use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};

/// 与 ui/i18n.js 的 NOVA_LANGUAGES 相同，顺序即设置里的展示顺序。
pub const LANGUAGES: [&str; 9] = ["zh-Hans", "zh-Hant", "en", "ja", "es", "pt-BR", "ko", "fr", "de"];
const DEFAULT_COLOR: &str = "#ff453a";
const DEFAULT_THRESHOLD: u8 = 90;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Appearance {
    Light,
    Dark,
    #[default]
    Auto,
}

/// 托盘里常驻的指标，每项各占一个图标。
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum TrayItem {
    Cpu,
    Memory,
    Disk,
    Thermal,
    Network,
}

impl TrayItem {
    /// 托盘里从左到右的顺序，与 Mac 版菜单栏一致：网速最后。
    pub const DISPLAY_ORDER: [Self; 5] = [Self::Cpu, Self::Memory, Self::Disk, Self::Thermal, Self::Network];

    pub fn id(self) -> &'static str {
        match self {
            Self::Cpu => "tray-cpu",
            Self::Memory => "tray-memory",
            Self::Disk => "tray-disk",
            Self::Thermal => "tray-thermal",
            Self::Network => "tray-network",
        }
    }
}

/// 逐项开关，字段与设置页的五个开关一一对应。
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TrayItems {
    pub cpu: bool,
    pub memory: bool,
    pub network: bool,
    pub disk: bool,
    pub thermal: bool,
}

impl Default for TrayItems {
    /// 与 Mac 版一样默认全开；Windows 不提供热状态，默认不放一个总是显示「--」的图标。
    fn default() -> Self {
        Self {
            cpu: true,
            memory: true,
            network: true,
            disk: true,
            thermal: !cfg!(windows),
        }
    }
}

impl TrayItems {
    pub fn contains(self, item: TrayItem) -> bool {
        match item {
            TrayItem::Cpu => self.cpu,
            TrayItem::Memory => self.memory,
            TrayItem::Disk => self.disk,
            TrayItem::Thermal => self.thermal,
            TrayItem::Network => self.network,
        }
    }

    /// 按托盘顺序列出已开启的项目。
    pub fn enabled(self) -> Vec<TrayItem> {
        TrayItem::DISPLAY_ORDER
            .into_iter()
            .filter(|item| self.contains(*item))
            .collect()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ThermalLevel {
    Nominal,
    Fair,
    Serious,
    Critical,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PercentAlert {
    pub enabled: bool,
    pub threshold: u8,
    pub color: String,
}

impl Default for PercentAlert {
    fn default() -> Self {
        Self {
            enabled: false,
            threshold: DEFAULT_THRESHOLD,
            color: DEFAULT_COLOR.into(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ThermalAlert {
    pub enabled: bool,
    pub level: ThermalLevel,
    pub color: String,
}

impl Default for ThermalAlert {
    fn default() -> Self {
        Self {
            enabled: false,
            level: ThermalLevel::Serious,
            color: DEFAULT_COLOR.into(),
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Alerts {
    pub cpu: PercentAlert,
    pub memory: PercentAlert,
    pub disk: PercentAlert,
    pub thermal: ThermalAlert,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Prefs {
    /// 没选过时为空，界面按系统语言决定。
    pub language: Option<String>,
    pub appearance: Appearance,
    pub tray_visible: bool,
    pub tray_items: TrayItems,
    pub alerts: Alerts,
}

impl Default for Prefs {
    fn default() -> Self {
        Self {
            language: None,
            appearance: Appearance::Auto,
            tray_visible: true,
            tray_items: TrayItems::default(),
            alerts: Alerts::default(),
        }
    }
}

impl Prefs {
    /// 从 JSON 逐字段取值：某一项缺失或非法时只回退这一项。
    pub fn from_json(text: &str) -> Self {
        let Ok(value) = serde_json::from_str::<serde_json::Value>(text) else {
            return Self::default();
        };
        let defaults = Self::default();
        let alerts = value.get("alerts");
        Self {
            language: field(Some(&value), "language").unwrap_or(defaults.language),
            appearance: field(Some(&value), "appearance").unwrap_or(defaults.appearance),
            tray_visible: field(Some(&value), "trayVisible").unwrap_or(defaults.tray_visible),
            tray_items: field(Some(&value), "trayItems").unwrap_or(defaults.tray_items),
            alerts: Alerts {
                cpu: field(alerts, "cpu").unwrap_or_default(),
                memory: field(alerts, "memory").unwrap_or_default(),
                disk: field(alerts, "disk").unwrap_or_default(),
                thermal: field(alerts, "thermal").unwrap_or_default(),
            },
        }
        .sanitized()
    }

    /// 把越界的阈值、格式不对的颜色和未知语言改回可用的值。
    pub fn sanitized(mut self) -> Self {
        if let Some(language) = &self.language
            && !LANGUAGES.contains(&language.as_str())
        {
            self.language = None;
        }
        for alert in [&mut self.alerts.cpu, &mut self.alerts.memory, &mut self.alerts.disk] {
            alert.threshold = alert.threshold.clamp(1, 100);
            alert.color = valid_color(&alert.color);
        }
        self.alerts.thermal.color = valid_color(&self.alerts.thermal.color);
        self
    }
}

fn field<T: serde::de::DeserializeOwned>(object: Option<&serde_json::Value>, name: &str) -> Option<T> {
    serde_json::from_value(object?.get(name)?.clone()).ok()
}

fn valid_color(color: &str) -> String {
    let hex = color.strip_prefix('#').unwrap_or("");
    if hex.len() == 6 && hex.chars().all(|c| c.is_ascii_hexdigit()) {
        format!("#{}", hex.to_ascii_lowercase())
    } else {
        DEFAULT_COLOR.into()
    }
}

pub fn path(config_dir: &Path) -> PathBuf {
    config_dir.join("preferences.json")
}

pub fn load(file: &Path) -> Prefs {
    fs::read_to_string(file)
        .map(|text| Prefs::from_json(&text))
        .unwrap_or_default()
}

/// 先写临时文件再改名，写到一半退出也不会留下半截 JSON。
pub fn save(file: &Path, prefs: &Prefs) -> std::io::Result<()> {
    if let Some(dir) = file.parent() {
        fs::create_dir_all(dir)?;
    }
    let temporary = file.with_extension("json.tmp");
    fs::write(
        &temporary,
        serde_json::to_vec_pretty(prefs).map_err(std::io::Error::other)?,
    )?;
    fs::rename(temporary, file)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn missing_file_content_gives_defaults() {
        assert_eq!(Prefs::from_json(""), Prefs::default());
        assert_eq!(Prefs::from_json("{}"), Prefs::default());
    }

    #[test]
    fn keeps_valid_fields_when_one_is_broken() {
        let prefs = Prefs::from_json(
            r##"{"language":"fr","appearance":"neon",
                 "trayItems":{"cpu":false,"memory":true,"network":true,"disk":true,"thermal":true},
                 "alerts":{"cpu":{"enabled":true,"threshold":75,"color":"#00FF00"},"memory":7}}"##,
        );
        assert_eq!(prefs.language.as_deref(), Some("fr"));
        assert_eq!(prefs.appearance, Appearance::Auto);
        assert!(!prefs.tray_items.cpu);
        assert_eq!(
            prefs.tray_items.enabled(),
            [TrayItem::Memory, TrayItem::Disk, TrayItem::Thermal, TrayItem::Network]
        );
        assert!(prefs.alerts.cpu.enabled);
        assert_eq!(prefs.alerts.cpu.threshold, 75);
        assert_eq!(prefs.alerts.cpu.color, "#00ff00");
        assert_eq!(prefs.alerts.memory, PercentAlert::default());
    }

    #[test]
    fn incomplete_tray_items_fall_back_to_defaults() {
        // 旧版只有 trayMetric 一项；缺少或不完整的 trayItems 都回到默认的逐项开关。
        let prefs = Prefs::from_json(r#"{"trayMetric":"disk","trayItems":{"cpu":false}}"#);
        assert_eq!(prefs.tray_items, TrayItems::default());
    }

    #[test]
    fn sanitizes_out_of_range_values() {
        let prefs = Prefs::from_json(
            r##"{"language":"xx","alerts":{"disk":{"enabled":true,"threshold":0,"color":"red"},
                "thermal":{"enabled":true,"level":"critical","color":"#123456"}}}"##,
        );
        assert_eq!(prefs.language, None);
        assert_eq!(prefs.alerts.disk.threshold, 1);
        assert_eq!(prefs.alerts.disk.color, DEFAULT_COLOR);
        assert_eq!(prefs.alerts.thermal.level, ThermalLevel::Critical);
    }

    #[test]
    fn save_then_load_round_trips() {
        let dir = std::env::temp_dir().join(format!("jivawatch-prefs-{}", std::process::id()));
        let file = path(&dir);
        let prefs = Prefs {
            language: Some("ja".into()),
            tray_visible: false,
            ..Prefs::default()
        };
        save(&file, &prefs).unwrap();
        assert_eq!(load(&file), prefs);
        fs::remove_dir_all(dir).unwrap();
    }
}
