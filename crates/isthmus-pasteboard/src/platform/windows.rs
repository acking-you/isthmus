//! Windows: the clipboard's sequence number moves with every copy and is
//! read without opening the clipboard; the text itself is `CF_UNICODETEXT`,
//! read and written with the clipboard open, which another program may
//! hold for a moment, so opening is tried a few times.

use std::time::Duration;

use windows_sys::Win32::Foundation::{GlobalFree, HANDLE};
use windows_sys::Win32::Graphics::Gdi::{
    DeleteEnhMetaFile, GetEnhMetaFileBits, SetEnhMetaFileBits,
};
use windows_sys::Win32::System::DataExchange::{
    CloseClipboard, EmptyClipboard, EnumClipboardFormats, GetClipboardData,
    GetClipboardSequenceNumber, IsClipboardFormatAvailable, OpenClipboard,
    RegisterClipboardFormatW, SetClipboardData,
};
use windows_sys::Win32::System::Memory::{
    GMEM_MOVEABLE, GlobalAlloc, GlobalLock, GlobalSize, GlobalUnlock,
};

use crate::{Access, Contents, Error, Format, MAX_SAVED, MAX_TEXT, Saved};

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
    if size > limit {
        return None;
    }
    if size == 0 {
        // A mark that says all by being there.
        return Some(Vec::new());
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

/// `text` as the bytes of `CF_UNICODETEXT`: UTF-16, low byte first, with
/// the NUL that ends it.
fn unicode_text(text: &str) -> Vec<u8> {
    text.encode_utf16()
        .chain(Some(0))
        .flat_map(u16::to_le_bytes)
        .collect()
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
    let units = bytes
        .as_chunks::<2>()
        .0
        .iter()
        .map(|pair| u16::from_le_bytes(*pair))
        .take_while(|&unit| unit != 0);
    // As `String::from_utf16_lossy` reads them, without a buffer of units
    // in between.
    let text = char::decode_utf16(units)
        .map(|unit| unit.unwrap_or(char::REPLACEMENT_CHARACTER))
        .collect();
    Ok(Contents::Text(text))
}

pub(crate) fn write(text: &str) -> Result<(), Error> {
    let open = Open::new()?;
    empty(&open)?;
    // SAFETY: open and emptied; this format is global memory.
    unsafe { put(CF_UNICODETEXT, &unicode_text(text)) }
}

/// How a format is kept while the clipboard is lent.
#[derive(Debug, PartialEq, Eq)]
enum Keep {
    /// A block of global memory, copied as it is.
    Memory,
    /// `CF_ENHMETAFILE`, a drawing with a function of its own to copy it.
    Drawing,
    /// Windows makes it again from another format, or its owner draws it
    /// for a clipboard viewer: nothing is lost without it.
    Remade,
    /// Only its owner knows what it is, so it cannot be put back.
    Opaque,
}

const CF_ENHMETAFILE: u32 = 14;

fn how_to_keep(format: u32) -> Keep {
    match format {
        CF_ENHMETAFILE => Keep::Drawing,
        // `CF_BITMAP` and `CF_PALETTE` come from the DIB, and
        // `CF_METAFILEPICT` from the enhanced one.
        2 | 3 | 9 => Keep::Remade,
        // `CF_DSPTEXT`, `CF_DSPBITMAP`, `CF_DSPMETAFILEPICT` and
        // `CF_DSPENHMETAFILE`.
        0x81 | 0x82 | 0x83 | 0x8E => Keep::Remade,
        // `CF_OWNERDISPLAY`, the private formats and the GDI objects.
        0x80 | 0x200..0x400 => Keep::Opaque,
        _ => Keep::Memory,
    }
}

/// The bytes of a drawing on the open clipboard.
fn copy_drawing(handle: HANDLE, limit: usize) -> Option<Vec<u8>> {
    // SAFETY: a drawing the open clipboard owns; no buffer asks its size.
    let size = unsafe { GetEnhMetaFileBits(handle, 0, std::ptr::null_mut()) };
    if size == 0 || size as usize > limit {
        return None;
    }
    let mut bytes = vec![0; size as usize];
    // SAFETY: as above, with a buffer of the size it gave.
    let copied = unsafe { GetEnhMetaFileBits(handle, size, bytes.as_mut_ptr()) };
    (copied == size).then_some(bytes)
}

/// Puts a drawing on the clipboard, open and emptied by this thread.
fn put_drawing(bytes: &[u8]) -> Result<(), Error> {
    let size = u32::try_from(bytes.len()).map_err(|_| Error("the drawing is too large".into()))?;
    // SAFETY: `size` readable bytes, which the call copies.
    let drawing = unsafe { SetEnhMetaFileBits(size, bytes.as_ptr()) };
    if drawing.is_null() {
        return Err(Error("Windows did not take the drawing".into()));
    }
    // SAFETY: the clipboard is open, and takes the drawing on success.
    if unsafe { SetClipboardData(CF_ENHMETAFILE, drawing) }.is_null() {
        // SAFETY: not taken, so still ours.
        unsafe { DeleteEnhMetaFile(drawing) };
        return Err(Error("Windows did not take the drawing".into()));
    }
    Ok(())
}

/// Every format, or an error when one of them could not be put back: then
/// the clipboard is not to be touched.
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
        let keep = how_to_keep(format);
        if keep == Keep::Remade {
            continue;
        }
        // SAFETY: the clipboard is open.
        let handle = unsafe { GetClipboardData(format) };
        let left = MAX_SAVED - size;
        let bytes = match keep {
            Keep::Drawing => copy_drawing(handle, left),
            // SAFETY: from the call above, a format in global memory.
            Keep::Memory => unsafe { copy_out(handle, left) },
            Keep::Remade | Keep::Opaque => None,
        };
        let Some(bytes) = bytes else {
            return Err(Error(format!(
                "format {format} on the clipboard cannot be put aside"
            )));
        };
        size += bytes.len();
        formats.push((Format::Numbered(format), bytes));
    }
    Ok(Saved(vec![formats]))
}

pub(crate) fn restore(saved: &Saved) -> Result<(), Error> {
    let open = Open::new()?;
    empty(&open)?;
    let mut result = Ok(());
    for (format, bytes) in saved.0.iter().flatten() {
        if let Format::Numbered(format) = format {
            // One refused format does not keep the others off.
            result = result.and(if *format == CF_ENHMETAFILE {
                put_drawing(bytes)
            } else {
                // SAFETY: open and emptied; `save` kept this one as memory.
                unsafe { put(*format, bytes) }
            });
        }
    }
    result
}

pub(crate) fn write_passing(text: &str) -> Result<(), Error> {
    let open = Open::new()?;
    empty(&open)?;
    // SAFETY: open and emptied; both formats are global memory.
    unsafe {
        put(CF_UNICODETEXT, &unicode_text(text))?;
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

#[cfg(test)]
mod tests {
    use super::*;

    /// What Windows makes again is left out, and what only its owner
    /// understands keeps the clipboard from being touched at all.
    #[test]
    fn only_what_can_be_put_back_is_kept() {
        const CF_BITMAP: u32 = 2;
        const CF_DIB: u32 = 8;
        const CF_PRIVATEFIRST: u32 = 0x200;
        assert_eq!(how_to_keep(CF_UNICODETEXT), Keep::Memory);
        assert_eq!(how_to_keep(CF_DIB), Keep::Memory);
        assert_eq!(how_to_keep(0xC123), Keep::Memory, "a named format");
        assert_eq!(how_to_keep(CF_ENHMETAFILE), Keep::Drawing);
        assert_eq!(how_to_keep(CF_BITMAP), Keep::Remade);
        assert_eq!(how_to_keep(CF_PRIVATEFIRST), Keep::Opaque);
    }
}
