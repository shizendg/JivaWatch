//! 托盘菜单、悬停提示与窗口标题需要在网页加载前确定的词条，译文与 ui/i18n.js 一致。

pub struct Text {
    pub app_name: &'static str,
    pub open: &'static str,
    pub settings: &'static str,
    pub quit: &'static str,
    pub memory: &'static str,
    pub disk: &'static str,
    pub thermal: &'static str,
    /// 正常、升高、严重、危急，顺序与 ThermalLevel 一致。
    pub thermal_levels: [&'static str; 4],
    pub unavailable: &'static str,
}

const ZH_HANS: Text = Text {
    app_name: "机娃监控",
    open: "打开",
    settings: "设置",
    quit: "退出",
    memory: "内存",
    disk: "磁盘",
    thermal: "热状态",
    thermal_levels: ["正常", "升高", "严重", "危急"],
    unavailable: "不可用",
};
const ZH_HANT: Text = Text {
    app_name: "機娃監控",
    open: "打開",
    settings: "設定",
    quit: "結束",
    memory: "記憶體",
    disk: "磁碟",
    thermal: "熱狀態",
    thermal_levels: ["正常", "升高", "嚴重", "危急"],
    unavailable: "無法使用",
};
const EN: Text = Text {
    app_name: "JivaWatch",
    open: "Open",
    settings: "Settings",
    quit: "Quit",
    memory: "Memory",
    disk: "Disk",
    thermal: "Thermal",
    thermal_levels: ["Nominal", "Fair", "Serious", "Critical"],
    unavailable: "Unavailable",
};
const JA: Text = Text {
    app_name: "JivaWatch",
    open: "開く",
    settings: "設定",
    quit: "終了",
    memory: "メモリ",
    disk: "ディスク",
    thermal: "熱状態",
    thermal_levels: ["正常", "やや高", "高", "危険"],
    unavailable: "利用不可",
};
const ES: Text = Text {
    app_name: "JivaWatch",
    open: "Abrir",
    settings: "Ajustes",
    quit: "Salir",
    memory: "Memoria",
    disk: "Disco",
    thermal: "Térmico",
    thermal_levels: ["Normal", "Elevado", "Grave", "Crítico"],
    unavailable: "No disponible",
};
const PT_BR: Text = Text {
    app_name: "JivaWatch",
    open: "Abrir",
    settings: "Ajustes",
    quit: "Sair",
    memory: "Memória",
    disk: "Disco",
    thermal: "Térmico",
    thermal_levels: ["Normal", "Elevado", "Grave", "Crítico"],
    unavailable: "Indisponível",
};
const KO: Text = Text {
    app_name: "JivaWatch",
    open: "열기",
    settings: "설정",
    quit: "종료",
    memory: "메모리",
    disk: "디스크",
    thermal: "발열 상태",
    thermal_levels: ["정상", "상승", "심각", "위험"],
    unavailable: "사용 불가",
};
const FR: Text = Text {
    app_name: "JivaWatch",
    open: "Ouvrir",
    settings: "Réglages",
    quit: "Quitter",
    memory: "Mémoire",
    disk: "Disque",
    thermal: "Thermique",
    thermal_levels: ["Normal", "Élevé", "Grave", "Critique"],
    unavailable: "Indisponible",
};
const DE: Text = Text {
    app_name: "JivaWatch",
    open: "Öffnen",
    settings: "Einstellungen",
    quit: "Beenden",
    memory: "Arbeitsspeicher",
    disk: "Festplatte",
    thermal: "Thermisch",
    thermal_levels: ["Normal", "Erhöht", "Ernst", "Kritisch"],
    unavailable: "Nicht verfügbar",
};

/// 与 ui/i18n.js 的 resolveNovaLanguage 相同：繁体地区归繁中，欧洲葡语回退英文，其余未支持语言回退英文。
pub fn resolve(identifier: &str) -> &'static Text {
    let id = identifier.replace('_', "-").to_lowercase();
    let is = |prefixes: &[&str]| prefixes.iter().any(|p| id == *p || id.starts_with(&format!("{p}-")));
    if is(&["zh-hant", "zh-tw", "zh-hk", "zh-mo"]) {
        &ZH_HANT
    } else if is(&["zh-hans", "zh-cn", "zh-sg"]) || id == "zh" {
        &ZH_HANS
    } else if is(&["ja"]) {
        &JA
    } else if is(&["ko"]) {
        &KO
    } else if is(&["pt-br"]) || id == "pt" {
        &PT_BR
    } else if is(&["es"]) {
        &ES
    } else if is(&["fr"]) {
        &FR
    } else if is(&["de"]) {
        &DE
    } else {
        &EN
    }
}

/// 用户选过语言时用所选语言，否则按系统语言。
pub fn for_choice(choice: Option<&str>) -> &'static Text {
    match choice {
        Some(language) => resolve(language),
        None => resolve(&sys_locale::get_locale().unwrap_or_default()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resolves_like_the_web_ui() {
        assert_eq!(resolve("zh-CN").open, "打开");
        assert_eq!(resolve("zh_TW").quit, "結束");
        assert_eq!(resolve("pt-PT").open, "Open");
        assert_eq!(resolve("pt-BR").quit, "Sair");
        assert_eq!(resolve("de-AT").settings, "Einstellungen");
        assert_eq!(resolve("").app_name, "JivaWatch");
        assert_eq!(for_choice(Some("zh-Hant")).settings, "設定");
    }
}
