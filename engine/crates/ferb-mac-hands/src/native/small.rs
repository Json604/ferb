//! The small tools' Mac parts (T-1361; `crate::small`): the keyboard's media keys as a system-defined event posted to
//! the HID system, the default output device's volume and mute through CoreAudio, the clipboard's access state
//! without making macOS ask, the owner's shortcuts through `/usr/bin/shortcuts`, and Finder's reveal through
//! NSWorkspace. Never called from a test.

use std::ffi::c_void;
use std::io::Read;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use objc2::runtime::{AnyObject, Sel};
use objc2::{msg_send, sel};
use objc2_app_kit::{NSEvent, NSEventModifierFlags, NSEventType, NSPasteboard, NSWorkspace};
use objc2_core_graphics::{CGEvent, CGEventField, CGEventTapLocation};
use objc2_foundation::{NSArray, NSPoint, NSString, NSURL};

use super::events::FERB_EVENT_MARK;
use crate::small::{MediaKey, MediaKeys, Output, Reveal, Shortcuts, Volume};

/// The media keys, posted as the keyboard's own: an `NSEventTypeSystemDefined` event of subtype 8
/// (`NX_SUBTYPE_AUX_CONTROL_BUTTONS`), the key in data1's high half and its down (0xa) or up (0xb) state in the next
/// byte, posted to the HID event tap, so macOS gives it to whatever app plays now as it does a real key press. It names
/// no window or process; the event keeps the cursor's own position, so nothing moves, and nothing takes keyboard focus
/// or changes the front app or Space. Posting to the HID tap needs Accessibility (macOS's "post events" right comes
/// with it), which FERB's daemon holds.
pub struct NativeMediaKeys;

impl MediaKeys for NativeMediaKeys {
    fn press(&self, key: MediaKey) -> Result<(), String> {
        super::drained(|| {
            // where the cursor is now: the posted event carries it, so the cursor stays put
            let here = CGEvent::new(None).map(|e| CGEvent::location(Some(&e)));
            for down in [true, false] {
                let state: isize = if down { 0xa } else { 0xb };
                let data1 = ((key.nx() as isize) << 16) | (state << 8);
                let ev = NSEvent::otherEventWithType_location_modifierFlags_timestamp_windowNumber_context_subtype_data1_data2(
                    NSEventType::SystemDefined,
                    NSPoint::new(0.0, 0.0),
                    NSEventModifierFlags((state as usize) << 8),
                    0.0,
                    0,
                    None,
                    8,
                    data1,
                    -1,
                )
                .ok_or("macOS didn't make the key's event")?;
                let cg = ev.CGEvent().ok_or("macOS didn't make the key's event")?;
                if let Some(at) = here {
                    CGEvent::set_location(Some(&cg), at);
                }
                // GATE-618: FERB's own event, told from the owner's by its mark
                crate::input::note_posted();
                CGEvent::set_integer_value_field(
                    Some(&cg),
                    CGEventField::EventSourceUserData,
                    FERB_EVENT_MARK,
                );
                CGEvent::post(CGEventTapLocation::HIDEventTap, Some(&cg));
            }
            Ok(())
        })
    }
}

#[repr(C)]
struct PropertyAddress {
    selector: u32,
    scope: u32,
    element: u32,
}

#[link(name = "CoreAudio", kind = "framework")]
extern "C" {
    fn AudioObjectHasProperty(object: u32, address: *const PropertyAddress) -> u8;
    fn AudioObjectIsPropertySettable(
        object: u32,
        address: *const PropertyAddress,
        settable: *mut u8,
    ) -> i32;
    fn AudioObjectGetPropertyData(
        object: u32,
        address: *const PropertyAddress,
        qualifier_size: u32,
        qualifier: *const c_void,
        size: *mut u32,
        data: *mut c_void,
    ) -> i32;
    fn AudioObjectSetPropertyData(
        object: u32,
        address: *const PropertyAddress,
        qualifier_size: u32,
        qualifier: *const c_void,
        size: u32,
        data: *const c_void,
    ) -> i32;
}

fn fourcc(s: &[u8; 4]) -> u32 {
    u32::from_be_bytes(*s)
}

const SYSTEM: u32 = 1; // kAudioObjectSystemObject
/// kAudioHardwareServiceDeviceProperty_VirtualMainVolume: the device's main volume, or its stereo pair's, kept in
/// balance (the volume the menu bar's slider moves).
const MAIN_VOLUME: &[u8; 4] = b"vmvc";
/// kAudioDevicePropertyVolumeScalar, per channel.
const CHANNEL_VOLUME: &[u8; 4] = b"volm";
/// kAudioDevicePropertyMute.
const MUTE: &[u8; 4] = b"mute";

fn out(selector: &[u8; 4], element: u32) -> PropertyAddress {
    PropertyAddress {
        selector: fourcc(selector),
        scope: fourcc(b"outp"),
        element,
    }
}

fn has(device: u32, a: &PropertyAddress) -> bool {
    // SAFETY: a valid property address for the call's duration.
    unsafe { AudioObjectHasProperty(device, a) != 0 }
}

fn settable(device: u32, a: &PropertyAddress) -> bool {
    let mut s: u8 = 0;
    // SAFETY: a valid address and a Boolean out-parameter.
    let rc = unsafe { AudioObjectIsPropertySettable(device, a, &mut s) };
    rc == 0 && s != 0
}

fn get<T: Copy + Default>(object: u32, a: &PropertyAddress) -> Option<T> {
    let mut value = T::default();
    let mut size = std::mem::size_of::<T>() as u32;
    // SAFETY: a T-sized buffer for a property of that size (each caller names the property's type).
    let rc = unsafe {
        AudioObjectGetPropertyData(
            object,
            a,
            0,
            std::ptr::null(),
            &mut size,
            (&mut value as *mut T).cast(),
        )
    };
    (rc == 0 && size as usize == std::mem::size_of::<T>()).then_some(value)
}

fn set<T: Copy>(object: u32, a: &PropertyAddress, value: T) -> Result<(), String> {
    // SAFETY: a T-sized value for a property of that size.
    let rc = unsafe {
        AudioObjectSetPropertyData(
            object,
            a,
            0,
            std::ptr::null(),
            std::mem::size_of::<T>() as u32,
            (&value as *const T).cast(),
        )
    };
    if rc == 0 {
        Ok(())
    } else {
        Err(format!("CoreAudio answered {rc}"))
    }
}

fn device() -> Result<u32, String> {
    let a = PropertyAddress {
        selector: fourcc(b"dOut"),
        scope: fourcc(b"glob"),
        element: 0,
    };
    get::<u32>(SYSTEM, &a)
        .filter(|d| *d != 0)
        .ok_or_else(|| "there is no sound output".to_string())
}

fn device_name(device: u32) -> Option<String> {
    let a = PropertyAddress {
        selector: fourcc(b"lnam"),
        scope: fourcc(b"glob"),
        element: 0,
    };
    let mut name: *const c_void = std::ptr::null();
    let mut size = std::mem::size_of::<*const c_void>() as u32;
    // SAFETY: kAudioObjectPropertyName gives a Create-rule CFString into a pointer-sized buffer.
    let rc = unsafe {
        AudioObjectGetPropertyData(
            device,
            &a,
            0,
            std::ptr::null(),
            &mut size,
            (&mut name as *mut *const c_void).cast(),
        )
    };
    if rc != 0 || name.is_null() {
        return None;
    }
    // SAFETY: a CFString we own (Create rule); NSString is toll-free bridged with it and takes the reference.
    let s: Option<objc2::rc::Retained<NSString>> =
        unsafe { objc2::rc::Retained::from_raw(name as *mut NSString) };
    s.map(|s| s.to_string())
}

/// The channels a device without a main control has: its first two (the stereo pair most devices have).
const CHANNELS: [u32; 2] = [1, 2];

/// The default output device through CoreAudio (no Apple Event, so no Automation question).
pub struct CoreAudioVolume;

impl Volume for CoreAudioVolume {
    fn read(&self) -> Result<Output, String> {
        let d = device()?;
        let level = if has(d, &out(MAIN_VOLUME, 0)) {
            get::<f32>(d, &out(MAIN_VOLUME, 0)).map(f64::from)
        } else {
            let each: Vec<f64> = CHANNELS
                .iter()
                .filter(|c| has(d, &out(CHANNEL_VOLUME, **c)))
                .filter_map(|c| get::<f32>(d, &out(CHANNEL_VOLUME, *c)).map(f64::from))
                .collect();
            (!each.is_empty()).then(|| each.iter().sum::<f64>() / each.len() as f64)
        };
        let muted = if has(d, &out(MUTE, 0)) {
            get::<u32>(d, &out(MUTE, 0)).map(|m| m != 0)
        } else {
            let each: Vec<bool> = CHANNELS
                .iter()
                .filter(|c| has(d, &out(MUTE, **c)))
                .filter_map(|c| get::<u32>(d, &out(MUTE, *c)).map(|m| m != 0))
                .collect();
            (!each.is_empty()).then(|| each.iter().all(|m| *m))
        };
        Ok(Output {
            device: device_name(d),
            level,
            muted,
        })
    }

    fn set_level(&self, level: f64) -> Result<(), String> {
        let d = device()?;
        let v = level.clamp(0.0, 1.0) as f32;
        let main = out(MAIN_VOLUME, 0);
        if has(d, &main) && settable(d, &main) {
            return set(d, &main, v);
        }
        let channels: Vec<u32> = CHANNELS
            .iter()
            .copied()
            .filter(|c| has(d, &out(CHANNEL_VOLUME, *c)) && settable(d, &out(CHANNEL_VOLUME, *c)))
            .collect();
        if channels.is_empty() {
            return Err("this output's volume can't be set".into());
        }
        for c in channels {
            set(d, &out(CHANNEL_VOLUME, c), v)?;
        }
        Ok(())
    }

    fn set_muted(&self, muted: bool) -> Result<(), String> {
        let d = device()?;
        let v: u32 = u32::from(muted);
        let main = out(MUTE, 0);
        if has(d, &main) && settable(d, &main) {
            return set(d, &main, v);
        }
        let channels: Vec<u32> = CHANNELS
            .iter()
            .copied()
            .filter(|c| has(d, &out(MUTE, *c)) && settable(d, &out(MUTE, *c)))
            .collect();
        if channels.is_empty() {
            return Err("this output can't be muted".into());
        }
        for c in channels {
            set(d, &out(MUTE, c), v)?;
        }
        Ok(())
    }
}

/// The clipboard's access state (SENSE-404, as ferb-sense's watcher reads it): "unrestricted" before macOS 15.4
/// (no `accessBehavior`), else "default", "ask", "allow" or "deny". Reading it never makes macOS ask.
pub fn clipboard_access() -> String {
    super::drained(|| {
        let b = NSPasteboard::generalPasteboard();
        let obj: &AnyObject = &b;
        let selector: Sel = sel!(accessBehavior);
        // SAFETY: respondsToSelector: is answered by every NSObject.
        let responds: bool = unsafe { msg_send![obj, respondsToSelector: selector] };
        if !responds {
            return "unrestricted".to_string();
        }
        // SAFETY: the selector exists (checked) and returns an NSInteger.
        let v: isize = unsafe { msg_send![obj, accessBehavior] };
        match v {
            0 => "default",
            1 => "ask",
            2 => "allow",
            3 => "deny",
            _ => "unknown",
        }
        .to_string()
    })
}

/// The `shortcuts` program macOS ships.
pub const SHORTCUTS: &str = "/usr/bin/shortcuts";

/// The owner's shortcuts through `/usr/bin/shortcuts`, with fixed arguments and no input; it runs a shortcut in
/// the background (the Shortcuts app isn't opened).
pub struct ShortcutsCli;

fn run_bounded(args: &[&str]) -> Result<String, String> {
    let mut child = Command::new(SHORTCUTS)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("couldn't start {SHORTCUTS}: {e}"))?;
    let until = Instant::now() + Duration::from_secs_f64(crate::small::SHORTCUT_TIMEOUT_S);
    let status = loop {
        match child.try_wait() {
            Ok(Some(s)) => break s,
            Ok(None) if Instant::now() < until => std::thread::sleep(Duration::from_millis(50)),
            Ok(None) => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(format!(
                    "it didn't finish in {} seconds",
                    crate::small::SHORTCUT_TIMEOUT_S
                ));
            }
            Err(e) => return Err(e.to_string()),
        }
    };
    let mut stdout = String::new();
    let mut stderr = String::new();
    if let Some(mut o) = child.stdout.take() {
        let _ = o.read_to_string(&mut stdout);
    }
    if let Some(mut e) = child.stderr.take() {
        let _ = e.read_to_string(&mut stderr);
    }
    if status.success() {
        Ok(stdout)
    } else {
        let why = stderr.trim();
        Err(if why.is_empty() {
            format!("it ended with {status}")
        } else {
            why.chars().take(300).collect()
        })
    }
}

impl Shortcuts for ShortcutsCli {
    fn list(&self) -> Result<Vec<String>, String> {
        Ok(run_bounded(&["list"])?
            .lines()
            .map(|l| l.trim().to_string())
            .filter(|l| !l.is_empty())
            .collect())
    }

    fn run(&self, name: &str) -> Result<(), String> {
        run_bounded(&["run", name]).map(|_| ())
    }
}

/// Finder's reveal: NSWorkspace's `activateFileViewerSelectingURLs:` opens a Finder window on the item's folder with
/// the item selected and brings Finder forward (HAND-728).
pub struct FinderReveal;

impl Reveal for FinderReveal {
    fn reveal(&self, path: &str) -> Result<(), String> {
        super::drained(|| {
            let url = NSURL::fileURLWithPath(&NSString::from_str(path));
            let urls = NSArray::from_retained_slice(&[url]);
            NSWorkspace::sharedWorkspace().activateFileViewerSelectingURLs(&urls);
            Ok(())
        })
    }
}
