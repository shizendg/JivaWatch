//! 各平台的计数来源。平台专属代码只在对应系统编译；文本解析放在 `procfs`，任何平台都能测试。

pub mod procfs;

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "macos")]
mod macos;
#[cfg(target_os = "windows")]
mod windows;

#[cfg(target_os = "linux")]
pub use linux::SystemSource;
#[cfg(target_os = "macos")]
pub use macos::SystemSource;
#[cfg(target_os = "windows")]
pub use windows::SystemSource;
