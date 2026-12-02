//! Who sets a session's size when the Mac and a phone both show it (trap 8): `latest` (Auto Fit: whoever typed or
//! resized last), `phone` (Fit Phone) and `mac` (Mac Width). A port of rshd.rs `apply_resize` and
//! `SetResizePolicy`, as the owner tested them; the clamps are the experiment's.

/// The fit.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Policy {
    /// Auto Fit: the side that types or resizes last.
    #[default]
    Latest,
    /// Fit Phone: the phone's size; the Mac's only while no phone said one.
    Phone,
    /// Mac Width: the Mac's size; a phone's only while the Mac said none.
    Mac,
}

impl Policy {
    pub fn as_str(self) -> &'static str {
        match self {
            Policy::Latest => "latest",
            Policy::Phone => "phone",
            Policy::Mac => "mac",
        }
    }

    /// The wire's name; anything else is Auto Fit (rshd's `_ => true`).
    pub fn parse(s: &str) -> Policy {
        match s {
            "phone" => Policy::Phone,
            "mac" => Policy::Mac,
            _ => Policy::Latest,
        }
    }
}

/// The experiment's clamps (20–400 columns, 8–200 rows): the size the PTY takes for a side's.
pub fn clamp(cols: u16, rows: u16) -> (u16, u16) {
    (cols.clamp(20, 400), rows.clamp(8, 200))
}

/// A session's size and what each side last asked for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Sizes {
    pub cols: u16,
    pub rows: u16,
    pub mac: Option<(u16, u16)>,
    pub phone: Option<(u16, u16)>,
    pub policy: Policy,
}

impl Sizes {
    pub fn new(cols: u16, rows: u16) -> Sizes {
        Sizes {
            cols,
            rows,
            mac: None,
            phone: None,
            policy: Policy::Latest,
        }
    }

    /// `apply_resize`: one side's size (clamped to 20–400 x 8–200) is kept as that side's; the PTY takes it when the
    /// policy allows (or `force`). The new size when the PTY's changes.
    pub fn apply(
        &mut self,
        cols: u16,
        rows: u16,
        from_mac: bool,
        force: bool,
    ) -> Option<(u16, u16)> {
        let (cols, rows) = clamp(cols, rows);
        if from_mac {
            self.mac = Some((cols, rows));
        } else {
            self.phone = Some((cols, rows));
        }
        let allow = force
            || match self.policy {
                Policy::Phone => !from_mac || self.phone.is_none(),
                Policy::Mac => from_mac || self.mac.is_none(),
                Policy::Latest => true,
            };
        if allow && (self.cols != cols || self.rows != rows) {
            self.cols = cols;
            self.rows = rows;
            return Some((cols, rows));
        }
        None
    }

    /// `SetResizePolicy`: the policy, and the size to force now (that side's last), with whose it is.
    pub fn set_policy(&mut self, policy: Policy) -> Option<(u16, u16, bool)> {
        self.policy = policy;
        match policy {
            Policy::Phone => self.phone.map(|(c, r)| (c, r, false)),
            Policy::Mac => self.mac.map(|(c, r)| (c, r, true)),
            Policy::Latest => None,
        }
    }

    /// Typing from one side in Auto Fit gives the PTY that side's size (rshd: input adopts the typing side's size,
    /// without force, so Fit Phone and Mac Width hold).
    pub fn typed(&mut self, from_mac: bool) -> Option<(u16, u16)> {
        let own = if from_mac { self.mac } else { self.phone };
        let (c, r) = own?;
        self.apply(c, r, from_mac, false)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // decision: HAND-730
    #[test]
    fn auto_fit_follows_whoever_resizes_or_types_last() {
        let mut s = Sizes::new(120, 40);
        assert_eq!(
            s.apply(120, 40, true, false),
            None,
            "the Mac's own size: no change"
        );
        assert_eq!(
            s.apply(57, 42, false, false),
            Some((57, 42)),
            "the phone opened it"
        );
        assert_eq!(
            s.typed(true),
            Some((120, 40)),
            "typing on the Mac reflows back"
        );
        assert_eq!(
            s.typed(false),
            Some((57, 42)),
            "typing on the phone fits the phone"
        );
        assert_eq!(s.typed(false), None, "already the phone's");
    }

    // decision: HAND-730
    #[test]
    fn fit_phone_and_mac_width_hold_against_the_other_side() {
        let mut s = Sizes::new(120, 40);
        s.apply(120, 40, true, false);
        s.apply(57, 42, false, false);
        // Mac Width: the Mac's size at once; the phone's resizes and typing no longer reflow it
        assert_eq!(s.set_policy(Policy::Mac), Some((120, 40, true)));
        assert_eq!(s.apply(120, 40, true, true), Some((120, 40)));
        assert_eq!(s.apply(60, 30, false, false), None);
        assert_eq!(s.phone, Some((60, 30)), "the phone's size is still kept");
        assert_eq!(s.typed(false), None);
        assert_eq!(
            s.apply(130, 45, true, false),
            Some((130, 45)),
            "the Mac's own resize"
        );
        // Fit Phone: the phone's last size at once; the Mac's resizes wait
        assert_eq!(s.set_policy(Policy::Phone), Some((60, 30, false)));
        assert_eq!(s.apply(60, 30, false, true), Some((60, 30)));
        assert_eq!(s.apply(140, 50, true, false), None);
        assert_eq!(s.typed(true), None);
        // a forced size goes whatever the policy
        assert_eq!(s.apply(100, 30, true, true), Some((100, 30)));
        // Auto Fit again: nothing forced
        assert_eq!(s.set_policy(Policy::Latest), None);
    }

    // decision: HAND-730
    #[test]
    fn sizes_are_clamped_and_a_side_with_no_size_never_blocks_the_other() {
        let mut s = Sizes::new(80, 24);
        assert_eq!(s.apply(5, 2, false, false), Some((20, 8)));
        assert_eq!(s.apply(1000, 1000, false, false), Some((400, 200)));
        let mut s = Sizes::new(80, 24);
        s.set_policy(Policy::Phone);
        assert_eq!(
            s.apply(100, 30, true, false),
            Some((100, 30)),
            "no phone size yet"
        );
        let mut s = Sizes::new(80, 24);
        s.set_policy(Policy::Mac);
        assert_eq!(
            s.apply(50, 20, false, false),
            Some((50, 20)),
            "no Mac size yet"
        );
        assert_eq!(Policy::parse("phone"), Policy::Phone);
        assert_eq!(Policy::parse("mac"), Policy::Mac);
        assert_eq!(Policy::parse("anything"), Policy::Latest);
    }
}
