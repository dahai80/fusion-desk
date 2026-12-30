// Push-to-talk touch state machine. Mobile browsers (Huawei in particular)
// steal a long-press gesture and fire touchcancel after a couple of seconds;
// treating that as a release killed the mic mid-hold. Cancel now latches:
// the capture keeps running and a tap on the ball ends it.
export type PttState = "idle" | "holding" | "latched";
export type PttEvent = "press" | "release" | "cancel";
export type PttAction = "start" | "stop" | null;

export function pttTransition(state: PttState, event: PttEvent): { state: PttState; action: PttAction } {
    if (state === "idle" && event === "press") return { state: "holding", action: "start" };
    if (state === "holding" && event === "release") return { state: "idle", action: "stop" };
    if (state === "holding" && event === "cancel") return { state: "latched", action: null };
    if (state === "latched" && event === "press") return { state: "idle", action: "stop" };
    return { state, action: null };
}
