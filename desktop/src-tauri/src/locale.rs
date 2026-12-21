//! 托盘与窗口标题需要在网页加载前确定的少量词条，译文与 ui/i18n.js 一致。

pub struct Text {
    pub app_name: &'static str,
    pub open: &'static str,
    pub settings: &'static str,
    pub quit: &'static str,
    pub memory: &'static str,
}

const fn text(
    app_name: &'static str,
    open: &'static str,
    settings: &'static str,
    quit: &'static str,
    memory: &'static str,
) -> Text {
    Text {
        app_name,
        open,
        settings,
        quit,
        memory,
    }
}

const ZH_HANS: Text = text("机娃监控", "打开", "设置", "退出", "内存");
const ZH_HANT: Text = text("機娃監控", "打開", "設定", "結束", "記憶體");
const EN: Text = text("JivaWatch", "Open", "Settings", "Quit", "Memory");
const JA: Text = text("JivaWatch", "開く", "設定", "終了", "メモリ");
const ES: Text = text("JivaWatch", "Abrir", "Ajustes", "Salir", "Memoria");
const PT_BR: Text = text("JivaWatch", "Abrir", "Ajustes", "Sair", "Memória");
const KO: Text = text("JivaWatch", "열기", "설정", "종료", "메모리");
const FR: Text = text("JivaWatch", "Ouvrir", "Réglages", "Quitter", "Mémoire");
const DE: Text = text("JivaWatch", "Öffnen", "Einstellungen", "Beenden", "Arbeitsspeicher");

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
