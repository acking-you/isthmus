//! What the watcher shares: plain logic over the counter and the text, with
//! no clipboard in sight, so it is tested on values.

use crate::Contents;

/// What the watcher knows between looks: the last counter it saw, and the
/// last text another computer put here, which must not go back.
#[derive(Debug, Default)]
pub struct Decider {
    /// The counter at the last look. `None` makes the next look news.
    pub(crate) seen: Option<u64>,
    received: Option<String>,
    sent: Option<String>,
}

impl Decider {
    /// Starts from the counter as it is, so what was copied before the app
    /// started is not shared.
    pub fn new(count: Option<u64>) -> Self {
        Self {
            seen: count,
            ..Self::default()
        }
    }

    /// Whether the counter moved since the last look; remembers it.
    pub fn moved(&mut self, count: Option<u64>) -> bool {
        if count.is_none() || count == self.seen {
            return false;
        }
        self.seen = count;
        true
    }

    /// What to share of `contents`, read after the counter moved: text that
    /// is neither concealed, nor what another computer just sent, nor what
    /// was shared last.
    pub fn share(&mut self, contents: Contents) -> Option<String> {
        let Contents::Text(text) = contents else {
            return None;
        };
        if text.is_empty()
            || self.received.as_deref() == Some(text.as_str())
            || self.sent.as_deref() == Some(text.as_str())
        {
            return None;
        }
        self.received = None;
        self.sent = Some(text.clone());
        Some(text)
    }

    /// Another computer's text went onto the clipboard, and the counter
    /// read right after it: neither goes back out.
    pub fn received(&mut self, text: &str, count: Option<u64>) {
        self.received = Some(text.to_owned());
        self.sent = None;
        if count.is_some() {
            self.seen = count;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// What was on the clipboard before the app started is not shared;
    /// each new copy is, once.
    #[test]
    fn only_new_copies_are_shared_once_each() {
        let mut decider = Decider::new(Some(7));
        assert!(!decider.moved(Some(7)));
        assert!(decider.moved(Some(8)));
        assert_eq!(decider.share(Contents::Text("a".into())), Some("a".into()));
        assert!(!decider.moved(Some(8)), "the same copy is not news");
        // Copying the same text again (the counter moves) shares nothing.
        assert!(decider.moved(Some(9)));
        assert_eq!(decider.share(Contents::Text("a".into())), None);
        assert!(decider.moved(Some(10)));
        assert_eq!(decider.share(Contents::Text("b".into())), Some("b".into()));
    }

    /// Text another computer sent is not sent back, even if the system
    /// moves the counter again for it; copying something else afterwards
    /// is shared, and so is copying the received text anew after that.
    #[test]
    fn received_text_does_not_echo_back() {
        let mut decider = Decider::new(Some(1));
        decider.received("from the PC", Some(2));
        assert!(!decider.moved(Some(2)));
        assert!(decider.moved(Some(3)));
        assert_eq!(decider.share(Contents::Text("from the PC".into())), None);
        assert!(decider.moved(Some(4)));
        assert_eq!(
            decider.share(Contents::Text("mine".into())),
            Some("mine".into())
        );
        assert!(decider.moved(Some(5)));
        assert_eq!(
            decider.share(Contents::Text("from the PC".into())),
            Some("from the PC".into())
        );
    }

    /// A password manager's copy, an image or nothing at all is not shared.
    #[test]
    fn concealed_and_other_contents_are_not_shared() {
        let mut decider = Decider::new(None);
        assert_eq!(decider.share(Contents::Concealed), None);
        assert_eq!(decider.share(Contents::Other), None);
        assert_eq!(decider.share(Contents::Text(String::new())), None);
    }
}
