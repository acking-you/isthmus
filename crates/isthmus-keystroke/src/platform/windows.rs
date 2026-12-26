//! Windows: keys through `SendInput`.

use std::time::{Duration, Instant};

use windows_sys::Win32::Foundation::CloseHandle;
use windows_sys::Win32::Security::{
    GetTokenInformation, TOKEN_ELEVATION, TOKEN_QUERY, TokenElevation,
};
use windows_sys::Win32::System::Threading::{
    OpenProcess, OpenProcessToken, PROCESS_QUERY_LIMITED_INFORMATION,
};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    GetAsyncKeyState, INPUT, INPUT_0, INPUT_KEYBOARD, KEYBDINPUT, KEYEVENTF_EXTENDEDKEY,
    KEYEVENTF_KEYUP, SendInput, VIRTUAL_KEY, VK_CONTROL, VK_INSERT, VK_LMENU, VK_LSHIFT, VK_LWIN,
    VK_RMENU, VK_RSHIFT, VK_RWIN, VK_V,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{GetForegroundWindow, GetWindowThreadProcessId};

use crate::{Keystroke, PressError};

/// How long the shortcut's other keys may stay down before they are let go
/// of on the user's behalf.
const RELEASE: Duration = Duration::from_millis(300);

/// The keys that would turn Ctrl+Insert into something else.
const IN_THE_WAY: [VIRTUAL_KEY; 6] = [VK_LSHIFT, VK_RSHIFT, VK_LMENU, VK_RMENU, VK_LWIN, VK_RWIN];

fn held(key: VIRTUAL_KEY) -> bool {
    // SAFETY: reads one key's state.
    let state = unsafe { GetAsyncKeyState(i32::from(key)) };
    // The high bit is "down now".
    state < 0
}

fn key(key: VIRTUAL_KEY, up: bool) -> INPUT {
    let extended = matches!(key, VK_INSERT | VK_RMENU | VK_LWIN | VK_RWIN);
    let flags =
        if up { KEYEVENTF_KEYUP } else { 0 } | if extended { KEYEVENTF_EXTENDEDKEY } else { 0 };
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: key,
                wScan: 0,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: 0,
            },
        },
    }
}

/// A key no keyboard has. Pressed between an Alt or Win going down and up,
/// it keeps the app from opening its menu.
const NOTHING: VIRTUAL_KEY = 0xE8;

/// The keys that make `main` a chord with Ctrl alone while the user still
/// holds `stuck`, and perhaps Ctrl too. What they hold is down again
/// afterwards, as the apps would otherwise see the shortcut's own repeats
/// as typing.
fn chord(main: VIRTUAL_KEY, control_held: bool, stuck: &[VIRTUAL_KEY]) -> Vec<INPUT> {
    let nothing = || [key(NOTHING, false), key(NOTHING, true)];
    let mut inputs = Vec::new();
    if !control_held {
        inputs.push(key(VK_CONTROL, false));
    }
    if !stuck.is_empty() {
        inputs.extend(nothing());
        inputs.extend(stuck.iter().map(|&held| key(held, true)));
    }
    inputs.extend([key(main, false), key(main, true)]);
    if !stuck.is_empty() {
        inputs.extend(stuck.iter().map(|&held| key(held, false)));
        inputs.extend(nothing());
    }
    if !control_held {
        inputs.push(key(VK_CONTROL, true));
    }
    inputs
}

/// Presses Ctrl+Insert or Ctrl+V. Not Ctrl+C: in a terminal without a
/// selection that interrupts the running command, while Ctrl+Insert only
/// ever copies.
pub(crate) fn press(keystroke: Keystroke) -> Result<(), PressError> {
    if front_is_out_of_reach() {
        return Err(PressError::Elevated);
    }
    let deadline = Instant::now() + RELEASE;
    while IN_THE_WAY.into_iter().any(held) && Instant::now() < deadline {
        std::thread::sleep(Duration::from_millis(10));
    }
    let main = match keystroke {
        Keystroke::Copy => VK_INSERT,
        Keystroke::Paste => VK_V,
    };
    let stuck: Vec<_> = IN_THE_WAY.into_iter().filter(|&key| held(key)).collect();
    let inputs = chord(main, held(VK_CONTROL), &stuck);
    let count = u32::try_from(inputs.len()).unwrap_or(0);
    let size = i32::try_from(size_of::<INPUT>()).unwrap_or(0);
    // SAFETY: `count` initialized inputs of `size` bytes each.
    let sent = unsafe { SendInput(count, inputs.as_ptr(), size) };
    if sent == count {
        Ok(())
    } else {
        Err(PressError::NotDelivered)
    }
}

/// Whether the app in front runs as administrator and this one does not.
/// Windows then drops the keys and reports them as sent.
fn front_is_out_of_reach() -> bool {
    let mut pid = 0;
    // SAFETY: a valid out pointer; no window in front leaves it zero.
    unsafe { GetWindowThreadProcessId(GetForegroundWindow(), &mut pid) };
    // A program whose token this one may not see is above it as well.
    pid != 0 && elevated(pid).unwrap_or(true) && !elevated(std::process::id()).unwrap_or(false)
}

/// Whether a process runs as administrator; `None` when it does not say.
fn elevated(pid: u32) -> Option<bool> {
    // SAFETY: a plain query; the handle is closed below.
    let process = unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid) };
    if process.is_null() {
        return None;
    }
    let mut token = std::ptr::null_mut();
    // SAFETY: a live handle and a valid out pointer.
    let opened = unsafe { OpenProcessToken(process, TOKEN_QUERY, &mut token) };
    // SAFETY: opened above, closed once.
    unsafe { CloseHandle(process) };
    if opened == 0 {
        return None;
    }
    let mut elevation = TOKEN_ELEVATION { TokenIsElevated: 0 };
    let size = u32::try_from(size_of::<TOKEN_ELEVATION>()).unwrap_or(0);
    let mut written = 0;
    // SAFETY: a live token and a buffer of `size` bytes for this class.
    let read = unsafe {
        GetTokenInformation(
            token,
            TokenElevation,
            std::ptr::from_mut(&mut elevation).cast(),
            size,
            &mut written,
        )
    };
    // SAFETY: opened above, closed once.
    unsafe { CloseHandle(token) };
    (read != 0).then_some(elevation.TokenIsElevated != 0)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The app sees Ctrl and the key alone, and every key the user holds
    /// is down again when the chord ends, Ctrl among them.
    #[test]
    fn held_keys_are_down_again_after_a_chord() {
        let pressed = |control_held, stuck: &[VIRTUAL_KEY]| -> Vec<(VIRTUAL_KEY, bool)> {
            chord(VK_V, control_held, stuck)
                .iter()
                // SAFETY: `key` makes keyboard inputs only.
                .map(|input| unsafe { input.Anonymous.ki })
                .map(|ki| (ki.wVk, ki.dwFlags & KEYEVENTF_KEYUP == 0))
                .filter(|&(key, _)| key != NOTHING)
                .collect()
        };
        let main = [(VK_V, true), (VK_V, false)];
        assert_eq!(pressed(true, &[]), main);
        assert_eq!(
            pressed(false, &[]),
            [(VK_CONTROL, true), main[0], main[1], (VK_CONTROL, false)]
        );
        assert_eq!(
            pressed(true, &[VK_LSHIFT]),
            [(VK_LSHIFT, false), main[0], main[1], (VK_LSHIFT, true)]
        );
    }
}
