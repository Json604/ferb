//! HAND-733 (background first): the background route a mac.act that asks for the foreground could take instead,
//! read from the target's own structure: a key a unique enabled menu item exposes as its key equivalent, an element
//! that lists the press action, or a route that is Accessibility already. Facts only (roles, listed actions, menu
//! key equivalents), never what the step is for; the same for every app.

use ferb_core::types::{ComputerAction, ComputerActionKind as K};

use super::{default_mechanism, kind_str, normalized, MacDriver};
use crate::keys;

/// What to change in the call, and why, for [`MacDriver::background_route`].
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BackgroundRoute {
    /// The action to use (`press` for a click on a pressable element), the mechanism (always `ax`).
    pub action: &'static str,
    pub mechanism: &'static str,
    pub detail: String,
}

impl MacDriver {
    /// Blocking. For a mac.act asking for the foreground (mechanism foreground, or allow_foreground) in an app that
    /// isn't a web browser (a browser's pages have their own route, HAND-582), the background route the same target
    /// offers; None when it offers none, so the call goes on to the owner's question as before.
    pub fn background_route(&self, app: &str, action: &ComputerAction) -> Option<BackgroundRoute> {
        let action = normalized(action);
        let mechanism = default_mechanism(&action);
        if mechanism != "foreground" && !action.allow_foreground {
            return None;
        }
        let a = self.app(app).ok()?;
        if self.browser_now(&a.bundle_id) {
            return None;
        }
        let element = action.element.as_deref().filter(|e| !e.is_empty());
        let node = match element {
            Some(e) => Some(self.node(&a.bundle_id, e).ok()?),
            None => None,
        };
        let route = |action: &'static str, detail: String| {
            Some(BackgroundRoute {
                action,
                mechanism: "ax",
                detail,
            })
        };
        match action.kind {
            // the route asked is Accessibility already: allow_foreground only adds the owner's question
            K::Press | K::Click | K::SetValue | K::Edit | K::Focus | K::Select | K::Cancel
            | K::Menu | K::Perform
                if mechanism != "foreground" =>
            {
                route(
                    kind_str(action.kind),
                    format!(
                        "this can be done in the background: {} with mechanism {mechanism} works through \
                         Accessibility without the screen, so leave out allow_foreground",
                        kind_str(action.kind)
                    ),
                )
                .map(|r| BackgroundRoute {
                    mechanism: if mechanism == "ax_value" {
                        "ax_value"
                    } else {
                        "ax"
                    },
                    ..r
                })
            }
            K::Key if mechanism == "foreground" => {
                let combo = action.text.as_deref().filter(|t| !t.trim().is_empty())?;
                let parts = keys::normalize(combo);
                let (key, mods) = parts.split_last()?;
                let (_, path, enabled) = self.ax.menu_item_for_shortcut(a.pid, key, mods)?;
                if !enabled {
                    return None;
                }
                route(
                    "key",
                    format!(
                        "this can be done in the background: {combo} is the key of the menu item {path}, which FERB \
                         presses through Accessibility: use action key with mechanism ax"
                    ),
                )
            }
            K::Press | K::Click if mechanism == "foreground" => {
                let (e, n) = (element?, node?);
                if !n.enabled || !n.actions.iter().any(|x| x == "press") {
                    return None;
                }
                route(
                    "press",
                    format!(
                        "this can be done in the background: element {e} lists the press action: use action press \
                         with mechanism ax"
                    ),
                )
            }
            _ => None,
        }
    }
}
