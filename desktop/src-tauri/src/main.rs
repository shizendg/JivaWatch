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
#[cfg(target_os = "linux")]
use tray_icon::linux::Badge;
#[cfg(target_os = "windows")]
use tray_icon::windows::{Badge, Palette};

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

/// 同一图标换指标时，即使读数和底色相同，也必须重画简称。
#[cfg(not(any(target_os = "linux", target_os = "windows")))]
type Badge = (tray_icon::Reading, [u8; 3], &'static str);
struct TrayBadge(Mutex<HashMap<&'static str, Badge>>);

/// 当前可见的托盘图标 ID，按显示顺序排列。Windows 保留最近一次可辨别的屏幕顺序。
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

/// 齿轮与托盘菜单共用此入口，先收起浮层，再打开设置。
#[tauri::command]
fn open_settings(app: AppHandle) {
    hide_popover(&app);
    // Windows 的 WebView2 创建需要事件循环继续处理消息，不能在同步命令或菜单回调里等待。
    #[cfg(target_os = "windows")]
    tauri::async_runtime::spawn_blocking(move || {
        // 只在工作线程串行检查与创建，避免连续点击时两个入口同时创建同名窗口。
        static OPENING: Mutex<()> = Mutex::new(());
        let _guard = OPENING.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
        show_settings(&app);
    });
    #[cfg(not(target_os = "windows"))]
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
    #[cfg(target_os = "linux")]
    let (page, height) = ("settings.html?platform=linux", 402.0);
    #[cfg(not(target_os = "linux"))]
    let (page, height) = ("settings.html", 392.0);
    let width = 560.0;
    let builder = WebviewWindowBuilder::new(app, "settings", WebviewUrl::App(page.into()))
        .title(text(app).settings)
        .inner_size(width, height)
        .resizable(false)
        .maximizable(false);
    // tao 在设置装饰前就会显示可见窗口。先隐藏建窗，避免 GTK 把系统标题栏和阴影计入固定尺寸。
    #[cfg(target_os = "linux")]
    let builder = builder
        .visible(false)
        .decorations(false)
        .transparent(true)
        .min_inner_size(width, height)
        .max_inner_size(width, height);
    match builder.build() {
        Ok(window) => {
            apply_theme(&window, current_prefs(app).appearance);
            #[cfg(target_os = "linux")]
            if let Err(error) = window.show().and_then(|()| window.set_focus()) {
                eprintln!("显示设置窗口失败：{error}");
            }
        }
        Err(error) => eprintln!("创建设置窗口失败：{error}"),
    }
}

fn hide_popover(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("popover") {
        let _ = window.hide();
    }
}

/// 首次点击时创建隐藏浮层，定位后再显示并请求焦点。
fn popover_window(app: &AppHandle) -> Option<WebviewWindow> {
    if let Some(window) = app.get_webview_window("popover") {
        return Some(window);
    }
    let builder = WebviewWindowBuilder::new(app, "popover", WebviewUrl::App("index.html?view=popover".into()))
        .title(text(app).app_name)
        .inner_size(POPOVER_SIZE.0, POPOVER_SIZE.1)
        .decorations(false)
        .resizable(false)
        .skip_taskbar(true)
        .always_on_top(true)
        .visible(false);
    // 隐藏时不让 WebView2 抢焦点，否则创建期间排队的失焦事件可能在首次显示后才送达。
    #[cfg(target_os = "windows")]
    let builder = builder.focused(false);
    let window = builder
        .build()
        .inspect_err(|error| eprintln!("创建浮层失败：{error}"))
        .ok()?;
    apply_theme(&window, current_prefs(app).appearance);
    Some(window)
}

/// 按图标所在显示器的物理像素定位。隐藏的 Windows 浮层可能仍保留上一次缩放时的尺寸。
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
    #[cfg(target_os = "windows")]
    let outer = {
        let desired = tauri::LogicalSize::new(POPOVER_SIZE.0, POPOVER_SIZE.1).to_physical::<u32>(scale);
        if window.inner_size().ok() != Some(desired)
            && let Err(error) = window.set_size(desired)
        {
            eprintln!("调整浮层尺寸失败：{error}");
        }
        // 无边框窗口仍有系统阴影，定位时留出整个外框的空间。
        let size = window.outer_size().unwrap_or(desired);
        (f64::from(size.width), f64::from(size.height))
    };
    #[cfg(not(target_os = "windows"))]
    let outer = (POPOVER_SIZE.0 * scale, POPOVER_SIZE.1 * scale);
    let position = popover_position(
        monitor.work_area(),
        outer,
        (center_x, center_y),
        icon_size.height,
        POPOVER_GAP * scale,
    );
    if let Err(error) = window.set_position(position) {
        eprintln!("定位浮层失败：{error}");
    }
}

/// 侧边任务栏沿图标垂直居中，其余图标在上半屏向下展开、下半屏向上展开。
fn popover_position(
    area: &tauri::PhysicalRect<i32, u32>,
    (width, height): (f64, f64),
    (center_x, center_y): (f64, f64),
    icon_height: f64,
    gap: f64,
) -> PhysicalPosition<i32> {
    let (left, top) = (area.position.x as f64, area.position.y as f64);
    let (right, bottom) = (left + area.size.width as f64, top + area.size.height as f64);
    let x = (center_x - width / 2.0).clamp(left + gap, (right - width - gap).max(left + gap));
    let y = if cfg!(target_os = "windows") && (center_x < left || center_x >= right) {
        center_y - height / 2.0
    } else if center_y < (top + bottom) / 2.0 {
        center_y + icon_height / 2.0 + gap
    } else {
        center_y - icon_height / 2.0 - height - gap
    }
    .clamp(top + gap, (bottom - height - gap).max(top + gap));
    PhysicalPosition::new(x.round() as i32, y.round() as i32)
}

/// WebView2 子窗口转移键盘焦点时，浮层仍可能是前台顶层窗口。只响应真正离开浮层的失焦。
#[cfg(target_os = "windows")]
fn popover_is_foreground(window: &tauri::Window) -> bool {
    #[link(name = "user32")]
    unsafe extern "system" {
        fn GetForegroundWindow() -> *mut std::ffi::c_void;
    }
    // 这里只比较系统返回的窗口句柄，不解引用或持有它。
    window
        .hwnd()
        .is_ok_and(|hwnd| hwnd.0 == unsafe { GetForegroundWindow() })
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

/// 指标有增减时重建图标。系统重排图标或只改语言时保留图标，只换菜单。
#[cfg(not(target_os = "linux"))]
fn sync_trays(app: &AppHandle, prefs: &Prefs) {
    let wanted = wanted_trays(prefs);
    let layout = app.state::<TrayLayout>();
    let Ok(mut current) = layout.0.lock() else {
        return;
    };
    #[cfg(target_os = "windows")]
    let changed = current.len() != wanted.len() || wanted.iter().any(|id| !current.contains(id));
    #[cfg(not(target_os = "windows"))]
    let changed = *current != wanted;
    if changed {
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
        // Windows 11 新图标默认插在折叠区左侧。坐标尚不可用时按此顺序显示。
        #[cfg(target_os = "windows")]
        current.reverse();
        return;
    }
    for id in current.iter() {
        if let (Some(tray), Ok(menu)) = (app.tray_by_id(*id), tray_menu(app)) {
            let _ = tray.set_menu(Some(menu));
        }
    }
}

/// Windows 的任务栏和折叠区都按行读取。收起时多个图标可能共用箭头坐标，
/// 未定位或重叠的图标保留原指标，其余图标按屏幕上的位置重新分配。
#[cfg(target_os = "windows")]
fn order_visible_slots(slots: &mut [&str], positions: &[Option<(i32, i32)>]) {
    let mut indices = Vec::new();
    let mut visible = Vec::new();
    for (index, &point) in positions.iter().enumerate() {
        if let Some((x, y)) = point
            && positions.iter().filter(|&&other| other == point).count() == 1
        {
            indices.push(index);
            visible.push((y, x, slots[index]));
        }
    }
    visible.sort_unstable();
    for (index, (_, _, id)) in indices.into_iter().zip(visible) {
        slots[index] = id;
    }
}

/// 每秒和偏好变化后调用，按当前显示顺序更新图标和悬停提示。
fn refresh_tray(app: &AppHandle, snapshot: &Snapshot) {
    let layout = app.state::<TrayLayout>();
    let ids = match layout.0.lock() {
        Ok(ids) => ids.clone(),
        Err(_) => return,
    };
    #[cfg(target_os = "windows")]
    let ids = {
        let mut slots = ids;
        if slots.len() > 1 {
            // Explorer 会在常驻、重启或移动任务栏后重新排列，创建顺序无法预测实际位置。
            let positions: Vec<_> = slots
                .iter()
                .map(|id| {
                    let rect = app.tray_by_id(*id)?.rect().ok()??;
                    let size = rect.size.to_physical::<u32>(1.0);
                    let position = rect.position.to_physical::<i32>(1.0);
                    (size.width > 0 && size.height > 0).then_some((position.x, position.y))
                })
                .collect();
            order_visible_slots(&mut slots, &positions);
            if let Ok(mut current) = layout.0.lock() {
                current.clone_from(&slots);
            }
        }
        slots
    };
    let prefs = current_prefs(app);
    let summary = tray_summary(text(app), snapshot);
    // Windows 按屏幕位置分配指标，其他平台保持图标与原始指标的一一对应。
    #[cfg(target_os = "windows")]
    let assignments = ids.into_iter().zip(wanted_trays(&prefs));
    #[cfg(target_os = "windows")]
    let palette = Palette::taskbar();
    #[cfg(not(target_os = "windows"))]
    let assignments = ids.into_iter().map(|id| (id, id));
    for (id, metric_id) in assignments {
        let Some(tray) = app.tray_by_id(id) else {
            continue;
        };
        let _ = tray.set_tooltip(Some(summary.as_str()));
        let Some(item) = TrayItem::DISPLAY_ORDER.into_iter().find(|item| item.id() == metric_id) else {
            continue;
        };
        #[cfg(target_os = "windows")]
        let badge = Badge::new(item, &prefs, snapshot, palette);
        #[cfg(target_os = "linux")]
        let badge = Badge::new(item, &prefs, snapshot);
        #[cfg(not(any(target_os = "linux", target_os = "windows")))]
        let badge = {
            let (reading, caption, alert) = tray_reading(item, &prefs, snapshot);
            (reading, alert.unwrap_or(tray_icon::NEUTRAL), caption)
        };
        let state = app.state::<TrayBadge>();
        let Ok(mut drawn) = state.0.lock() else {
            return;
        };
        if drawn.get(id) == Some(&badge) {
            continue;
        }
        #[cfg(any(target_os = "linux", target_os = "windows"))]
        let pixels = badge.render();
        #[cfg(not(any(target_os = "linux", target_os = "windows")))]
        let pixels = tray_icon::render(&badge.0, badge.2, badge.1, TRAY_ICON_SIZE);
        if tray
            .set_icon(Some(Image::new_owned(pixels, TRAY_ICON_SIZE, TRAY_ICON_SIZE)))
            .is_ok()
        {
            drawn.insert(id, badge);
        }
    }
}

/// 后台采样并推送快照。Windows 和 GTK 的托盘读写与设置变更都在主线程执行，避免持锁等待 UI。
fn start_sampling(app: AppHandle) {
    std::thread::spawn(move || {
        let start = Instant::now();
        let mut sampler = Sampler::new(SystemSource::new());
        loop {
            let began = Instant::now();
            let snapshot = sampler.collect(start.elapsed().as_secs_f64()).clone();
            #[cfg(not(any(target_os = "linux", target_os = "windows")))]
            refresh_tray(&app, &snapshot);
            if let Ok(mut latest) = app.state::<Latest>().0.lock() {
                *latest = Some(snapshot.clone());
            }
            let _ = app.emit("snapshot", &snapshot);
            #[cfg(any(target_os = "linux", target_os = "windows"))]
            {
                let handle = app.clone();
                if let Err(error) = app.run_on_main_thread(move || refresh_tray(&handle, &snapshot)) {
                    eprintln!("调度托盘刷新失败：{error}");
                }
            }
            std::thread::sleep(Duration::from_secs(1).saturating_sub(began.elapsed()));
        }
    });
}

/// 建一个托盘图标。点击与菜单事件在启动时统一注册，这里不再挂处理函数，重建图标也不会重复注册。
fn build_tray(app: &AppHandle, id: &'static str) -> tauri::Result<tauri::tray::TrayIcon<tauri::Wry>> {
    // Windows 按首次提示文字识别托盘分组。注册时固定产品名，后续采样再更新为本地化汇总。
    #[cfg(target_os = "windows")]
    let initial_tooltip = "JivaWatch";
    #[cfg(not(target_os = "windows"))]
    let initial_tooltip = text(app).app_name;
    let mut builder = TrayIconBuilder::with_id(id)
        .tooltip(initial_tooltip)
        .menu(&tray_menu(app)?)
        .show_menu_on_left_click(false);
    let item = TrayItem::DISPLAY_ORDER.into_iter().find(|item| item.id() == id);
    if let Some(item) = item {
        // 第一次采样之前先画占位读数，托盘里不会出现空白图标。
        #[cfg(target_os = "windows")]
        let pixels = Badge::new(item, &current_prefs(app), &Snapshot::default(), Palette::taskbar()).render();
        #[cfg(target_os = "linux")]
        let pixels = Badge::new(item, &current_prefs(app), &Snapshot::default()).render();
        #[cfg(not(any(target_os = "linux", target_os = "windows")))]
        let pixels = {
            let (_, caption, _) = tray_reading(item, &current_prefs(app), &Snapshot::default());
            tray_icon::render(
                &tray_icon::Reading::Text("--".into()),
                caption,
                tray_icon::NEUTRAL,
                TRAY_ICON_SIZE,
            )
        };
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
        "settings" => open_settings(app.clone()),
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
                #[cfg(target_os = "windows")]
                if !window.is_visible().unwrap_or(false) || popover_is_foreground(window) {
                    return;
                }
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

#[cfg(all(test, target_os = "windows"))]
mod tests {
    use super::{order_visible_slots, popover_position};
    use tauri::{PhysicalPosition, PhysicalRect, PhysicalSize};

    #[test]
    fn places_popover_inside_all_four_taskbar_edges() {
        let position = |x, y, w, h, center| {
            let area = PhysicalRect {
                position: PhysicalPosition::new(x, y),
                size: PhysicalSize::new(w, h),
            };
            let point = popover_position(&area, (416.0, 439.0), center, 32.0, 6.0);
            (point.x, point.y)
        };
        assert_eq!(position(48, 0, 2512, 1440, (24.0, 676.0)), (54, 457));
        assert_eq!(position(0, 0, 2512, 1440, (2536.0, 676.0)), (2090, 457));
        assert_eq!(position(0, 48, 2560, 1392, (1812.0, 24.0)), (1604, 54));
        assert_eq!(position(0, 0, 2560, 1392, (1812.0, 1416.0)), (1604, 947));
        assert_eq!(position(0, 0, 2512, 1440, (2536.0, 1420.0)), (2090, 995));
    }

    #[test]
    fn orders_pinned_icons_and_overflow_rows() {
        let mut slots = ["cpu", "mem", "dsk", "net"];
        order_visible_slots(&mut slots, &[Some((96, 0)), Some((0, 0)), Some((64, 0)), Some((32, 0))]);
        assert_eq!(slots, ["mem", "net", "dsk", "cpu"]);
        order_visible_slots(
            &mut slots,
            &[Some((0, 32)), Some((32, 32)), Some((32, 0)), Some((0, 0))],
        );
        assert_eq!(slots, ["cpu", "dsk", "mem", "net"]);
    }

    #[test]
    fn orders_vertical_taskbar_from_top_to_bottom() {
        let mut slots = ["net", "cpu", "mem"];
        order_visible_slots(&mut slots, &[Some((-32, 96)), Some((-32, 32)), Some((-32, 64))]);
        assert_eq!(slots, ["cpu", "mem", "net"]);
    }

    #[test]
    fn preserves_hidden_or_unavailable_slots() {
        let mut slots = ["net", "tmp", "dsk", "mem", "cpu"];
        order_visible_slots(
            &mut slots,
            &[None, Some((0, 0)), Some((64, 0)), Some((0, 0)), Some((32, 0))],
        );
        assert_eq!(slots, ["net", "tmp", "cpu", "mem", "dsk"]);
        order_visible_slots(&mut slots, &[Some((0, 0)); 5]);
        assert_eq!(slots, ["net", "tmp", "cpu", "mem", "dsk"]);
    }
}
