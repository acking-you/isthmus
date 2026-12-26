//! Reading a text's language on this computer, and choosing which way it is
//! translated.
//!
//! The scripts decide first: kana is Japanese, hangul Korean, Han
//! characters Chinese. A text in both Chinese and English (a sentence full
//! of product names) counts as Chinese once Han characters are three tenths
//! of its Han characters and Latin words together, since one Latin word
//! says about as much as one or two characters. Latin text is told apart by
//! its commonest short words, and is English when nothing says otherwise.
//! This picks a direction, not a label for a library catalogue, so a wrong
//! guess between two European languages costs nothing: both go to the same
//! target.
//!
//! This crate decides which language a text is in and which language it
//! becomes. It reads nothing but the text it is given: no file, no network
//! and no system call. Which target the user keeps is the settings' to
//! remember, and asking a service for the translation is the request's.

use serde::{Deserialize, Serialize};

/// A language the translator can name. The ones in [`Language::TARGETS`]
/// can be translated into; the rest are only recognized.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Language {
    Zh,
    En,
    Ja,
    Ko,
    Fr,
    De,
    Es,
    It,
    Pt,
    Ru,
    Uk,
    Ar,
    He,
    El,
    Th,
    Hi,
    /// None of the above, or nothing with letters in it.
    #[serde(other)]
    Unknown,
}

impl Language {
    /// The languages offered as a target.
    pub const TARGETS: [Language; 6] = [
        Language::Zh,
        Language::En,
        Language::Ja,
        Language::Ko,
        Language::Fr,
        Language::De,
    ];

    /// Whether a text can be translated into it.
    pub fn is_target(self) -> bool {
        Self::TARGETS.contains(&self)
    }

    /// Its English name, as the request's instructions use it.
    pub const fn english_name(self) -> &'static str {
        match self {
            Language::Zh => "Simplified Chinese",
            Language::En => "English",
            Language::Ja => "Japanese",
            Language::Ko => "Korean",
            Language::Fr => "French",
            Language::De => "German",
            Language::Es => "Spanish",
            Language::It => "Italian",
            Language::Pt => "Portuguese",
            Language::Ru => "Russian",
            Language::Uk => "Ukrainian",
            Language::Ar => "Arabic",
            Language::He => "Hebrew",
            Language::El => "Greek",
            Language::Th => "Thai",
            Language::Hi => "Hindi",
            Language::Unknown => "an unknown language",
        }
    }
}

/// What a text was read as.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Detected {
    pub language: Language,
    /// Another language takes up a noticeable part of it, so the popup says
    /// "mostly Chinese" rather than "Chinese".
    pub mixed: bool,
}

/// Which way a text goes, and why.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Direction {
    pub source: Detected,
    pub target: Language,
    /// The automatic rule chose the target, rather than the user.
    pub automatic: bool,
}

/// The share, in tenths, from which Chinese or Japanese is a mixed text's
/// main language.
const MAIN_SHARE_TENTHS: usize = 3;

/// Reads `text`'s main language.
pub fn detect(text: &str) -> Detected {
    let counts = Counts::of(text);
    let cjk = counts.han + counts.kana + counts.hangul;
    let words = counts.latin_words + counts.other_words();
    let total = cjk + words;
    if cjk * 10 >= total * MAIN_SHARE_TENTHS && cjk > 0 {
        let language = if counts.hangul > counts.han + counts.kana {
            Language::Ko
        } else if counts.kana * 10 >= cjk {
            // Japanese writes about half of a sentence in kana. A lone の in
            // a Chinese shop's name stays under a tenth of anything longer.
            Language::Ja
        } else if counts.han >= counts.hangul {
            Language::Zh
        } else {
            Language::Ko
        };
        // One foreign name does not make a text mixed.
        let mixed = words >= 2 && words * 10 >= total * 2;
        return Detected { language, mixed };
    }
    let mixed = cjk >= 2;
    let (script, language) = counts.main_alphabet();
    if script > counts.latin_words {
        return Detected { language, mixed };
    }
    let language = if counts.latin_words == 0 {
        Language::Unknown
    } else {
        latin(text)
    };
    Detected { language, mixed }
}

/// Which way `text` goes. `once` is the target the user picked for this
/// text alone, `kept` the one they chose to keep, and `other` where a text
/// in neither Chinese nor English goes.
///
/// A kept language gives way when the text is already in it: keeping
/// Japanese must not send a Japanese text to Japanese. A pick for this text
/// alone is always honoured.
pub fn direction(
    text: &str,
    once: Option<Language>,
    kept: Option<Language>,
    other: Language,
) -> Direction {
    let source = detect(text);
    let chosen = once
        .or_else(|| kept.filter(|&kept| kept != source.language))
        .filter(|language| language.is_target());
    Direction {
        source,
        target: chosen.unwrap_or_else(|| automatic(source.language, other)),
        automatic: chosen.is_none(),
    }
}

/// Chinese to English, English to Chinese, anything else to `other`.
fn automatic(source: Language, other: Language) -> Language {
    match source {
        Language::Zh => Language::En,
        Language::En => Language::Zh,
        _ if other.is_target() && other != source => other,
        _ => Language::Zh,
    }
}

/// How much of each script a text holds: characters for the scripts written
/// without spaces, words for the alphabets.
#[derive(Debug, Default)]
struct Counts {
    han: usize,
    kana: usize,
    hangul: usize,
    latin_words: usize,
    cyrillic_words: usize,
    /// Letters only Ukrainian has.
    ukrainian: usize,
    arabic_words: usize,
    hebrew_words: usize,
    greek_words: usize,
    /// Thai has no spaces, so its characters are counted, four to a word.
    thai_chars: usize,
    hindi_words: usize,
}

/// The scripts [`Counts`] tells apart.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Script {
    Han,
    Kana,
    Hangul,
    Latin,
    Cyrillic,
    Arabic,
    Hebrew,
    Greek,
    Thai,
    Hindi,
    /// Digits, punctuation, spaces, emoji.
    None,
}

fn script(c: char) -> Script {
    match u32::from(c) {
        0x3040..=0x30FA | 0x30FC..=0x30FF | 0x31F0..=0x31FF | 0xFF66..=0xFF9D => Script::Kana,
        0x3400..=0x4DBF | 0x4E00..=0x9FFF | 0xF900..=0xFAFF | 0x2_0000..=0x3_FFFF => Script::Han,
        0x1100..=0x11FF | 0x3130..=0x318F | 0xAC00..=0xD7AF => Script::Hangul,
        0x0370..=0x03FF | 0x1F00..=0x1FFF => Script::Greek,
        0x0400..=0x052F => Script::Cyrillic,
        0x0590..=0x05FF => Script::Hebrew,
        0x0600..=0x06FF | 0x0750..=0x077F => Script::Arabic,
        0x0900..=0x097F => Script::Hindi,
        0x0E00..=0x0E7F => Script::Thai,
        0x00AA | 0x00BA | 0x00C0..=0x024F | 0x1E00..=0x1EFF if c.is_alphabetic() => Script::Latin,
        _ if c.is_ascii_alphabetic() => Script::Latin,
        _ => Script::None,
    }
}

impl Counts {
    fn of(text: &str) -> Self {
        let mut counts = Self::default();
        let mut previous = Script::None;
        for c in text.chars() {
            // An apostrophe or a combining mark stays inside its word.
            if matches!(c, '\'' | '’' | '\u{0300}'..='\u{036F}') && previous != Script::None {
                continue;
            }
            // What joins an address or a program's name joins one word.
            if previous == Script::Latin && (c.is_ascii_digit() || "_-./:@=&?%#".contains(c)) {
                continue;
            }
            let script = script(c);
            let starts_word = script != previous;
            match script {
                Script::Han => counts.han += 1,
                Script::Kana => counts.kana += 1,
                Script::Hangul => counts.hangul += 1,
                Script::Thai => counts.thai_chars += 1,
                Script::Latin if starts_word => counts.latin_words += 1,
                Script::Cyrillic => {
                    counts.cyrillic_words += usize::from(starts_word);
                    counts.ukrainian += usize::from("іїєґІЇЄҐ".contains(c));
                }
                Script::Arabic if starts_word => counts.arabic_words += 1,
                Script::Hebrew if starts_word => counts.hebrew_words += 1,
                Script::Greek if starts_word => counts.greek_words += 1,
                Script::Hindi if starts_word => counts.hindi_words += 1,
                _ => {}
            }
            previous = script;
        }
        counts
    }

    fn thai_words(&self) -> usize {
        self.thai_chars.div_ceil(4)
    }

    fn other_words(&self) -> usize {
        self.cyrillic_words
            + self.arabic_words
            + self.hebrew_words
            + self.greek_words
            + self.hindi_words
            + self.thai_words()
    }

    /// The commonest of the alphabets that name their language, and how
    /// many words it has.
    fn main_alphabet(&self) -> (usize, Language) {
        let cyrillic = if self.ukrainian > 0 {
            Language::Uk
        } else {
            Language::Ru
        };
        [
            (self.cyrillic_words, cyrillic),
            (self.arabic_words, Language::Ar),
            (self.hebrew_words, Language::He),
            (self.greek_words, Language::El),
            (self.hindi_words, Language::Hi),
            (self.thai_words(), Language::Th),
        ]
        .into_iter()
        .max_by_key(|(words, _)| *words)
        .unwrap_or((0, Language::Unknown))
    }
}

/// The languages written in Latin letters, with short words each uses in
/// almost every sentence and letters the others do not have.
const LATIN: [(Language, &[&str], &str); 6] = [
    (
        Language::En,
        &[
            "the", "and", "of", "to", "is", "in", "that", "it", "for", "with", "you", "are",
            "this", "was", "be", "have", "not", "on", "as", "at", "by", "from", "or", "an", "we",
            "will", "can", "your", "has", "but",
        ],
        "",
    ),
    (
        Language::Fr,
        &[
            "le", "la", "les", "des", "et", "est", "une", "un", "dans", "pour", "que", "qui",
            "pas", "vous", "nous", "avec", "sur", "je", "ce", "il", "au", "du", "en", "ne", "plus",
            "sont", "cette",
        ],
        "çèùêœîûë",
    ),
    (
        Language::De,
        &[
            "der", "die", "das", "und", "ist", "nicht", "ein", "eine", "zu", "den", "mit", "sich",
            "auf", "für", "von", "im", "dem", "ich", "sie", "es", "wir", "auch", "werden", "wird",
            "oder",
        ],
        "ßäöü",
    ),
    (
        Language::Es,
        &[
            "el", "los", "las", "de", "que", "en", "un", "una", "es", "por", "con", "para", "no",
            "se", "del", "lo", "su", "al", "como", "más", "está", "pero",
        ],
        "ñ¿¡",
    ),
    (
        Language::Pt,
        &[
            "os", "as", "de", "que", "do", "da", "em", "um", "uma", "para", "com", "não", "no",
            "na", "por", "mais", "você", "são", "ao",
        ],
        "ãõ",
    ),
    (
        Language::It,
        &[
            "il", "di", "che", "un", "una", "per", "non", "sono", "con", "del", "della", "le",
            "gli", "è", "si", "più", "questo", "anche", "nel",
        ],
        "",
    ),
];

/// Enough of a text to tell its language; the rest changes nothing.
const LATIN_SAMPLE_WORDS: usize = 400;

/// Which language Latin text is in. English unless another one scores
/// higher, and by more than a stray loanword.
fn latin(text: &str) -> Language {
    let mut scores = [0_usize; LATIN.len()];
    let words = text
        .split(|c: char| !c.is_alphabetic())
        .filter(|word| !word.is_empty());
    for word in words.take(LATIN_SAMPLE_WORDS) {
        let word = word.to_lowercase();
        for (score, (_, common, _)) in scores.iter_mut().zip(LATIN) {
            *score += usize::from(common.contains(&word.as_str()));
        }
    }
    for (score, (_, _, letters)) in scores.iter_mut().zip(LATIN) {
        *score += usize::from(text.chars().any(|c| letters.contains(c)));
    }
    let [english, others @ ..] = scores;
    let best = others.into_iter().max().unwrap_or(0);
    if best < 2 || best <= english {
        return Language::En;
    }
    LATIN
        .into_iter()
        .zip(scores)
        .find(|(_, score)| *score == best)
        .map_or(Language::En, |((language, _, _), _)| language)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(text: &str) -> Language {
        detect(text).language
    }

    /// The scripts and commonest words name the languages the popup shows.
    #[test]
    fn languages_are_told_apart() {
        for (text, language) in [
            ("今天的会议改到下午三点", Language::Zh),
            ("The meeting moved to three this afternoon", Language::En),
            ("Overview", Language::En),
            ("今日の会議は午後三時に変わりました", Language::Ja),
            ("오늘 회의는 오후 세 시로 변경되었습니다", Language::Ko),
            (
                "La réunion est reportée à quinze heures pour les équipes",
                Language::Fr,
            ),
            (
                "Die Besprechung ist auf drei Uhr verschoben und nicht heute",
                Language::De,
            ),
            (
                "La reunión de hoy se cambió para las tres con el equipo",
                Language::Es,
            ),
            ("Совещание перенесено на три часа", Language::Ru),
            (
                "Нараду перенесено на третю годину, її веде Олег",
                Language::Uk,
            ),
            ("تم نقل الاجتماع إلى الساعة الثالثة", Language::Ar),
            ("12:30 — 45%", Language::Unknown),
            ("", Language::Unknown),
        ] {
            assert_eq!(read(text), language, "{text}");
        }
    }

    /// A mixed text goes by its main language: Chinese from three tenths,
    /// however many product names it holds, and one foreign word does not
    /// make a text mixed.
    #[test]
    fn a_mixed_text_goes_by_its_main_language() {
        let mostly_chinese =
            detect("请把 Flutter 的 build 产物发到 staging 环境，然后 review 一下");
        assert_eq!(mostly_chinese.language, Language::Zh);
        assert!(mostly_chinese.mixed);
        let one_name = detect("我们用 Rust 写了这个功能的核心部分");
        assert_eq!((one_name.language, one_name.mixed), (Language::Zh, false));
        let mostly_english =
            detect("Please update the 配置 file before you deploy the new gateway to production");
        assert_eq!(mostly_english.language, Language::En);
        assert!(mostly_english.mixed);
        // Three characters and seven words are three tenths, exactly.
        assert_eq!(read("你好吗 a b c d e f g"), Language::Zh);
        assert_eq!(read("你好吗 a b c d e f g h"), Language::En);
        // An address or a program's name is one word, however long.
        let address = "看看 https://example.com/a/b/c/d-e-f/g_h_i.md 里的 set_up_all_things";
        assert_eq!(read(address), Language::Zh);
        assert_eq!(read("鲜の每日坚果礼盒装大份家庭量贩"), Language::Zh);
    }

    /// The automatic rule: Chinese and English into each other, everything
    /// else where the user sends other languages.
    #[test]
    fn chinese_and_english_go_into_each_other() {
        let auto = |text| direction(text, None, None, Language::Zh);
        assert_eq!(auto("你好").target, Language::En);
        assert_eq!(auto("Hello there").target, Language::Zh);
        assert_eq!(auto("こんにちは").target, Language::Zh);
        assert!(auto("你好").automatic);
        let other = direction("こんにちは", None, None, Language::En);
        assert_eq!(other.target, Language::En);
        // A text already in the language others go to still goes somewhere.
        let same = direction("こんにちは", None, None, Language::Ja);
        assert_eq!(same.target, Language::Zh);
    }

    /// A kept language wins except over a text already in it; a pick for
    /// one text always does; neither can be a language nothing goes into.
    #[test]
    fn a_kept_language_gives_way_to_its_own_text() {
        let kept = |text| direction(text, None, Some(Language::Ja), Language::Zh);
        assert_eq!(kept("你好").target, Language::Ja);
        assert!(!kept("你好").automatic);
        assert_eq!(kept("こんにちは").target, Language::Zh);
        assert!(kept("こんにちは").automatic);
        let once = direction(
            "Hello there",
            Some(Language::En),
            Some(Language::Ja),
            Language::Zh,
        );
        assert_eq!((once.target, once.automatic), (Language::En, false));
        let unknown = direction("你好", None, Some(Language::Unknown), Language::Zh);
        assert_eq!((unknown.target, unknown.automatic), (Language::En, true));
    }
}
