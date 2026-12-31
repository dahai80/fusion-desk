// Push-to-talk touch state machine. Mobile browsers (Huawei in particular)
// fire pointercancel 0.6s into a long-press (unpreventable at page level) and
// then swallow the pointerup entirely — no event ever marks the finger lift.
// Cancel therefore keeps the capture running; the panel's silence watchdog
// ends the hold once the mic has been quiet long enough to mean "released".
export type PttState = "idle" | "holding";
export type PttEvent = "press" | "release" | "cancel";
export type PttAction = "start" | "stop" | null;

export function pttTransition(state: PttState, event: PttEvent): { state: PttState; action: PttAction } {
    if (state === "idle" && event === "press") return { state: "holding", action: "start" };
    if (state === "holding" && event === "release") return { state: "idle", action: "stop" };
    return { state, action: null };
}
