//! 机娃监控 Windows 与 Linux 版的 Tauri 外壳：每秒采样一次，推送快照给所有窗口，并管理托盘、浮层与偏好。

#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

#[cfg(target_os = "linux")]
mod linux_tray;
mod locale;
mod prefs;
mod tray_icon;

#[cfg(target_os = "linux")]
use linux_tray::sync_trays;
use monitor_core::{Sampler, Snapshot, ThermalReading, platform::SystemSource};
use prefs::{Appearance, Prefs, TrayItem};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::{Duration, Instant};
use tauri::image::Image;
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{
    AppHandle, Emitter, Manager, PhysicalPosition, Rect, Theme, WebviewUrl, WebviewWindow, WebviewWindowBuilder,
    WindowEvent,
};
use tauri_plugin_autostart::ManagerExt;
use tauri_plugin_opener::OpenerExt;

/// 托盘里所有指标都关闭时保留的应用图标，与 Mac 版菜单栏一致。
const APP_TRAY_ID: &str = "tray-app";
/// 动态托盘图标的像素尺寸：Windows 在 200% 缩放下的托盘图标为 32 像素，低缩放时系统再缩小。
const TRAY_ICON_SIZE: u32 = 32;
/// 登录自启时带此参数，只进托盘，不弹主窗口。
const AUTOSTART_FLAG: &str = "--autostart";
/// 浮层的逻辑尺寸，与 Mac 版菜单栏浮层的读数布局相当。
const POPOVER_SIZE: (f64, f64) = (400.0, 430.0);
/// 浮层与托盘图标、屏幕边缘之间的间距（逻辑像素）。
const POPOVER_GAP: f64 = 6.0;
/// 点托盘图标会先让浮层失焦收起；这段时间内的点击视为「再次点击收起」，不重新弹出。
const REOPEN_GUARD: Duration = Duration::from_millis(300);
const DISCORD_URL: &str = "https://discord.gg/mHXajXZzaM";
/// QQ 分享链接带签名参数，少一个字符就打不开，与 Mac 版整串一致。
const QQ_URL: &str = "https://qun.qq.com/universal-share/share?ac=1&authKey=6%2BPt9erE6QOKjvdhF2IysJGiIeNIHPtNWlpvl%2FYlxF8TxuQzWOYYwh7lRRZ2rJoE&busi_data=eyJncm91cENvZGUiOiIxNTMxOTQ1MTAiLCJ0b2tlbiI6Ik9UTzNsUXduSkxaVmtXYUYra0puNm9mYUdxdU1tZnV2VHJmQUxld1FhSHUvbUpLeWtESmdBS3FONUJBYlVTaDgiLCJ1aW4iOiIzODk0NDY1NzUifQ%3D%3D&data=gVOl3qm8cPPq6jT7cQsR0-JFMfYpqKrXxgdB0luqZHevPvbEo7cSP9yVNYvm6LB0P_-CPZ5xA3VpPde9_LmcdQ&svctype=4&tempid=h5_group_info";

/// 最近一次快照，新打开的窗口先取它，不必等下一秒。
struct Latest(Mutex<Option<Snapshot>>);

struct Settings {
    file: PathBuf,
    prefs: Mutex<Prefs>,
}

/// 浮层最近一次因失焦收起的时间。
struct PopoverBlur(Mutex<Option<Instant>>);

/// 各托盘图标当前画的读数与底色，没变就不重画。
struct TrayBadge(Mutex<HashMap<&'static str, (tray_icon::Reading, [u8; 3])>>);

/// 当前可见的托盘图标，按显示顺序。
struct TrayLayout(Mutex<Vec<&'static str>>);

fn current_prefs(app: &AppHandle) -> Prefs {
    app.state::<Settings>()
        .prefs
        .lock()
        .map(|p| p.clone())
        .unwrap_or_default()
}

fn text(app: &AppHandle) -> &'static locale::Text {
    locale::for_choice(current_prefs(app).language.as_deref())
}

#[tauri::command]
fn latest_snapshot(state: tauri::State<'_, Latest>) -> Option<Snapshot> {
    state.0.lock().ok()?.clone()
}

#[tauri::command]
fn get_prefs(app: AppHandle) -> Prefs {
    current_prefs(&app)
}

/// 保存并广播给所有窗口；返回校验后的值，界面以它为准。
#[tauri::command]
fn set_prefs(app: AppHandle, prefs: Prefs) -> Result<Prefs, String> {
    let prefs = prefs.sanitized();
    let settings = app.state::<Settings>();
    prefs::save(&settings.file, &prefs).map_err(|error| error.to_string())?;
    if let Ok(mut stored) = settings.prefs.lock() {
        *stored = prefs.clone();
    }
    apply_prefs(&app);
    let _ = app.emit("prefs", &prefs);
    Ok(prefs)
}

#[tauri::command]
fn open_settings(app: AppHandle) {
    hide_popover(&app);
    show_settings(&app);
}

#[tauri::command]
fn close_popover(app: AppHandle) {
    hide_popover(&app);
}

/// 只打开固定的两个社区地址，网页不能借此打开任意链接。
#[tauri::command]
fn open_community(app: AppHandle, which: String) -> Result<(), String> {
    let url = match which.as_str() {
        "discord" => DISCORD_URL,
        "qq" => QQ_URL,
        _ => return Err("unknown link".into()),
    };
    app.opener()
        .open_url(url, None::<&str>)
        .map_err(|error| error.to_string())
}

/// 登录自启的实际状态以系统记录为准（Windows 注册表启动项、Linux autostart 目录、macOS LaunchAgent），不另存偏好。
#[tauri::command]
fn get_login(app: AppHandle) -> Result<bool, String> {
    app.autolaunch().is_enabled().map_err(|error| error.to_string())
}

/// 改动后回读系统状态；失败时返回错误，界面据此提示并恢复开关。
#[tauri::command]
fn set_login(app: AppHandle, enabled: bool) -> Result<bool, String> {
    let launcher = app.autolaunch();
    let result = if enabled { launcher.enable() } else { launcher.disable() };
    result.map_err(|error| error.to_string())?;
    launcher.is_enabled().map_err(|error| error.to_string())
}

fn show_main(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.show();
        let _ = window.unminimize();
        let _ = window.set_focus();
    }
}

/// 三个入口共用同一个设置窗口：已打开时只置前，保留当前分类。
fn show_settings(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("settings") {
        let _ = window.show();
        let _ = window.unminimize();
        let _ = window.set_focus();
        return;
    }
    let built = WebviewWindowBuilder::new(app, "settings", WebviewUrl::App("settings.html".into()))
        .title(text(app).settings)
        .inner_size(560.0, 392.0)
        .resizable(false)
        .maximizable(false)
        .build();
    if let Ok(window) = built {
        apply_theme(&window, current_prefs(app).appearance);
    }
}

fn hide_popover(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("popover") {
        let _ = window.hide();
    }
}

fn popover_window(app: &AppHandle) -> Option<WebviewWindow> {
    if let Some(window) = app.get_webview_window("popover") {
        return Some(window);
    }
    let window = WebviewWindowBuilder::new(app, "popover", WebviewUrl::App("index.html?view=popover".into()))
        .title(text(app).app_name)
        .inner_size(POPOVER_SIZE.0, POPOVER_SIZE.1)
        .decorations(false)
        .resizable(false)
        .skip_taskbar(true)
        .always_on_top(true)
        .visible(false)
        .build()
        .ok()?;
    apply_theme(&window, current_prefs(app).appearance);
    Some(window)
}

/// 托盘图标在屏幕上半部时浮层出现在它下方（macOS 菜单栏、顶部任务栏），否则出现在上方（Windows 底部任务栏）。
fn place_popover(app: &AppHandle, window: &WebviewWindow, icon: &Rect) {
    let scale = window.scale_factor().unwrap_or(1.0);
    let icon_position: PhysicalPosition<f64> = icon.position.to_physical(scale);
    let icon_size: tauri::PhysicalSize<f64> = icon.size.to_physical(scale);
    let center_x = icon_position.x + icon_size.width / 2.0;
    let center_y = icon_position.y + icon_size.height / 2.0;
    let Ok(Some(monitor)) = app.monitor_from_point(center_x, center_y) else {
        return;
    };
    let scale = monitor.scale_factor();
    let (width, height) = (POPOVER_SIZE.0 * scale, POPOVER_SIZE.1 * scale);
    let gap = POPOVER_GAP * scale;
    let area = monitor.work_area();
    let (left, top) = (area.position.x as f64, area.position.y as f64);
    let (right, bottom) = (left + area.size.width as f64, top + area.size.height as f64);
    let x = (center_x - width / 2.0).clamp(left + gap, (right - width - gap).max(left + gap));
    let y = if center_y < (top + bottom) / 2.0 {
        icon_position.y + icon_size.height + gap
    } else {
        icon_position.y - height - gap
    }
    .clamp(top + gap, (bottom - height - gap).max(top + gap));
    let _ = window.set_position(PhysicalPosition::new(x.round() as i32, y.round() as i32));
}

/// 左键托盘图标：浮层收起时弹出，弹出时收起。
fn toggle_popover(app: &AppHandle, icon: &Rect) {
    let Some(window) = popover_window(app) else {
        return;
    };
    if window.is_visible().unwrap_or(false) {
        let _ = window.hide();
        return;
    }
    let just_closed = app
        .state::<PopoverBlur>()
        .0
        .lock()
        .ok()
        .and_then(|blurred| *blurred)
        .is_some_and(|at| at.elapsed() < REOPEN_GUARD);
    if just_closed {
        return;
    }
    place_popover(app, &window, icon);
    let _ = window.show();
    let _ = window.set_focus();
}

fn apply_theme(window: &WebviewWindow, appearance: Appearance) {
    let _ = window.set_theme(match appearance {
        Appearance::Light => Some(Theme::Light),
        Appearance::Dark => Some(Theme::Dark),
        Appearance::Auto => None,
    });
}

fn tray_menu(app: &AppHandle) -> tauri::Result<Menu<tauri::Wry>> {
    let text = text(app);
    let open = MenuItem::with_id(app, "open", text.open, true, None::<&str>)?;
    let settings = MenuItem::with_id(app, "settings", text.settings, true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", text.quit, true, None::<&str>)?;
    Menu::with_items(app, &[&open, &settings, &quit])
}

/// 偏好变化后同步托盘、窗口标题与外观；网页内容由各窗口收到 prefs 事件后自行更新。
fn apply_prefs(app: &AppHandle) {
    let prefs = current_prefs(app);
    let text = text(app);
    sync_trays(app, &prefs);
    for (label, window) in app.webview_windows() {
        apply_theme(&window, prefs.appearance);
        let _ = window.set_title(if label == "settings" {
            text.settings
        } else {
            text.app_name
        });
    }
    let latest = app.state::<Latest>().0.lock().ok().and_then(|latest| latest.clone());
    if let Some(snapshot) = latest {
        refresh_tray(app, &snapshot);
    }
}

fn percent(value: Option<f64>) -> String {
    value.map_or("—".to_string(), |v| format!("{}%", v.round()))
}

fn memory_percent(snapshot: &Snapshot) -> Option<f64> {
    match (snapshot.memory_used, snapshot.memory_total) {
        (Some(used), Some(total)) if total > 0 => Some(used as f64 / total as f64 * 100.0),
        _ => None,
    }
}

fn disk_used_percent(snapshot: &Snapshot) -> Option<f64> {
    match (snapshot.disk_available, snapshot.disk_total) {
        (Some(available), Some(total)) if total > 0 => {
            Some(total.saturating_sub(available) as f64 / total as f64 * 100.0)
        }
        _ => None,
    }
}

fn tray_summary(text: &locale::Text, snapshot: &Snapshot) -> String {
    let speed = |value: Option<f64>| match value {
        None => "—".to_string(),
        Some(v) if v >= 999_500.0 => format!("{:.1} MB/s", v / 1_000_000.0),
        Some(v) if v >= 1_000.0 => format!("{} KB/s", (v / 1_000.0).round()),
        Some(v) => format!("{} B/s", v.round()),
    };
    let thermal = match snapshot.thermal {
        ThermalReading::Level(level) => text.thermal_levels[level as usize],
        ThermalReading::Unavailable => text.unavailable,
        ThermalReading::Pending => "—",
    };
    format!(
        "{}\nCPU {} · {} {} · {} {}\n{} {}\n↑ {} · ↓ {}",
        text.app_name,
        percent(snapshot.cpu),
        text.memory,
        percent(memory_percent(snapshot)),
        text.disk,
        percent(disk_used_percent(snapshot)),
        text.thermal,
        thermal,
        speed(snapshot.upload),
        speed(snapshot.download)
    )
}

/// 某一项托盘图标的读数、简称，以及是否达到该项告警。判定与界面相同：
/// 百分比四舍五入后不低于阈值，热状态不低于所选等级；网速没有告警。
fn tray_reading(
    item: TrayItem,
    prefs: &Prefs,
    snapshot: &Snapshot,
) -> (tray_icon::Reading, &'static str, Option<[u8; 3]>) {
    use tray_icon::Reading;
    let percent_item = |value: Option<f64>, alert: &prefs::PercentAlert, caption| {
        let reached = alert.enabled && value.is_some_and(|v| v.round() >= f64::from(alert.threshold));
        (
            Reading::Text(tray_icon::percent(value)),
            caption,
            reached.then(|| tray_icon::parse_color(&alert.color)),
        )
    };
    match item {
        TrayItem::Cpu => percent_item(snapshot.cpu, &prefs.alerts.cpu, "CPU"),
        TrayItem::Memory => percent_item(memory_percent(snapshot), &prefs.alerts.memory, "MEM"),
        TrayItem::Disk => percent_item(disk_used_percent(snapshot), &prefs.alerts.disk, "DSK"),
        TrayItem::Thermal => match snapshot.thermal {
            ThermalReading::Level(level) => {
                let alert = &prefs.alerts.thermal;
                let reached = alert.enabled && level as u8 >= alert.level as u8;
                (
                    Reading::Level(level as u8),
                    "TMP",
                    reached.then(|| tray_icon::parse_color(&alert.color)),
                )
            }
            _ => (Reading::Text("--".into()), "TMP", None),
        },
        TrayItem::Network => {
            let total = snapshot.upload.zip(snapshot.download).map(|(up, down)| up + down);
            (Reading::Text(tray_icon::rate(total)), "NET", None)
        }
    }
}

/// 托盘里应有的图标：关闭托盘时没有；开启但五项都关时只留应用图标。
fn wanted_trays(prefs: &Prefs) -> Vec<&'static str> {
    if !prefs.tray_visible {
        return Vec::new();
    }
    let items: Vec<&'static str> = prefs.tray_items.enabled().into_iter().map(TrayItem::id).collect();
    if items.is_empty() { vec![APP_TRAY_ID] } else { items }
}

/// 让托盘里的图标与偏好一致。项目有增减时全部按顺序重建，保证从左到右始终是 CPU、内存、磁盘、热状态、网速；
/// 只改语言等其他设置时保留图标，只换菜单。
#[cfg(not(target_os = "linux"))]
fn sync_trays(app: &AppHandle, prefs: &Prefs) {
    let wanted = wanted_trays(prefs);
    let layout = app.state::<TrayLayout>();
    let Ok(mut current) = layout.0.lock() else {
        return;
    };
    if *current != wanted {
        for id in current.iter() {
            let _ = app.remove_tray_by_id(*id);
        }
        if let Ok(mut badges) = app.state::<TrayBadge>().0.lock() {
            badges.clear();
        }
        // macOS 把后建的状态项放在左边，按相反顺序建；Windows 按托盘顺序建。
        let order: Vec<&'static str> = if cfg!(target_os = "macos") {
            wanted.iter().rev().copied().collect()
        } else {
            wanted.clone()
        };
        for id in order {
            let _ = build_tray(app, id);
        }
        *current = wanted;
        return;
    }
    for id in current.iter() {
        if let (Some(tray), Ok(menu)) = (app.tray_by_id(*id), tray_menu(app)) {
            let _ = tray.set_menu(Some(menu));
        }
    }
}

/// 每秒和偏好变化后调用：更新悬停提示，读数或颜色变了才重画图标。
fn refresh_tray(app: &AppHandle, snapshot: &Snapshot) {
    let ids = match app.state::<TrayLayout>().0.lock() {
        Ok(ids) => ids.clone(),
        Err(_) => return,
    };
    let prefs = current_prefs(app);
    let summary = tray_summary(text(app), snapshot);
    for id in ids {
        let Some(tray) = app.tray_by_id(id) else {
            continue;
        };
        let _ = tray.set_tooltip(Some(summary.as_str()));
        let Some(item) = TrayItem::DISPLAY_ORDER.into_iter().find(|item| item.id() == id) else {
            continue;
        };
        let (reading, caption, alert) = tray_reading(item, &prefs, snapshot);
        let badge = (reading, alert.unwrap_or(tray_icon::NEUTRAL));
        let state = app.state::<TrayBadge>();
        let Ok(mut drawn) = state.0.lock() else {
            return;
        };
        if drawn.get(id) == Some(&badge) {
            continue;
        }
        let pixels = tray_icon::render(&badge.0, caption, badge.1, TRAY_ICON_SIZE);
        if tray
            .set_icon(Some(Image::new_owned(pixels, TRAY_ICON_SIZE, TRAY_ICON_SIZE)))
            .is_ok()
        {
            drawn.insert(id, badge);
        }
    }
}

fn start_sampling(app: AppHandle) {
    std::thread::spawn(move || {
        let start = Instant::now();
        let mut sampler = Sampler::new(SystemSource::new());
        loop {
            let began = Instant::now();
            let snapshot = sampler.collect(start.elapsed().as_secs_f64()).clone();
            #[cfg(not(target_os = "linux"))]
            refresh_tray(&app, &snapshot);
            if let Ok(mut latest) = app.state::<Latest>().0.lock() {
                *latest = Some(snapshot.clone());
            }
            let _ = app.emit("snapshot", &snapshot);
            // GTK 的图标操作需要在主线程执行，避免采样线程持有图标缓存锁等待设置窗口。
            #[cfg(target_os = "linux")]
            {
                let handle = app.clone();
                if let Err(error) = app.run_on_main_thread(move || refresh_tray(&handle, &snapshot)) {
                    eprintln!("无法刷新 Linux 托盘：{error}");
                }
            }
            std::thread::sleep(Duration::from_secs(1).saturating_sub(began.elapsed()));
        }
    });
}

/// 建一个托盘图标。点击与菜单事件在启动时统一注册，这里不再挂处理函数，重建图标也不会重复注册。
fn build_tray(app: &AppHandle, id: &'static str) -> tauri::Result<tauri::tray::TrayIcon<tauri::Wry>> {
    let mut builder = TrayIconBuilder::with_id(id)
        .tooltip(text(app).app_name)
        .menu(&tray_menu(app)?)
        .show_menu_on_left_click(false);
    let item = TrayItem::DISPLAY_ORDER.into_iter().find(|item| item.id() == id);
    if let Some(item) = item {
        // 第一次采样之前先画占位读数，托盘里不会出现空白图标。
        let (_, caption, _) = tray_reading(item, &current_prefs(app), &Snapshot::default());
        let pixels = tray_icon::render(
            &tray_icon::Reading::Text("--".into()),
            caption,
            tray_icon::NEUTRAL,
            TRAY_ICON_SIZE,
        );
        builder = builder.icon(Image::new_owned(pixels, TRAY_ICON_SIZE, TRAY_ICON_SIZE));
    } else if let Some(icon) = app.default_window_icon() {
        builder = builder.icon(icon.clone());
    }
    builder.build(app)
}

/// 所有托盘图标共用的菜单与点击处理。
fn register_tray_events(app: &AppHandle) {
    app.on_menu_event(|app, event| match event.id.as_ref() {
        "open" => show_main(app),
        "settings" => {
            hide_popover(app);
            show_settings(app);
        }
        "quit" => app.exit(0),
        _ => {}
    });
    // 左键任一图标都在它旁边弹出浮层。Linux 的 StatusNotifierItem 不回传点击事件，那里左键直接弹出菜单。
    app.on_tray_icon_event(|app, event| {
        if let TrayIconEvent::Click {
            button: MouseButton::Left,
            button_state: MouseButtonState::Up,
            rect,
            ..
        } = event
        {
            toggle_popover(app, &rect);
        }
    });
}

// macOS 预览用 LaunchAgent；设置启动方式的接口只在 macOS 上存在，其他平台用插件默认方式
// （Windows 写注册表 Run 项，Linux 写 ~/.config/autostart 下的 desktop 文件）。
fn autostart_plugin<R: tauri::Runtime>() -> tauri::plugin::TauriPlugin<R> {
    let builder = tauri_plugin_autostart::Builder::new().args([AUTOSTART_FLAG]);
    #[cfg(target_os = "macos")]
    let builder = builder.macos_launcher(tauri_plugin_autostart::MacosLauncher::LaunchAgent);
    builder.build()
}

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| show_main(app)))
        .plugin(tauri_plugin_opener::init())
        // 系统登录时带上 --autostart 启动，只进托盘。
        .plugin(autostart_plugin())
        .manage(Latest(Mutex::new(None)))
        .manage(PopoverBlur(Mutex::new(None)))
        .manage(TrayBadge(Mutex::new(HashMap::new())))
        .manage(TrayLayout(Mutex::new(Vec::new())))
        .invoke_handler(tauri::generate_handler![
            latest_snapshot,
            get_prefs,
            set_prefs,
            open_settings,
            close_popover,
            open_community,
            get_login,
            set_login
        ])
        .setup(|app| {
            let file = prefs::path(&app.path().app_config_dir()?);
            app.manage(Settings {
                prefs: Mutex::new(prefs::load(&file)),
                file,
            });
            let handle = app.handle().clone();
            register_tray_events(&handle);
            // 主窗口在配置中先不显示；登录自启时保持隐藏，只进托盘，避免开机时闪一下窗口。
            if !std::env::args().any(|arg| arg == AUTOSTART_FLAG) {
                show_main(&handle);
            }
            apply_prefs(&handle);
            start_sampling(handle);
            Ok(())
        })
        .on_window_event(|window, event| match event {
            // 关闭主窗口只是隐藏，托盘继续采样；「退出」才结束进程。
            WindowEvent::CloseRequested { api, .. } if window.label() == "main" => {
                api.prevent_close();
                let _ = window.hide();
            }
            // 浮层失焦即收起，与 Mac 菜单栏浮层一致。
            WindowEvent::Focused(false) if window.label() == "popover" => {
                let _ = window.hide();
                if let Ok(mut blurred) = window.app_handle().state::<PopoverBlur>().0.lock() {
                    *blurred = Some(Instant::now());
                }
            }
            _ => {}
        })
        .run(tauri::generate_context!())
        .expect("启动机娃监控失败");
}
