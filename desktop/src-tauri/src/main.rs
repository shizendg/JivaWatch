//! 诺娃监视器 Windows 与 Linux 版的 Tauri 外壳：每秒采样一次，推送快照给所有窗口，并管理托盘。
//!
//! 当前是骨架（需求目录 02 的 2.1 与 2.2 的一部分）：浮层、设置内容、偏好、告警与动态托盘图标待实现。

#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod locale;

use monitor_core::{Sampler, Snapshot, platform::SystemSource};
use std::sync::Mutex;
use std::time::{Duration, Instant};
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Emitter, Manager, WebviewUrl, WebviewWindowBuilder, WindowEvent};

const TRAY_ID: &str = "status";
/// 登录自启时带此参数，只进托盘，不弹主窗口。
const AUTOSTART_FLAG: &str = "--autostart";

/// 最近一次快照，新打开的窗口先取它，不必等下一秒。
struct Latest(Mutex<Option<Snapshot>>);

#[tauri::command]
fn latest_snapshot(state: tauri::State<'_, Latest>) -> Option<Snapshot> {
    state.0.lock().ok()?.clone()
}

#[tauri::command]
fn open_settings(app: AppHandle) {
    show_settings(&app);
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
        let _ = window.set_focus();
        return;
    }
    let text = locale::current();
    let _ = WebviewWindowBuilder::new(app, "settings", WebviewUrl::App("settings.html".into()))
        .title(text.settings)
        .inner_size(560.0, 392.0)
        .resizable(false)
        .build();
}

fn tray_summary(snapshot: &Snapshot) -> String {
    let text = locale::current();
    let percent = |value: Option<f64>| value.map_or("—".to_string(), |v| format!("{}%", v.round()));
    let memory = match (snapshot.memory_used, snapshot.memory_total) {
        (Some(used), Some(total)) if total > 0 => Some(used as f64 / total as f64 * 100.0),
        _ => None,
    };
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
        percent(memory),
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
                let _ = tray.set_tooltip(Some(tray_summary(&snapshot)));
                // macOS 预览时在菜单栏直接显示 CPU；Windows 与 Linux 的动态图标见 02 的 2.3。
                #[cfg(target_os = "macos")]
                let _ = tray.set_title(Some(snapshot.cpu.map_or("—".into(), |v| format!("{}%", v.round()))));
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
    let text = locale::current();
    let open = MenuItem::with_id(app, "open", text.open, true, None::<&str>)?;
    let settings = MenuItem::with_id(app, "settings", text.settings, true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", text.quit, true, None::<&str>)?;
    let menu = Menu::with_items(app, &[&open, &settings, &quit])?;
    let mut builder = TrayIconBuilder::with_id(TRAY_ID)
        .tooltip(text.app_name)
        .menu(&menu)
        .show_menu_on_left_click(false)
        .on_menu_event(|app, event| match event.id.as_ref() {
            "open" => show_main(app),
            "settings" => show_settings(app),
            "quit" => app.exit(0),
            _ => {}
        })
        // 左键将打开浮层（02 的 2.4）；骨架阶段先打开主窗口。
        .on_tray_icon_event(|tray, event| {
            if let TrayIconEvent::Click {
                button: MouseButton::Left,
                button_state: MouseButtonState::Up,
                ..
            } = event
            {
                show_main(tray.app_handle());
            }
        });
    if let Some(icon) = app.default_window_icon() {
        builder = builder.icon(icon.clone());
    }
    builder.build(app)?;
    Ok(())
}

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| show_main(app)))
        .manage(Latest(Mutex::new(None)))
        .invoke_handler(tauri::generate_handler![latest_snapshot, open_settings])
        .setup(|app| {
            let handle = app.handle().clone();
            build_tray(&handle)?;
            if let Some(window) = app.get_webview_window("main") {
                window.set_title(locale::current().app_name)?;
                if std::env::args().any(|arg| arg == AUTOSTART_FLAG) {
                    window.hide()?;
                }
            }
            start_sampling(handle);
            Ok(())
        })
        // 关闭主窗口只是隐藏，托盘继续采样；「退出」才结束进程。
        .on_window_event(|window, event| {
            if let WindowEvent::CloseRequested { api, .. } = event
                && window.label() == "main"
            {
                api.prevent_close();
                let _ = window.hide();
            }
        })
        .run(tauri::generate_context!())
        .expect("启动诺娃监视器失败");
}
