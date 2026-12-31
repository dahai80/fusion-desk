// Client-side builders for the fusion-desk-events.v1 contract (see
// fusion-osagent/contracts) plus inbound classification. No private event
// types are invented here: everything maps the contract JSON as-is.

export interface VoiceSession {
    sessionId: string;
    nextSeq(): number;
}

const uuid = (): string =>
    typeof crypto !== "undefined" && "randomUUID" in crypto
        ? crypto.randomUUID()
        : `${Date.now()}-${Math.random().toString(16).slice(2)}`;

const base = (session: VoiceSession) => ({
    schema_version: "1.0",
    event_id: uuid(),
    session_id: session.sessionId,
    seq: session.nextSeq(),
    ts_ms: Date.now(),
});

export const buildHeartbeat = (): string => JSON.stringify({ type: "heartbeat" });

export const buildPreempt = (session: VoiceSession, reason: string): string =>
    JSON.stringify({
        ...base(session),
        type: "control.preempt",
        // Contract enum: control.preempt.source has no remote_ui; remote_stop
        // is the wire name for user-initiated remote stops. (ApprovalDecision
        // keeps source: "remote_ui" — a different field, different enum.)
        source: "remote_stop",
        // osagent rejects new_plan_epoch < 1 (contract floor); 1 lets the
        // epoch gate self-advance past the active epoch on cancel.
        new_plan_epoch: 1,
        cancel_before_seq: 0,
        flush_tts: true,
        clear_overlay: true,
        reason: reason.slice(0, 256),
    });

export const buildApprovalDecision = (
    session: VoiceSession,
    checkpointId: string,
    decision: "approve" | "reject",
): string =>
    JSON.stringify({
        ...base(session),
        type: "user.input",
        utterance_id: uuid(),
        mode: "act",
        modality: "approval_decision",
        is_final: true,
        text: "",
        approval: { checkpoint_id: checkpointId, decision, source: "remote_ui" },
    });

export const buildTextInput = (session: VoiceSession, text: string): string =>
    JSON.stringify({
        ...base(session),
        type: "user.input",
        utterance_id: uuid(),
        mode: "act",
        modality: "text",
        is_final: true,
        text: text.slice(0, 4000),
    });

export type Inbound =
    | { kind: "approval"; event: Record<string, unknown> }
    | { kind: "asr"; event: Record<string, unknown> }
    | { kind: "tts"; event: Record<string, unknown> }
    | { kind: "speechError"; event: Record<string, unknown> }
    | { kind: "other"; event: Record<string, unknown> };

export const classifyInbound = (line: string): Inbound | null => {
    let ev: Record<string, unknown>;
    try {
        ev = JSON.parse(line);
    } catch {
        return null;
    }
    if (typeof ev !== "object" || ev === null) return null;
    if (ev.type === "heartbeat" || ev.kind === "heartbeat") return null;
    if (ev.type === "safety.approval_required") return { kind: "approval", event: ev };
    if (ev.event === "speech.asr") return { kind: "asr", event: ev };
    if (ev.event === "speech.tts") return { kind: "tts", event: ev };
    if (ev.event === "speech.session.error") return { kind: "speechError", event: ev };
    return { kind: "other", event: ev };
};

// fusion-speech /stream/audio control contract: a session only starts on a
// frame carrying type:"start"; binary PCM before that is dropped with
// "session not started". full_duplex enables barge-in while TTS plays.
export const buildAudioStart = (): string =>
    JSON.stringify({ type: "start", mode: "full_duplex", encoding: "int16", tts_sink: "ws" });

export const buildAudioStop = (): string => JSON.stringify({ type: "stop" });
