//! Windows: the clipboard's sequence number moves with every copy and is
//! read without opening the clipboard; the text itself is `CF_UNICODETEXT`,
//! read and written with the clipboard open, which another program may
//! hold for a moment, so opening is tried a few times.

use std::time::Duration;

use windows_sys::Win32::Foundation::{GlobalFree, HANDLE};
use windows_sys::Win32::System::DataExchange::{
    CloseClipboard, EmptyClipboard, EnumClipboardFormats, GetClipboardData,
    GetClipboardSequenceNumber, IsClipboardFormatAvailable, OpenClipboard,
    RegisterClipboardFormatW, SetClipboardData,
};
use windows_sys::Win32::System::Memory::{
    GMEM_MOVEABLE, GlobalAlloc, GlobalLock, GlobalSize, GlobalUnlock,
};

use crate::borrow::{Format, MAX_SAVED, Saved};
use crate::{Access, Contents, Error, MAX_TEXT};

pub(crate) const SUPPORTED: bool = true;

/// `CF_UNICODETEXT`, which windows-sys keeps in a module this crate has no
/// other use for.
const CF_UNICODETEXT: u32 = 13;

/// The format careful apps put beside what must not be recorded or synced
/// (passwords), which clipboard managers honour.
const DO_NOT_SHARE: &str = "ExcludeClipboardContentFromMonitorProcessing";

pub(crate) fn change_count() -> Option<u64> {
    // SAFETY: no arguments; reads a counter.
    Some(u64::from(unsafe { GetClipboardSequenceNumber() }))
}

/// Windows lets any program read the clipboard.
pub(crate) fn access() -> Access {
    Access::Allowed
}

/// The clipboard, open until dropped.
struct Open;

impl Open {
    fn new() -> Result<Self, Error> {
        for _ in 0..10 {
            // SAFETY: a null owner opens it for this task.
            if unsafe { OpenClipboard(std::ptr::null_mut()) } != 0 {
                return Ok(Self);
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        Err(Error(format!(
            "another program holds the clipboard: {}",
            std::io::Error::last_os_error()
        )))
    }
}

impl Drop for Open {
    fn drop(&mut self) {
        // SAFETY: opened in `new`, closed once.
        unsafe { CloseClipboard() };
    }
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(Some(0)).collect()
}

/// The bytes behind a clipboard handle to global memory, at most `limit`
/// of them; `None` for none or more.
///
/// # Safety
/// `handle` must be null or one `GetClipboardData` returned for a format
/// kept in global memory, with the clipboard still open.
unsafe fn copy_out(handle: HANDLE, limit: usize) -> Option<Vec<u8>> {
    if handle.is_null() {
        return None;
    }
    // SAFETY: a live handle to global memory, as the caller guarantees.
    let size = unsafe { GlobalSize(handle) };
    if size == 0 || size > limit {
        return None;
    }
    // SAFETY: as above; locked for the copy below.
    let data = unsafe { GlobalLock(handle) }.cast::<u8>();
    if data.is_null() {
        return None;
    }
    // SAFETY: `size` bytes of the locked block are readable.
    let bytes = unsafe { std::slice::from_raw_parts(data, size) }.to_vec();
    // SAFETY: locked above.
    unsafe { GlobalUnlock(handle) };
    Some(bytes)
}

/// Puts `bytes` on the open clipboard as `format`.
///
/// # Safety
/// The clipboard must be open and emptied by this thread, and `format` one
/// kept in global memory.
unsafe fn put(format: u32, bytes: &[u8]) -> Result<(), Error> {
    // SAFETY: a fresh movable block.
    let memory = unsafe { GlobalAlloc(GMEM_MOVEABLE, bytes.len().max(1)) };
    if memory.is_null() {
        return Err(Error("no memory for the clipboard".into()));
    }
    // SAFETY: the block just allocated, locked for the copy.
    let target = unsafe { GlobalLock(memory) }.cast::<u8>();
    if target.is_null() {
        // SAFETY: still ours.
        unsafe { GlobalFree(memory) };
        return Err(Error("no memory for the clipboard".into()));
    }
    // SAFETY: the bytes fit the block, which nothing else uses.
    unsafe {
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), target, bytes.len());
        GlobalUnlock(memory);
    }
    // SAFETY: the clipboard is open, and takes the block on success.
    let placed: HANDLE = unsafe { SetClipboardData(format, memory) };
    if placed.is_null() {
        let error = std::io::Error::last_os_error();
        // SAFETY: not taken, so still ours.
        unsafe { GlobalFree(memory) };
        return Err(Error(format!("Windows did not take the contents: {error}")));
    }
    Ok(())
}

/// Empties the open clipboard, which makes it this thread's to fill.
fn empty(_open: &Open) -> Result<(), Error> {
    // SAFETY: the clipboard is open.
    if unsafe { EmptyClipboard() } == 0 {
        return Err(Error(format!(
            "the clipboard could not be emptied: {}",
            std::io::Error::last_os_error()
        )));
    }
    Ok(())
}

/// The id of a format named by the app that made it.
fn registered(name: &str) -> u32 {
    let name = wide(name);
    // SAFETY: a NUL-terminated name.
    unsafe { RegisterClipboardFormatW(name.as_ptr()) }
}

fn little_endian(units: &[u16]) -> Vec<u8> {
    units.iter().flat_map(|unit| unit.to_le_bytes()).collect()
}

pub(crate) fn read() -> Result<Contents, Error> {
    let _open = Open::new()?;
    let format = registered(DO_NOT_SHARE);
    // SAFETY: the clipboard is open.
    if format != 0 && unsafe { IsClipboardFormatAvailable(format) } != 0 {
        return Ok(Contents::Concealed);
    }
    // SAFETY: the clipboard is open, and this format is global memory.
    let bytes = unsafe { copy_out(GetClipboardData(CF_UNICODETEXT), MAX_TEXT * 2) };
    let Some(bytes) = bytes else {
        return Ok(Contents::Other);
    };
    let units: Vec<u16> = bytes
        .as_chunks::<2>()
        .0
        .iter()
        .map(|pair| u16::from_le_bytes(*pair))
        .take_while(|&unit| unit != 0)
        .collect();
    Ok(Contents::Text(String::from_utf16_lossy(&units)))
}

pub(crate) fn write(text: &str) -> Result<(), Error> {
    let open = Open::new()?;
    empty(&open)?;
    // SAFETY: open and emptied; this format is global memory.
    unsafe { put(CF_UNICODETEXT, &little_endian(&wide(text))) }
}

/// Whether a format is a drawing object or belongs to its owner's window,
/// not a block of memory to copy. Windows makes the bitmap formats again
/// from the DIB beside them.
fn not_memory(format: u32) -> bool {
    /// `CF_BITMAP`, `CF_METAFILEPICT`, `CF_PALETTE` and `CF_ENHMETAFILE`.
    const DRAWING: [u32; 4] = [2, 3, 9, 14];
    // `CF_OWNERDISPLAY` to `CF_DSPENHMETAFILE`, then the private and GDI
    // object ranges.
    DRAWING.contains(&format) || (0x80..0x400).contains(&format)
}

pub(crate) fn save() -> Result<Saved, Error> {
    let _open = Open::new()?;
    let mut size = 0;
    let mut formats = Vec::new();
    let mut format = 0;
    loop {
        // SAFETY: the clipboard is open; 0 starts, the last format goes on.
        format = unsafe { EnumClipboardFormats(format) };
        if format == 0 {
            break;
        }
        if not_memory(format) {
            continue;
        }
        // SAFETY: the clipboard is open.
        let handle = unsafe { GetClipboardData(format) };
        // SAFETY: from the call above, and a format kept in global memory.
        let length = if handle.is_null() {
            0
        } else {
            unsafe { GlobalSize(handle) }
        };
        size += length;
        if size > MAX_SAVED {
            return Err(Error("the clipboard holds too much to put aside".into()));
        }
        // SAFETY: as above.
        if let Some(bytes) = unsafe { copy_out(handle, MAX_SAVED) } {
            formats.push((Format::Numbered(format), bytes));
        }
    }
    Ok(Saved(vec![formats]))
}

pub(crate) fn restore(saved: &Saved) -> Result<(), Error> {
    let open = Open::new()?;
    empty(&open)?;
    let mut result = Ok(());
    for (format, bytes) in saved.0.iter().flatten() {
        if let Format::Numbered(format) = format {
            // SAFETY: open and emptied; `save` kept only memory formats.
            // One refused format does not keep the others off.
            result = result.and(unsafe { put(*format, bytes) });
        }
    }
    result
}

pub(crate) fn write_passing(text: &str) -> Result<(), Error> {
    let open = Open::new()?;
    empty(&open)?;
    // SAFETY: open and emptied; both formats are global memory.
    unsafe {
        put(CF_UNICODETEXT, &little_endian(&wide(text)))?;
        put(registered(DO_NOT_SHARE), &[0; 4])
    }
}

/// Where Chromium apps, VS Code among them, keep data of their own.
pub(crate) fn web_custom_data() -> Option<Vec<u8>> {
    let format = registered("Chromium Web Custom MIME Data Format");
    let _open = Open::new().ok()?;
    // SAFETY: the clipboard is open, and this format is global memory.
    unsafe { copy_out(GetClipboardData(format), MAX_SAVED) }
}
