use std::mem::size_of;

use windows::Win32::Foundation::{POINT, RECT};
use windows::Win32::Graphics::Dwm::{DWMWA_EXTENDED_FRAME_BOUNDS, DwmGetWindowAttribute};
use windows::Win32::Graphics::Gdi::{
    GetMonitorInfoW, MONITOR_DEFAULTTONEAREST, MONITORINFO, MONITORINFOEXW, MonitorFromWindow,
};
use windows::Win32::UI::Input::KeyboardAndMouse::{GetAsyncKeyState, VK_LBUTTON};
use windows::Win32::UI::WindowsAndMessaging::{
    GWL_STYLE, GetClassNameW, GetCursorPos, GetDesktopWindow, GetForegroundWindow, GetShellWindow,
    GetWindowLongW, GetWindowRect, GetWindowThreadProcessId, IsIconic, IsWindowVisible,
    SPI_GETCLIENTAREAANIMATION, SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS, SystemParametersInfoW,
    WS_CAPTION,
};

use crate::display::DpiContext;

pub fn pointer_and_primary_button() -> Option<(f64, f64, bool)> {
    let _dpi = DpiContext::physical().ok();
    let mut point = POINT::default();
    // SAFETY: [Buffer layout] point is an initialized POINT out-parameter.
    unsafe { GetCursorPos(&raw mut point) }.ok()?;
    // SAFETY: [FFI contract] GetAsyncKeyState takes a virtual key code and has no preconditions.
    let state = unsafe { GetAsyncKeyState(i32::from(VK_LBUTTON.0)) };
    // The high bit (key down) is the i16 sign bit.
    let pressed = state < 0;
    Some((f64::from(point.x), f64::from(point.y), pressed))
}

pub fn reduce_motion() -> bool {
    let mut animations_enabled = 1i32;
    // SAFETY: [Buffer layout] SPI_GETCLIENTAREAANIMATION writes a BOOL (i32) into animations_enabled.
    let ok = unsafe {
        SystemParametersInfoW(
            SPI_GETCLIENTAREAANIMATION,
            0,
            Some(std::ptr::from_mut(&mut animations_enabled).cast()),
            SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
        )
    };
    ok.is_ok() && animations_enabled == 0
}

pub fn fullscreen_display_names() -> Vec<String> {
    let _dpi = DpiContext::physical().ok();
    // SAFETY: [FFI contract] GetForegroundWindow has no preconditions.
    let hwnd = unsafe { GetForegroundWindow() };
    if hwnd.0.is_null() {
        return Vec::new();
    }
    // SAFETY: [FFI contract] Shell/desktop queries have no preconditions.
    if hwnd == unsafe { GetDesktopWindow() } || hwnd == unsafe { GetShellWindow() } {
        return Vec::new();
    }
    // SAFETY: [FFI contract] Window state checks accept any top-level HWND.
    if !unsafe { IsWindowVisible(hwnd) }.as_bool() || unsafe { IsIconic(hwnd) }.as_bool() {
        return Vec::new();
    }
    let mut pid = 0u32;
    // SAFETY: [Buffer layout] pid is an initialized u32 out-parameter.
    let _tid = unsafe { GetWindowThreadProcessId(hwnd, Some(&raw mut pid)) };
    if pid == 0 || pid == std::process::id() {
        return Vec::new();
    }
    let mut class_buf = [0u16; 64];
    // SAFETY: [Buffer layout] class_buf is a writable UTF-16 buffer.
    let len = unsafe { GetClassNameW(hwnd, &mut class_buf) };
    let class_name = String::from_utf16_lossy(
        class_buf
            .get(..usize::try_from(len).unwrap_or(0))
            .unwrap_or_default(),
    );
    if matches!(
        class_name.as_str(),
        "Progman" | "WorkerW" | "Shell_TrayWnd" | "Shell_SecondaryTrayWnd"
    ) {
        return Vec::new();
    }

    let mut win_rect = RECT::default();
    // SAFETY: [Buffer layout] win_rect matches DWMWA_EXTENDED_FRAME_BOUNDS size.
    let dwm_ok = unsafe {
        DwmGetWindowAttribute(
            hwnd,
            DWMWA_EXTENDED_FRAME_BOUNDS,
            std::ptr::from_mut(&mut win_rect).cast(),
            u32::try_from(size_of::<RECT>()).unwrap_or(16),
        )
    }
    .is_ok();
    if !dwm_ok {
        // SAFETY: [Buffer layout] win_rect is an initialized RECT out-parameter.
        if unsafe { GetWindowRect(hwnd, &raw mut win_rect) }.is_err() {
            return Vec::new();
        }
    }

    // SAFETY: [FFI contract] MonitorFromWindow accepts any valid HWND.
    let monitor = unsafe { MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST) };
    if monitor.0.is_null() {
        return Vec::new();
    }
    let mut info = MONITORINFOEXW::default();
    info.monitorInfo.cbSize = u32::try_from(size_of::<MONITORINFOEXW>()).unwrap_or(0);
    // SAFETY: [Buffer layout] MONITORINFOEXW starts with MONITORINFO and cbSize matches.
    if !unsafe { GetMonitorInfoW(monitor, std::ptr::from_mut(&mut info).cast::<MONITORINFO>()) }
        .as_bool()
    {
        return Vec::new();
    }

    let mon = info.monitorInfo.rcMonitor;
    let work = info.monitorInfo.rcWork;
    let covers_monitor = win_rect.left <= mon.left + 2
        && win_rect.top <= mon.top + 2
        && win_rect.right >= mon.right - 2
        && win_rect.bottom >= mon.bottom - 2;
    if !covers_monitor {
        return Vec::new();
    }

    // SAFETY: [FFI contract] GetWindowLongW reads style bits for a live HWND.
    let style = u32::from_ne_bytes(unsafe { GetWindowLongW(hwnd, GWL_STYLE) }.to_ne_bytes());
    let has_caption = (style & WS_CAPTION.0) == WS_CAPTION.0;
    let covers_taskbar = work.left != mon.left
        || work.top != mon.top
        || work.right != mon.right
        || work.bottom != mon.bottom;
    if has_caption && !covers_taskbar {
        return Vec::new();
    }

    let units = info
        .szDevice
        .split(|unit| *unit == 0)
        .next()
        .unwrap_or_default();
    let name = String::from_utf16_lossy(units);
    if name.is_empty() {
        Vec::new()
    } else {
        vec![name]
    }
}
