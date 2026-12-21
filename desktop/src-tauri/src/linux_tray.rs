//! Linux AppIndicator 在进程内复用同一组 D-Bus 对象，开关只切换 Active / Passive。

use super::{APP_TRAY_ID, Prefs, TrayItem, TrayLayout, build_tray, tray_menu, wanted_trays};
use tauri::{AppHandle, Manager};

/// GNOME AppIndicator 把新图标插到已有图标左边，其他桌面保留默认注册顺序。
fn registration_order(desktop: &str) -> [TrayItem; 5] {
    let mut items = TrayItem::DISPLAY_ORDER;
    if desktop.split(':').any(|part| part.eq_ignore_ascii_case("gnome")) {
        items.reverse();
    }
    items
}

/// 隐藏时保留对象，避免重建同一 ID 时与已导出的 StatusNotifierItem 路径冲突。
fn sync_indicator(app: &AppHandle, id: &'static str, visible: bool) -> tauri::Result<()> {
    let Some(tray) = app.tray_by_id(id) else {
        return build_tray(app, id)?.set_visible(visible);
    };
    if visible {
        // 隐藏期间也可能切换过语言，显示前先同步菜单。
        tray.set_menu(Some(tray_menu(app)?))?;
    }
    tray.set_visible(visible)
}

/// 一次注册所有指标，初始关闭的项目也有固定位置。采样时只更新可见项。
pub(super) fn sync_trays(app: &AppHandle, prefs: &Prefs) {
    let wanted = wanted_trays(prefs);
    let desktop = std::env::var("XDG_CURRENT_DESKTOP").unwrap_or_default();
    let ids = registration_order(&desktop).map(TrayItem::id);
    for id in ids.into_iter().chain([APP_TRAY_ID]) {
        if let Err(error) = sync_indicator(app, id, wanted.contains(&id)) {
            eprintln!("无法同步 Linux 托盘图标 {id}：{error}");
        }
    }
    if let Ok(mut current) = app.state::<TrayLayout>().0.lock() {
        *current = wanted;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gnome_inserts_new_indicators_on_the_left() {
        let mut registered = registration_order("ubuntu:GNOME");
        registered.reverse();
        assert_eq!(registered, TrayItem::DISPLAY_ORDER);
        assert_eq!(registration_order("GNOME"), registration_order("ubuntu:GNOME"));
        assert_eq!(registration_order("KDE"), TrayItem::DISPLAY_ORDER);
        assert_eq!(registration_order(""), TrayItem::DISPLAY_ORDER);
    }

    #[test]
    fn every_subset_keeps_its_order_and_only_empty_uses_the_app_icon() {
        let mut prefs = Prefs::default();
        for mask in 0..32 {
            prefs.tray_items.cpu = mask & 1 != 0;
            prefs.tray_items.memory = mask & 2 != 0;
            prefs.tray_items.disk = mask & 4 != 0;
            prefs.tray_items.thermal = mask & 8 != 0;
            prefs.tray_items.network = mask & 16 != 0;
            prefs.tray_visible = true;
            let wanted = wanted_trays(&prefs);
            let mut displayed: Vec<_> = registration_order("GNOME")
                .into_iter()
                .rev()
                .filter(|item| prefs.tray_items.contains(*item))
                .map(TrayItem::id)
                .collect();
            if mask == 0 {
                displayed.push(APP_TRAY_ID);
            }
            assert_eq!(wanted, displayed);
            prefs.tray_visible = false;
            assert!(wanted_trays(&prefs).is_empty());
        }
    }
}
