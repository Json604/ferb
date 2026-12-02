//! Two terminal modes a session's program sets, read from its output as it passes (in memory, never kept): the
//! alternate screen (`ESC[?1049h`, `?1047h`, `?47h`; a full-screen program, where a phone's swipe is an arrow key)
//! and bracketed paste (`ESC[?2004h`; a paste is wrapped in `ESC[200~ … ESC[201~`, trap 7). The experiment read them
//! with the vt100 crate's parser, which also kept the whole screen; only these two facts are needed, so only the
//! private mode sequences are followed, across chunk boundaries. A full reset (`ESC c`) turns both off.

/// The modes.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Modes {
    pub alternate_screen: bool,
    pub bracketed_paste: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
enum At {
    #[default]
    Ground,
    Esc,
    /// After `ESC [`.
    Csi,
    /// After `ESC [ ?`, collecting the parameters.
    Private,
    /// Inside another control sequence: skipped to its final byte.
    Other,
}

/// The scanner: the modes and where a sequence split across chunks stopped.
#[derive(Clone, Debug, Default)]
pub struct Scanner {
    pub modes: Modes,
    at: At,
    params: Vec<u8>,
}

/// A private mode sequence's parameters are short; longer is not one of these.
const PARAMS_MAX: usize = 64;

impl Scanner {
    /// A scanner that starts from `modes` (what a Mac tab's own scanner read before FERB restarted).
    pub fn with(modes: Modes) -> Scanner {
        Scanner {
            modes,
            ..Scanner::default()
        }
    }

    /// Reads `bytes`; true when a mode changed.
    pub fn feed(&mut self, bytes: &[u8]) -> bool {
        let before = self.modes;
        for &b in bytes {
            self.at = match (self.at, b) {
                (_, 0x1b) => At::Esc,
                (At::Ground, _) => At::Ground,
                (At::Esc, b'[') => At::Csi,
                (At::Esc, b'c') => {
                    self.modes = Modes::default();
                    At::Ground
                }
                (At::Esc, _) => At::Ground,
                (At::Csi, b'?') => {
                    self.params.clear();
                    At::Private
                }
                (At::Csi | At::Other, 0x40..=0x7e) => At::Ground,
                (At::Csi | At::Other, _) => At::Other,
                (At::Private, b'0'..=b'9' | b';') if self.params.len() < PARAMS_MAX => {
                    self.params.push(b);
                    At::Private
                }
                (At::Private, b'h' | b'l') => {
                    self.set(b == b'h');
                    At::Ground
                }
                (At::Private, 0x40..=0x7e) => At::Ground,
                (At::Private, _) => At::Other,
            };
        }
        self.modes != before
    }

    fn set(&mut self, on: bool) {
        for p in self.params.split(|b| *b == b';') {
            match p {
                b"1049" | b"1047" | b"47" => self.modes.alternate_screen = on,
                b"2004" => self.modes.bracketed_paste = on,
                _ => {}
            }
        }
        self.params.clear();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // decision: HAND-730
    #[test]
    fn the_two_modes_follow_their_sequences_even_split_between_chunks() {
        let mut s = Scanner::default();
        assert!(s.feed(b"hello \x1b[?2004h"));
        assert!(s.modes.bracketed_paste && !s.modes.alternate_screen);
        assert!(!s.feed(b"\x1b[31mred\x1b[0m"), "colors change no mode");
        // ?1049h split three ways, between other text
        assert!(!s.feed(b"text\x1b["));
        assert!(!s.feed(b"?10"));
        assert!(s.feed(b"49hscreen"));
        assert!(s.modes.alternate_screen);
        // several at once
        assert!(s.feed(b"\x1b[?1049;2004l"));
        assert_eq!(s.modes, Modes::default());
        s.feed(b"\x1b[?47h\x1b[?2004h");
        assert!(s.modes.alternate_screen && s.modes.bracketed_paste);
        // a full reset
        assert!(s.feed(b"\x1bc"));
        assert_eq!(s.modes, Modes::default());
        // others are left alone, and an escape inside a sequence starts over
        assert!(!s.feed(b"\x1b[?25l\x1b[?1\x1b[2J\x1b[?1000h"));
        assert_eq!(s.modes, Modes::default());
        // UTF-8 text with bytes that look like C1 controls changes nothing
        assert!(!s.feed("╭─╮ ⠋ ⏵⏵".as_bytes()));
    }
}
