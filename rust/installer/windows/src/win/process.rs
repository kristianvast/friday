use crate::paths::APP_EXE_NAME;
use crate::win::SetupError;
use std::ffi::OsString;
use std::os::windows::ffi::OsStringExt;
use std::os::windows::process::CommandExt;
use std::path::Path;
use std::process::Command;
use std::thread;
use std::time::{Duration, Instant};
use windows::Win32::Foundation::{CloseHandle, HANDLE, HWND, LPARAM, WPARAM};
use windows::Win32::System::Diagnostics::ToolHelp::{
    CreateToolhelp32Snapshot, PROCESSENTRY32W, Process32FirstW, Process32NextW, TH32CS_SNAPPROCESS,
};
use windows::Win32::System::RemoteDesktop::ProcessIdToSessionId;
use windows::Win32::System::Threading::{
    CREATE_NEW_PROCESS_GROUP, CREATE_NO_WINDOW, DETACHED_PROCESS, OpenProcess, PROCESS_SYNCHRONIZE,
    PROCESS_TERMINATE, TerminateProcess, WaitForSingleObject,
};
use windows::Win32::UI::WindowsAndMessaging::{
    EnumWindows, GetWindowThreadProcessId, PostMessageW, WM_CLOSE,
};
use windows::core::BOOL;

struct OwnedHandle(HANDLE);

impl Drop for OwnedHandle {
    fn drop(&mut self) {
        if !self.0.is_invalid() {
            // SAFETY: `self.0` is an owned Win32 kernel handle opened in this module.
            if let Err(err) = unsafe { CloseHandle(self.0) } {
                eprintln!("CloseHandle failed: {err}");
            }
        }
    }
}

pub fn find_running_friday_pids() -> Result<Vec<u32>, SetupError> {
    // SAFETY: `CreateToolhelp32Snapshot` with `TH32CS_SNAPPROCESS` and pid 0 takes no pointers.
    let snap = unsafe { CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) }
        .map_err(|err| SetupError::CloseRunning(err.to_string()))?;
    let _guard = OwnedHandle(snap);

    let mut entry = PROCESSENTRY32W {
        dwSize: u32::try_from(std::mem::size_of::<PROCESSENTRY32W>()).unwrap_or(0),
        ..PROCESSENTRY32W::default()
    };
    let mut pids = Vec::new();
    let current_pid = std::process::id();
    let my_session = session_id_for(current_pid);

    // SAFETY: `snap` is valid and `entry.dwSize` is initialized to `size_of::<PROCESSENTRY32W>()`.
    let mut ok = unsafe { Process32FirstW(snap, &raw mut entry) }.is_ok();
    while ok {
        let len = entry
            .szExeFile
            .iter()
            .position(|&c| c == 0)
            .unwrap_or(entry.szExeFile.len());
        if let Some(slice) = entry.szExeFile.get(..len) {
            let name = OsString::from_wide(slice).to_string_lossy().into_owned();
            if name.eq_ignore_ascii_case(APP_EXE_NAME)
                && entry.th32ProcessID != current_pid
                && session_id_for(entry.th32ProcessID) == my_session
            {
                pids.push(entry.th32ProcessID);
            }
        }
        // SAFETY: `snap` is valid and `entry` was initialized by `Process32FirstW`.
        ok = unsafe { Process32NextW(snap, &raw mut entry) }.is_ok();
    }
    Ok(pids)
}

fn session_id_for(pid: u32) -> Option<u32> {
    let mut session = 0_u32;
    // SAFETY: `session` is a valid stack `u32` writable by `ProcessIdToSessionId`.
    unsafe { ProcessIdToSessionId(pid, &raw mut session) }
        .ok()
        .map(|()| session)
}

pub fn close_running_friday() -> Result<bool, SetupError> {
    let pids = find_running_friday_pids()?;
    if pids.is_empty() {
        return Ok(false);
    }

    for &pid in &pids {
        post_close_to_pid(pid);
    }

    let deadline = Instant::now() + Duration::from_secs(3);
    while Instant::now() < deadline {
        if find_running_friday_pids()?.is_empty() {
            return Ok(true);
        }
        thread::sleep(Duration::from_millis(120));
    }

    for pid in find_running_friday_pids()? {
        terminate_pid(pid)?;
    }
    Ok(true)
}

pub fn launch_friday(app_exe: &Path) -> Result<(), SetupError> {
    Command::new(app_exe)
        .creation_flags(DETACHED_PROCESS.0)
        .spawn()
        .map_err(|err| SetupError::Filesystem(format!("could not start Friday: {err}")))?;
    Ok(())
}

pub fn schedule_self_cleanup(setup_exe: &Path, install_dir: &Path) -> Result<(), SetupError> {
    let setup = setup_exe.to_string_lossy();
    let dir = install_dir.to_string_lossy();
    let raw =
        format!("/d /c \"ping -n 3 127.0.0.1 >nul & del /f /q \"{setup}\" & rmdir \"{dir}\"\"");
    Command::new("cmd.exe")
        .raw_arg(raw)
        .creation_flags((CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP).0)
        .spawn()
        .map_err(|err| SetupError::Filesystem(format!("could not schedule cleanup: {err}")))?;
    Ok(())
}

fn post_close_to_pid(target_pid: u32) {
    let lparam = LPARAM(isize::try_from(target_pid).unwrap_or(0));
    // SAFETY: `enum_close_proc` is a valid `WNDENUMPROC` and `lparam` carries the target PID by value.
    if let Err(err) = unsafe { EnumWindows(Some(enum_close_proc), lparam) } {
        eprintln!("EnumWindows failed: {err}");
    }
}

unsafe extern "system" fn enum_close_proc(hwnd: HWND, lparam: LPARAM) -> BOOL {
    let target = u32::try_from(lparam.0).unwrap_or(0);
    let mut pid = 0_u32;
    // SAFETY: `hwnd` is provided by `EnumWindows` and `pid` is a valid writable `u32`.
    let _ = unsafe { GetWindowThreadProcessId(hwnd, Some(&raw mut pid)) };
    if pid == target {
        // SAFETY: `PostMessageW` with `WM_CLOSE` is safe for any valid `HWND`.
        if let Err(err) = unsafe { PostMessageW(Some(hwnd), WM_CLOSE, WPARAM(0), LPARAM(0)) } {
            eprintln!("PostMessageW(WM_CLOSE) failed: {err}");
        }
    }
    BOOL(1)
}

fn terminate_pid(pid: u32) -> Result<(), SetupError> {
    // SAFETY: `OpenProcess` is safe with valid access flags and a process ID.
    let handle = unsafe { OpenProcess(PROCESS_TERMINATE | PROCESS_SYNCHRONIZE, false, pid) }
        .map_err(|err| SetupError::CloseRunning(err.to_string()))?;
    let _guard = OwnedHandle(handle);

    // SAFETY: `handle` was opened with `PROCESS_TERMINATE`.
    unsafe { TerminateProcess(handle, 1) }
        .map_err(|err| SetupError::CloseRunning(err.to_string()))?;
    // SAFETY: `handle` was opened with `PROCESS_SYNCHRONIZE`.
    let _ = unsafe { WaitForSingleObject(handle, 3_000) };
    Ok(())
}
