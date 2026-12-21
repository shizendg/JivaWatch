//! 机娃监控 Windows 与 Linux 版的 Tauri 外壳：每秒采样一次，推送快照给所有窗口，并管理托盘、浮层与偏好。

#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod locale;
mod prefs;

use monitor_core::{Sampler, Snapshot, platform::SystemSource};
use prefs::{Appearance, Prefs};
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::{Duration, Instant};
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{
    AppHandle, Emitter, Manager, PhysicalPosition, Rect, Theme, WebviewUrl, WebviewWindow, WebviewWindowBuilder,
    WindowEvent,
};
use tauri_plugin_opener::OpenerExt;

const TRAY_ID: &str = "status";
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
    if let Some(tray) = app.tray_by_id(TRAY_ID) {
        let _ = tray.set_visible(prefs.tray_visible);
        if let Ok(menu) = tray_menu(app) {
            let _ = tray.set_menu(Some(menu));
        }
    }
    for (label, window) in app.webview_windows() {
        apply_theme(&window, prefs.appearance);
        let _ = window.set_title(if label == "settings" {
            text.settings
        } else {
            text.app_name
        });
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

#[cfg(target_os = "macos")]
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
    format!(
        "{}\nCPU {} · {} {}\n↑ {} · ↓ {}",
        text.app_name,
        percent(snapshot.cpu),
        text.memory,
        percent(memory_percent(snapshot)),
        speed(snapshot.upload),
        speed(snapshot.download)
    )
}

fn start_sampling(app: AppHandle) {
    std::thread::spawn(move || {
        let start = Instant::now();
        let mut sampler = Sampler::new(SystemSource::new());
        loop {
            let began = Instant::now();
            let snapshot = sampler.collect(start.elapsed().as_secs_f64()).clone();
            if let Some(tray) = app.tray_by_id(TRAY_ID) {
                let _ = tray.set_tooltip(Some(tray_summary(text(&app), &snapshot)));
                // macOS 预览时在菜单栏直接显示所选读数；Windows 与 Linux 的动态图标见 02 的 2.3。
                #[cfg(target_os = "macos")]
                {
                    let reading = match current_prefs(&app).tray_metric {
                        prefs::TrayMetric::Cpu => snapshot.cpu,
                        prefs::TrayMetric::Memory => memory_percent(&snapshot),
                        prefs::TrayMetric::Disk => disk_used_percent(&snapshot),
                    };
                    let _ = tray.set_title(Some(percent(reading)));
                }
            }
            if let Ok(mut latest) = app.state::<Latest>().0.lock() {
                *latest = Some(snapshot.clone());
            }
            let _ = app.emit("snapshot", &snapshot);
            std::thread::sleep(Duration::from_secs(1).saturating_sub(began.elapsed()));
        }
    });
}

fn build_tray(app: &AppHandle) -> tauri::Result<()> {
    let mut builder = TrayIconBuilder::with_id(TRAY_ID)
        .tooltip(text(app).app_name)
        .menu(&tray_menu(app)?)
        .show_menu_on_left_click(false)
        .on_menu_event(|app, event| match event.id.as_ref() {
            "open" => show_main(app),
            "settings" => {
                hide_popover(app);
                show_settings(app);
            }
            "quit" => app.exit(0),
            _ => {}
        })
        // Linux 的 StatusNotifierItem 不回传点击事件，那里左键直接弹出菜单，由「打开」进入主窗口。
        .on_tray_icon_event(|tray, event| {
            if let TrayIconEvent::Click {
                button: MouseButton::Left,
                button_state: MouseButtonState::Up,
                rect,
                ..
            } = event
            {
                toggle_popover(tray.app_handle(), &rect);
            }
        });
    if let Some(icon) = app.default_window_icon() {
        builder = builder.icon(icon.clone());
    }
    let tray = builder.build(app)?;
    tray.set_visible(current_prefs(app).tray_visible)?;
    Ok(())
}

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| show_main(app)))
        .plugin(tauri_plugin_opener::init())
        .manage(Latest(Mutex::new(None)))
        .manage(PopoverBlur(Mutex::new(None)))
        .invoke_handler(tauri::generate_handler![
            latest_snapshot,
            get_prefs,
            set_prefs,
            open_settings,
            close_popover,
            open_community
        ])
        .setup(|app| {
            let file = prefs::path(&app.path().app_config_dir()?);
            app.manage(Settings {
                prefs: Mutex::new(prefs::load(&file)),
                file,
            });
            let handle = app.handle().clone();
            build_tray(&handle)?;
            if let Some(window) = app.get_webview_window("main")
                && std::env::args().any(|arg| arg == AUTOSTART_FLAG)
            {
                window.hide()?;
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
