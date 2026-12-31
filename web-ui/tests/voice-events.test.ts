import assert from "node:assert/strict";
import { test } from "node:test";

import {
    buildApprovalDecision,
    buildAudioStart,
    buildAudioStop,
    buildHeartbeat,
    buildPreempt,
    buildTextInput,
    classifyInbound,
} from "../src/lib/voice-events.ts";

const SESSION = { sessionId: "sess-1", nextSeq: (() => { let n = 0; return () => ++n; })() };

test("preempt carries every contract-required field", () => {
    const line = buildPreempt(SESSION, "user pressed panic");
    const ev = JSON.parse(line);
    assert.equal(ev.type, "control.preempt");
    // Contract enum: remote_ui is not a valid preempt source; remote_stop is.
    assert.equal(ev.source, "remote_stop");
    assert.equal(ev.schema_version, "1.0");
    for (const key of ["event_id", "session_id", "seq", "ts_ms", "new_plan_epoch", "cancel_before_seq"]) {
        assert.ok(ev[key] !== undefined && ev[key] !== null, `${key} present`);
    }
    assert.ok(ev.event_id.length >= 8);
    // osagent rejects new_plan_epoch < 1; 1 lets the gate self-advance.
    assert.equal(ev.new_plan_epoch, 1);
    assert.equal(ev.clear_overlay, true);
    assert.equal(ev.flush_tts, true);
});

test("approval decision rides user.input with the approval payload", () => {
    const line = buildApprovalDecision(SESSION, "cp-1", "reject");
    const ev = JSON.parse(line);
    assert.equal(ev.type, "user.input");
    assert.equal(ev.modality, "approval_decision");
    assert.equal(ev.approval.checkpoint_id, "cp-1");
    assert.equal(ev.approval.decision, "reject");
    assert.equal(ev.approval.source, "remote_ui");
    assert.ok(ev.utterance_id);
});

test("text command rides user.input with the typed text", () => {
    const line = buildTextInput(SESSION, "open terminal");
    const ev = JSON.parse(line);
    assert.equal(ev.type, "user.input");
    assert.equal(ev.modality, "text");
    assert.equal(ev.text, "open terminal");
    assert.equal(ev.is_final, true);
    assert.ok(ev.mode === "act" || ev.mode === "guide");
});

test("heartbeat is the watchdog marker only", () => {
    assert.equal(JSON.parse(buildHeartbeat()).type, "heartbeat");
});

test("audio start names the fusion-speech ingress contract", () => {
    const ev = JSON.parse(buildAudioStart());
    // fusion-speech /stream/audio requires type:"start" — a frame without
    // "type" is rejected as `unknown control type ''` and every PCM frame
    // after it is dropped with `session not started`.
    assert.equal(ev.type, "start");
    assert.equal(ev.mode, "full_duplex");
    assert.equal(ev.encoding, "int16");
    assert.equal(ev.tts_sink, "ws");
});

test("audio stop is the bare ingress stop frame", () => {
    assert.deepEqual(JSON.parse(buildAudioStop()), { type: "stop" });
});

test("inbound contract events classify without inventing types", () => {
    const approval = classifyInbound(
        JSON.stringify({ type: "safety.approval_required", checkpoint_id: "cp-1", expires_at_ms: 123 }),
    );
    assert.equal(approval?.kind, "approval");
    assert.equal(approval?.event.checkpoint_id, "cp-1");
    assert.equal(classifyInbound(JSON.stringify({ event: "speech.asr", state: "final" }))?.kind, "asr");
    assert.equal(classifyInbound(JSON.stringify({ event: "speech.tts", state: "done" }))?.kind, "tts");
    assert.equal(classifyInbound(JSON.stringify({ event: "speech.session.error", error: "x" }))?.kind, "speechError");
    assert.equal(classifyInbound(buildHeartbeat()), null);
    assert.equal(classifyInbound("not json"), null);
    assert.equal(classifyInbound(JSON.stringify({ type: "os.overlay" }))?.kind, "other");
});
