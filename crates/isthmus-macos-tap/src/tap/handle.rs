//! What the tap does with each event: ask the engine, then carry the
//! answer out with the callback's proxy.

use std::ptr::NonNull;

use isthmus_input_engine::drag_scroll::MIDDLE_BUTTON;
use isthmus_input_engine::{
    Action, ButtonEvent, ButtonOutcome, KeyContext, KeyEvent, KeyOutcome, MiddleOutcome,
    MouseContext, ScrollOutcome, Synth, TapSnapshot,
};
use isthmus_input_keys::{Flags, KeyCode};
use objc2_core_graphics::{CGEvent, CGEventTapLocation, CGEventType};
use tracing::warn;

use super::{Answer, Proxy, TapCore};
use crate::actions::Submitted;
use crate::event::{
    Disposition, apply_writes, disposition, is_side_button, key_phase, monotonic_ns, profile_of,
    read_scroll, scroll_writes, sender_of,
};
use crate::synth::{self, field};

impl TapCore {
    /// Decides one event.
    pub(super) fn handle(
        &mut self,
        proxy: Proxy,
        ty: CGEventType,
        event: NonNull<CGEvent>,
    ) -> Answer {
        if ty == CGEventType::TapDisabledByTimeout || ty == CGEventType::TapDisabledByUserInput {
            self.on_disabled(ty);
            return Answer::Pass;
        }
        // SAFETY: the window server passes a valid event that lives for the
        // whole callback.
        let event = unsafe { event.as_ref() };
        if synth::is_tagged(event) {
            return Answer::Pass;
        }
        let snapshot = self.shared.snapshot();
        match ty {
            CGEventType::KeyDown | CGEventType::KeyUp | CGEventType::FlagsChanged => {
                self.on_key(proxy, ty, event, &snapshot)
            }
            CGEventType::ScrollWheel => self.on_scroll(proxy, event, &snapshot),
            CGEventType::OtherMouseDown | CGEventType::OtherMouseUp => {
                self.on_button(proxy, ty, event, &snapshot)
            }
            CGEventType::LeftMouseDown | CGEventType::RightMouseDown => {
                self.keyboard.note_pointer_activity();
                // Another button while the middle one is held ends the drag
                // scroll; the middle release then passes unmatched.
                self.mouse.cancel_drag();
                self.disarm_drag();
                Answer::Pass
            }
            _ => Answer::Pass,
        }
    }

    /// A key, modifier or flags event.
    fn on_key(
        &mut self,
        proxy: Proxy,
        ty: CGEventType,
        event: &CGEvent,
        snapshot: &TapSnapshot,
    ) -> Answer {
        if !snapshot.keyboard {
            self.keyboard_switched_off();
            return Answer::Pass;
        }
        self.keyboard_on = true;
        let keycode = CGEvent::integer_value_field(Some(event), field::KEYCODE);
        let (Some(phase), Ok(keycode)) = (key_phase(ty), KeyCode::try_from(keycode)) else {
            return Answer::Pass;
        };
        let key = KeyEvent {
            phase,
            keycode,
            flags: Flags(CGEvent::flags(Some(event)).0),
            autorepeat: CGEvent::integer_value_field(Some(event), field::KEY_AUTOREPEAT) != 0,
            timestamp_ns: monotonic_ns(),
        };
        let cx = KeyContext {
            app: snapshot.app,
            hid_profile: snapshot.hid_profile,
            groups: &snapshot.groups,
            hotkeys: &snapshot.hotkeys,
            shift_switches_input: snapshot.shift_switches_input,
        };
        let outcome = self.keyboard.handle(&key, &cx);
        let answer = if outcome.is_pass() {
            Answer::Pass
        } else {
            self.apply_key(proxy, ty, event, keycode, outcome)
        };
        self.sync_tick();
        answer
    }

    /// Carries out a key outcome: `before`, the event's fate, `after`, then
    /// the action. With `after` present the event cannot simply be returned
    /// (it would enter after the posted events), so it is posted in its
    /// place, followed by `after`, and the callback returns nothing.
    fn apply_key(
        &mut self,
        proxy: Proxy,
        ty: CGEventType,
        event: &CGEvent,
        keycode: KeyCode,
        outcome: KeyOutcome,
    ) -> Answer {
        let KeyOutcome {
            before,
            fate,
            after,
            action,
        } = outcome;
        let timestamp = CGEvent::timestamp(Some(event));
        self.post_in_callback(proxy, &before, timestamp);
        let answer = match disposition(keycode, fate) {
            Disposition::Original => Answer::Pass,
            Disposition::OriginalWithFlags(flags) => {
                CGEvent::set_flags(Some(event), synth::cg_flags(flags));
                Answer::Pass
            }
            Disposition::Replacement { keycode, flags } => {
                match synth::replacement(self.source.as_deref(), event, ty, keycode, flags) {
                    Some(replacement) => Answer::Replace(replacement),
                    None => {
                        warn!(keycode, "could not create a replacement key event; passing");
                        Answer::Pass
                    }
                }
            }
            Disposition::Nothing => Answer::Drop,
        };
        let answer = if after.is_empty() {
            answer
        } else {
            match answer {
                Answer::Pass => {
                    if let Some(copy) = CGEvent::new_copy(Some(event)) {
                        synth::tag(&copy);
                        proxy.post(&copy);
                    }
                }
                Answer::Replace(replacement) => proxy.post(&replacement),
                Answer::Drop => {}
            }
            self.post_in_callback(proxy, &after, timestamp);
            Answer::Drop
        };
        if let Some(action) = action {
            self.submit(action);
        }
        answer
    }

    /// A wheel event: the mouse engine's answer, applied in place.
    fn on_scroll(&mut self, proxy: Proxy, event: &CGEvent, snapshot: &TapSnapshot) -> Answer {
        self.keyboard.note_pointer_activity();
        if !snapshot.mouse {
            return Answer::Pass;
        }
        let scroll = read_scroll(event);
        let cx = MouseContext {
            profile: profile_of(snapshot, scroll.sender),
            app: snapshot.app,
            hid_profile: snapshot.hid_profile,
            drag_scroll: snapshot.drag_scroll,
        };
        match self.mouse.scroll(&scroll, &cx) {
            ScrollOutcome::Pass => Answer::Pass,
            ScrollOutcome::Rewrite { line, fixed, point } => {
                apply_writes(event, &scroll_writes(line, fixed, point));
                Answer::Pass
            }
            ScrollOutcome::Keys(keys) => {
                self.post_in_callback(proxy, &keys, CGEvent::timestamp(Some(event)));
                Answer::Drop
            }
        }
    }

    /// A button 3-and-up event: the middle button and buttons 4 and 5 go to
    /// the mouse engine.
    fn on_button(
        &mut self,
        proxy: Proxy,
        ty: CGEventType,
        event: &CGEvent,
        snapshot: &TapSnapshot,
    ) -> Answer {
        let down = ty == CGEventType::OtherMouseDown;
        if down {
            self.keyboard.note_pointer_activity();
        }
        if !snapshot.mouse {
            self.mouse.cancel_drag();
            self.disarm_drag();
            return Answer::Pass;
        }
        let button = CGEvent::integer_value_field(Some(event), field::MOUSE_BUTTON_NUMBER);
        if button == MIDDLE_BUTTON {
            return self.on_middle(proxy, down, event, snapshot);
        }
        if !is_side_button(button) {
            return Answer::Pass;
        }
        let pressed = ButtonEvent {
            button,
            down,
            flags: Flags(CGEvent::flags(Some(event)).0),
        };
        let cx = MouseContext {
            profile: profile_of(snapshot, sender_of(event)),
            app: snapshot.app,
            hid_profile: snapshot.hid_profile,
            drag_scroll: snapshot.drag_scroll,
        };
        match self.mouse.button(&pressed, &cx) {
            ButtonOutcome::Pass => Answer::Pass,
            ButtonOutcome::Drop => Answer::Drop,
            ButtonOutcome::Swipe { back } => {
                if !synth::post_navigation_swipe(back) {
                    warn!(back, "could not create a navigation swipe");
                }
                Answer::Drop
            }
        }
    }

    /// A middle-button press or release: held, clicked late, or the end of
    /// a drag scroll.
    fn on_middle(
        &mut self,
        proxy: Proxy,
        down: bool,
        event: &CGEvent,
        snapshot: &TapSnapshot,
    ) -> Answer {
        let point = CGEvent::location(Some(event));
        let cx = MouseContext {
            profile: profile_of(snapshot, sender_of(event)),
            app: snapshot.app,
            hid_profile: snapshot.hid_profile,
            drag_scroll: snapshot.drag_scroll,
        };
        match self
            .mouse
            .middle(down, [point.x, point.y], monotonic_ns(), &cx)
        {
            MiddleOutcome::Pass => Answer::Pass,
            MiddleOutcome::Hold => {
                self.arm_drag();
                Answer::Drop
            }
            MiddleOutcome::Drop => {
                self.disarm_drag();
                Answer::Drop
            }
            MiddleOutcome::Click { at } => {
                self.disarm_drag();
                for click in synth::middle_click(self.source.as_deref(), at) {
                    proxy.post(&click);
                }
                Answer::Drop
            }
        }
    }

    /// The drag scroll's tick: scrolls toward the pointer while the middle
    /// button is held and has moved.
    pub(super) fn on_drag_tick(&mut self) {
        if self.stopped {
            return;
        }
        if !self.mouse.drag_active() || !self.shared.snapshot().mouse {
            self.mouse.cancel_drag();
            self.disarm_drag();
            return;
        }
        let Some(pointer) = synth::pointer_location() else {
            return;
        };
        if let Some(pixels) = self.mouse.drag_tick(pointer, monotonic_ns())
            && !synth::post_pixel_scroll(self.source.as_deref(), pixels)
        {
            warn!("could not create a drag-scroll event");
        }
    }

    /// Posts synthetic keys through the running callback's proxy, stamped
    /// with the triggering event's time.
    fn post_in_callback(&self, proxy: Proxy, synths: &[Synth], timestamp: u64) {
        for &synth in synths {
            match synth::key_event(self.source.as_deref(), synth, Some(timestamp)) {
                Some(event) => proxy.post(&event),
                None => warn!(?synth, "could not create a synthetic key event"),
            }
        }
    }

    /// Posts synthetic keys from outside a callback, at the HID location,
    /// where the tag lets them through this tap.
    pub(super) fn post_outside(&self, synths: &[Synth]) {
        for &synth in synths {
            match synth::key_event(self.source.as_deref(), synth, None) {
                Some(event) => CGEvent::post(CGEventTapLocation::HIDEventTap, Some(&event)),
                None => warn!(?synth, "could not create a synthetic key event"),
            }
        }
    }

    /// Hands an action to the worker without waiting.
    fn submit(&self, action: Action) {
        let Some(actions) = &self.actions else {
            warn!(?action, "no actions worker; dropped");
            return;
        };
        match actions.submit(action) {
            Submitted::Queued => {}
            Submitted::Full => warn!(?action, "the actions queue is full; dropped"),
            Submitted::Closed => warn!(?action, "the actions worker is gone; dropped"),
        }
    }
}
