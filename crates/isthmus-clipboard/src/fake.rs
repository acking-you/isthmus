//! A clipboard in memory for this crate's tests, which never touch the
//! real one.

use std::sync::atomic::{AtomicBool, Ordering};

use parking_lot::Mutex;

use crate::borrow::{Format, Saved};
use crate::{Access, Contents, Error, Pasteboard};

/// A clipboard in memory, with a counter like the system's.
pub(crate) struct FakePasteboard {
    state: Mutex<(u64, Contents)>,
    access: Mutex<Access>,
    unselected_line: AtomicBool,
    unkept: AtomicBool,
}

impl FakePasteboard {
    pub(crate) fn holding(contents: Contents) -> Self {
        Self {
            state: Mutex::new((0, contents)),
            access: Mutex::new(Access::Allowed),
            unselected_line: AtomicBool::new(false),
            unkept: AtomicBool::new(false),
        }
    }

    pub(crate) fn allow(&self, access: Access) {
        *self.access.lock() = access;
    }

    /// Holds something that cannot be put aside from now on.
    pub(crate) fn refuse_to_save(&self) {
        self.unkept.store(true, Ordering::Relaxed);
    }

    pub(crate) fn unselected_line(&self, yes: bool) {
        self.unselected_line.store(yes, Ordering::Relaxed);
    }

    pub(crate) fn copy(&self, contents: Contents) {
        let mut state = self.state.lock();
        state.0 += 1;
        state.1 = contents;
    }
}

impl Pasteboard for FakePasteboard {
    fn change_count(&self) -> Option<u64> {
        Some(self.state.lock().0)
    }

    fn access(&self) -> Access {
        *self.access.lock()
    }

    fn read(&self) -> Result<Contents, Error> {
        Ok(self.state.lock().1.clone())
    }

    fn write(&self, text: &str) -> Result<(), Error> {
        self.copy(Contents::Text(text.to_owned()));
        Ok(())
    }

    fn save(&self) -> Result<Saved, Error> {
        if self.unkept.load(Ordering::Relaxed) {
            return Err(Error("too much".into()));
        }
        let item = match self.read()? {
            Contents::Text(text) => ("text", text.into_bytes()),
            Contents::Concealed => ("concealed", Vec::new()),
            Contents::Other => return Ok(Saved::default()),
        };
        Ok(Saved(vec![vec![(Format::Named(item.0.into()), item.1)]]))
    }

    fn restore(&self, saved: &Saved) -> Result<(), Error> {
        self.copy(match saved.0.first().and_then(|item| item.first()) {
            Some((Format::Named(name), bytes)) if name == "text" => {
                Contents::Text(String::from_utf8(bytes.clone()).unwrap())
            }
            Some(_) => Contents::Concealed,
            None => Contents::Other,
        });
        Ok(())
    }

    fn write_passing(&self, text: &str) -> Result<(), Error> {
        self.write(text)
    }

    fn holds_an_unselected_line(&self) -> bool {
        self.unselected_line.load(Ordering::Relaxed)
    }
}
