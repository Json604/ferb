//! The general pasteboard (clipboard.py): mac.clipboard's write (no focus or keyboard input), the read before a
//! paste into a terminal (a concealed or transient item's text is never returned), and the clipboard row's access
//! behavior (never its contents).

use objc2_app_kit::{NSPasteboard, NSPasteboardAccessBehavior, NSPasteboardTypeString};
use objc2_foundation::NSString;

use crate::tools::{Pasteboard, CONCEALED};

pub struct NativePasteboard;

impl Pasteboard for NativePasteboard {
    fn write(&self, text: &str) -> Result<i64, String> {
        objc2::rc::autoreleasepool(|_| {
            let board = NSPasteboard::generalPasteboard();
            board.clearContents();
            // SAFETY: the exported string type.
            let kind = unsafe { NSPasteboardTypeString };
            if !board.setString_forType(&NSString::from_str(text), kind) {
                return Err("the pasteboard did not accept the text".to_string());
            }
            Ok(board.changeCount() as i64)
        })
    }

    fn read(&self) -> (i64, Option<String>, bool) {
        objc2::rc::autoreleasepool(|_| {
            let board = NSPasteboard::generalPasteboard();
            let types: Vec<String> = board
                .types()
                .map(|t| t.to_vec().iter().map(|x| x.to_string()).collect())
                .unwrap_or_default();
            let concealed = types.iter().any(|t| CONCEALED.contains(&t.as_str()));
            // SAFETY: the exported string type.
            let kind = unsafe { NSPasteboardTypeString };
            let text = if concealed {
                None
            } else {
                board.stringForType(kind).map(|s| s.to_string())
            };
            (board.changeCount() as i64, text, concealed)
        })
    }
}

/// HAND-736: the general pasteboard for mac.paste_files: every type of every item kept and put back, files written as
/// file URLs. A private or temporary item (CONCEALED) is never read.
pub struct NativeFileBoard;

impl crate::paste::FileBoard for NativeFileBoard {
    fn save(&self) -> Result<crate::paste::Saved, String> {
        use zeroize::Zeroizing;
        objc2::rc::autoreleasepool(|_| {
            let board = NSPasteboard::generalPasteboard();
            let count = board.changeCount() as i64;
            let types: Vec<String> = board
                .types()
                .map(|t| t.to_vec().iter().map(|x| x.to_string()).collect())
                .unwrap_or_default();
            if types.iter().any(|t| CONCEALED.contains(&t.as_str())) {
                return Ok(crate::paste::Saved {
                    items: vec![],
                    private: true,
                    count,
                });
            }
            let mut items = Vec::new();
            for item in board
                .pasteboardItems()
                .map(|a| a.to_vec())
                .unwrap_or_default()
            {
                let mut kept = Vec::new();
                for kind in item.types().to_vec() {
                    // a type whose data the copying app can't give now is left out (nothing else can give it)
                    if let Some(data) = item.dataForType(&kind) {
                        kept.push((kind.to_string(), Zeroizing::new(data.to_vec())));
                    }
                }
                items.push(kept);
            }
            if board.changeCount() as i64 != count {
                return Err("the clipboard changed while FERB read it".into());
            }
            Ok(crate::paste::Saved {
                items,
                private: false,
                count,
            })
        })
    }

    fn put_files(&self, paths: &[String]) -> Result<i64, String> {
        use objc2::runtime::ProtocolObject;
        use objc2_app_kit::NSPasteboardWriting;
        use objc2_foundation::{NSArray, NSURL};
        objc2::rc::autoreleasepool(|_| {
            let board = NSPasteboard::generalPasteboard();
            let urls: Vec<objc2::rc::Retained<ProtocolObject<dyn NSPasteboardWriting>>> = paths
                .iter()
                .map(|p| {
                    ProtocolObject::from_retained(NSURL::fileURLWithPath(&NSString::from_str(p)))
                })
                .collect();
            board.clearContents();
            if !board.writeObjects(&NSArray::from_retained_slice(&urls)) {
                return Err("the clipboard didn't accept the files".to_string());
            }
            Ok(board.changeCount() as i64)
        })
    }

    fn put_back(&self, saved: &crate::paste::Saved) -> Result<i64, String> {
        use objc2::runtime::ProtocolObject;
        use objc2_app_kit::{NSPasteboardItem, NSPasteboardWriting};
        use objc2_foundation::{NSArray, NSData};
        objc2::rc::autoreleasepool(|_| {
            let board = NSPasteboard::generalPasteboard();
            board.clearContents();
            let items: Vec<objc2::rc::Retained<ProtocolObject<dyn NSPasteboardWriting>>> = saved
                .items
                .iter()
                .filter(|kept| !kept.is_empty())
                .map(|kept| {
                    let item = NSPasteboardItem::new();
                    for (kind, bytes) in kept {
                        item.setData_forType(&NSData::with_bytes(bytes), &NSString::from_str(kind));
                    }
                    ProtocolObject::from_retained(item)
                })
                .collect();
            if !items.is_empty() && !board.writeObjects(&NSArray::from_retained_slice(&items)) {
                return Err("the clipboard didn't take back what it held".to_string());
            }
            Ok(board.changeCount() as i64)
        })
    }

    fn change_count(&self) -> i64 {
        objc2::rc::autoreleasepool(|_| NSPasteboard::generalPasteboard().changeCount() as i64)
    }
}

/// The clipboard setup row's state (permissions.py `clipboard_row`): "default", "ask", "allow", "deny".
pub fn access_behavior() -> &'static str {
    objc2::rc::autoreleasepool(
        |_| match NSPasteboard::generalPasteboard().accessBehavior() {
            NSPasteboardAccessBehavior::Default => "default",
            NSPasteboardAccessBehavior::Ask => "ask",
            NSPasteboardAccessBehavior::AlwaysAllow => "allow",
            _ => "deny",
        },
    )
}
