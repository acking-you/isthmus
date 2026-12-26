//! Windows: the programs with a window.

use windows_sys::Win32::Foundation::{CloseHandle, HWND, LPARAM};
use windows_sys::Win32::System::Threading::{
    OpenProcess, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION, QueryFullProcessImageNameW,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    EnumWindows, GW_OWNER, GWL_EXSTYLE, GetWindow, GetWindowLongW, GetWindowTextLengthW,
    GetWindowThreadProcessId, IsWindowVisible, WS_EX_TOOLWINDOW,
};
use windows_sys::core::BOOL;

use crate::App;

pub(crate) fn running_apps() -> Vec<App> {
    let mut apps: Vec<App> = Vec::new();
    // SAFETY: the callback gets the pointer below back, valid for the call,
    // which returns only once every window was listed.
    unsafe { EnumWindows(Some(list_window), std::ptr::from_mut(&mut apps) as LPARAM) };
    apps
}

/// Adds the program behind a window the taskbar would show.
unsafe extern "system" fn list_window(window: HWND, apps: LPARAM) -> BOOL {
    // SAFETY: plain queries on a window handle, valid or not.
    let listed = unsafe {
        IsWindowVisible(window) != 0
            && GetWindowTextLengthW(window) > 0
            && GetWindow(window, GW_OWNER).is_null()
            && GetWindowLongW(window, GWL_EXSTYLE).cast_unsigned() & WS_EX_TOOLWINDOW == 0
    };
    if listed && let Some(id) = program_of(window) {
        let name = id
            .strip_suffix(".exe")
            .or_else(|| id.strip_suffix(".EXE"))
            .unwrap_or(&id)
            .to_owned();
        // SAFETY: `running_apps` passed a `Vec<App>` that outlives the call.
        let apps = unsafe { &mut *(apps as *mut Vec<App>) };
        apps.push(App { name, id });
    }
    1
}

/// The file name of the program that owns `window`.
fn program_of(window: HWND) -> Option<String> {
    let mut pid = 0;
    // SAFETY: a valid out pointer.
    unsafe { GetWindowThreadProcessId(window, &mut pid) };
    if pid == 0 || pid == std::process::id() {
        return None;
    }
    // SAFETY: a plain query; the handle is closed below.
    let process = unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid) };
    if process.is_null() {
        return None;
    }
    let mut path = [0_u16; 1024];
    let mut length = 1024;
    // SAFETY: a live handle and a buffer of `length` units.
    let read = unsafe {
        QueryFullProcessImageNameW(process, PROCESS_NAME_WIN32, path.as_mut_ptr(), &mut length)
    };
    // SAFETY: opened above, closed once.
    unsafe { CloseHandle(process) };
    if read == 0 {
        return None;
    }
    let path = String::from_utf16_lossy(path.get(..length as usize)?);
    let name = path.rsplit('\\').next()?;
    (!name.is_empty()).then(|| name.to_owned())
}
