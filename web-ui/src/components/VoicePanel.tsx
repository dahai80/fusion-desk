import { useCallback, useEffect, useRef, useState } from "react";
import { ChevronDown, Keyboard, Mic, MicOff, OctagonX, Send, ShieldAlert } from "lucide-react";
import { useLang } from "@vendor/lib/i18n.ts";
import {
    buildApprovalDecision,
    buildHeartbeat,
    buildPreempt,
    buildTextInput,
    classifyInbound,
    type VoiceSession,
} from "../lib/voice-events.ts";
import { chunkFrames, downsampleTo16k, floatTo16 } from "../lib/voice-audio.ts";
import { pttTransition, type PttEvent, type PttState } from "../lib/ptt-touch.ts";

// Browser voice control surface (review-1230 Phase 3): plain WebSockets to
// the desk-web voice endpoints. No vendored session layer, no LLM SDK, no
// private event types — everything is the fusion-desk-events.v1 contract.

const HEARTBEAT_MS = 3000;
const WS_FRAME_BYTES = 4096;
const AUDIO_CHUNK_SAMPLES = 4096;

interface Approval {
    checkpointId: string;
    summary: string;
    risk: string;
    deadline: number;
}

export function VoicePanel() {
    const lang = useLang();
    const t = (en: string, zh: string) => (lang === "zh" ? zh : en);

    const [open, setOpen] = useState(false);
    const [status, setStatus] = useState<"off" | "connecting" | "live" | "error">("off");
    const [transcript, setTranscript] = useState("");
    const [listening, setListening] = useState(false);
    const [approval, setApproval] = useState<Approval | null>(null);
    const [text, setText] = useState("");
    const [textMode, setTextMode] = useState(false);
    const [pressed, setPressed] = useState(false);
    const [error, setError] = useState("");

    const eventsRef = useRef<WebSocket | null>(null);
    const audioRef = useRef<WebSocket | null>(null);
    const sessionRef = useRef<VoiceSession>({
        sessionId: crypto.randomUUID(),
        nextSeq: (() => {
            let n = 0;
            return () => ++n;
        })(),
    });
    const micRef = useRef<{ ctx: AudioContext; stream: MediaStream; node: ScriptProcessorNode } | null>(null);
    const approvalRef = useRef<Approval | null>(null);
    const pttRef = useRef<HTMLButtonElement | null>(null);
    const pttStateRef = useRef<PttState>("idle");
    const [pttState, setPttState] = useState<PttState>("idle");

    // React attaches onTouchStart/onTouchEnd as passive listeners, where
    // preventDefault is a no-op. A native non-passive listener is needed to
    // actually stop the browser's long-press selection/menu takeover while
    // the push-to-talk ball is held.
    useEffect(() => {
        const el = pttRef.current;
        if (!el) return;
        const block = (e: Event) => e.preventDefault();
        el.addEventListener("touchstart", block, { passive: false });
        el.addEventListener("touchend", block, { passive: false });
        el.addEventListener("touchcancel", block, { passive: false });
        return () => {
            el.removeEventListener("touchstart", block);
            el.removeEventListener("touchend", block);
            el.removeEventListener("touchcancel", block);
        };
    }, []);

    const sendEvent = useCallback((line: string) => {
        const ws = eventsRef.current;
        if (ws && ws.readyState === WebSocket.OPEN) ws.send(line);
    }, []);

    const stopMic = useCallback(() => {
        const mic = micRef.current;
        micRef.current = null;
        setListening(false);
        if (!mic) return;
        mic.node.disconnect();
        mic.stream.getTracks().forEach((tr) => tr.stop());
        void mic.ctx.close();
        const ws = audioRef.current;
        if (ws && ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify({ type: "stop" }));
    }, []);

    const connect = useCallback(() => {
        if (eventsRef.current || audioRef.current) return;
        setStatus("connecting");
        setError("");
        const proto = location.protocol === "https:" ? "wss:" : "ws:";
        const base = `${proto}//${location.host}`;
        const events = new WebSocket(`${base}/ws/voice`, "fusion.voice.v1");
        const audio = new WebSocket(`${base}/ws/voice-audio`, "fusion.voice-audio.v1");
        events.binaryType = "arraybuffer";
        audio.binaryType = "arraybuffer";
        let openCount = 0;
        const maybeLive = () => {
            openCount += 1;
            if (openCount >= 2) setStatus("live");
        };
        events.onopen = maybeLive;
        audio.onopen = maybeLive;
        events.onmessage = (e) => {
            if (typeof e.data !== "string") return;
            const msg = classifyInbound(e.data);
            if (!msg) return;
            if (msg.kind === "approval") {
                const ev = msg.event;
                const next: Approval = {
                    checkpointId: String(ev.checkpoint_id ?? ""),
                    summary: String(ev.summary ?? ""),
                    risk: String(ev.risk_category ?? ""),
                    deadline: Number(ev.expires_at_ms ?? 0),
                };
                approvalRef.current = next;
                setApproval(next);
            } else if (msg.kind === "asr") {
                const ev = msg.event;
                if (ev.text) setTranscript(String(ev.text));
            } else if (msg.kind === "speechError") {
                setError(String(msg.event.error ?? "speech error"));
            }
        };
        const onFail = () => {
            setStatus("error");
            setError(t("Voice lane unavailable.", "语音通道不可用。"));
        };
        events.onerror = onFail;
        audio.onerror = onFail;
        const cleanup = (ws: WebSocket) => {
            ws.onopen = ws.onmessage = ws.onerror = ws.onclose = null;
            ws.close();
        };
        events.onclose = () => {
            eventsRef.current = null;
            setStatus("off");
            stopMic();
        };
        audio.onclose = () => {
            if (audioRef.current) audioRef.current = null;
        };
        eventsRef.current = events;
        audioRef.current = audio;
        return () => {
            cleanup(events);
            cleanup(audio);
            eventsRef.current = null;
            audioRef.current = null;
        };
    }, [stopMic, t]);

    // Watchdog keepalive: while the panel is live, the client must beat or
    // desk-web injects a preempt after 10 s of silence.
    useEffect(() => {
        if (status !== "live") return;
        const timer = setInterval(() => sendEvent(buildHeartbeat()), HEARTBEAT_MS);
        return () => clearInterval(timer);
    }, [status, sendEvent]);

    // Approval countdown: timeout means reject (contract default_on_timeout).
    useEffect(() => {
        if (!approval) return;
        const timer = setInterval(() => {
            const current = approvalRef.current;
            if (!current || Date.now() < current.deadline) return;
            sendEvent(buildApprovalDecision(sessionRef.current, current.checkpointId, "reject"));
            approvalRef.current = null;
            setApproval(null);
            clearInterval(timer);
        }, 250);
        return () => clearInterval(timer);
    }, [approval, sendEvent]);

    const decide = (decision: "approve" | "reject") => {
        const current = approvalRef.current;
        if (!current) return;
        sendEvent(buildApprovalDecision(sessionRef.current, current.checkpointId, decision));
        approvalRef.current = null;
        setApproval(null);
    };

    const panic = () => {
        sendEvent(buildPreempt(sessionRef.current, "user pressed the panic button"));
        setTranscript("");
    };

    const startMic = async () => {
        try {
            const stream = await navigator.mediaDevices.getUserMedia({
                audio: { channelCount: 1, echoCancellation: true, noiseSuppression: true },
            });
            const ctx = new AudioContext({ sampleRate: 16000 });
            const src = ctx.createMediaStreamSource(stream);
            const node = ctx.createScriptProcessor(AUDIO_CHUNK_SAMPLES, 1, 1);
            node.onaudioprocess = (e) => {
                const ws = audioRef.current;
                if (!ws || ws.readyState !== WebSocket.OPEN) return;
                const pcm = downsampleTo16k(e.inputBuffer.getChannelData(0), ctx.sampleRate);
                const bytes = new Uint8Array(floatTo16(pcm).buffer);
                for (const frame of chunkFrames(bytes, WS_FRAME_BYTES)) {
                    ws.send(frame);
                }
            };
            src.connect(node);
            node.connect(ctx.destination);
            micRef.current = { ctx, stream, node };
            setListening(true);
            navigator.vibrate?.(30);
            const ws = audioRef.current;
            if (ws && ws.readyState === WebSocket.OPEN) {
                ws.send(JSON.stringify({ mode: "talk", encoding: "pcm16", tts_sink: "ws" }));
            }
        } catch (err) {
            console.warn("voice capture failed", err);
            setError(t("Microphone permission denied.", "麦克风授权被拒绝。"));
        }
    };

    const handlePtt = useCallback(
        (event: PttEvent) => {
            const next = pttTransition(pttStateRef.current, event);
            pttStateRef.current = next.state;
            setPttState(next.state);
            if (next.action === "start") {
                navigator.vibrate?.(30);
                void startMic();
            } else if (next.action === "stop") {
                stopMic();
            }
        },
        [startMic, stopMic],
    );

    const submitText = (e: React.FormEvent) => {
        e.preventDefault();
        const value = text.trim();
        if (!value) return;
        sendEvent(buildTextInput(sessionRef.current, value));
        setText("");
    };

    useEffect(() => () => stopMic(), [stopMic]);

    if (!open) {
        return (
            <button
                type="button"
                onClick={() => {
                    setOpen(true);
                    connect();
                }}
                className="fixed bottom-20 right-4 z-40 flex h-16 w-16 items-center justify-center rounded-full border border-zinc-200/80! bg-white! shadow-md shadow-zinc-900/5 transition hover:bg-zinc-50! dark:border-zinc-700/80! dark:bg-zinc-900! dark:hover:bg-zinc-800!"
                aria-label={t("Open voice control", "打开语音控制")}
            >
                <Mic className="h-7 w-7 text-zinc-600 dark:text-zinc-300" />
            </button>
        );
    }

    return (
        <div className="fixed bottom-20 right-4 z-40 w-80 rounded-2xl border border-zinc-200/80 bg-white p-4 shadow-md shadow-zinc-900/5 dark:border-zinc-700/80 dark:bg-zinc-900">
            <div className="mb-3 flex items-center justify-between">
                <span className="text-sm font-medium text-zinc-800 dark:text-zinc-100">
                    {t("Voice control", "语音控制")}
                </span>
                <div className="flex items-center gap-2">
                    <span
                        className={`text-xs ${
                            status === "live"
                                ? "text-emerald-600 dark:text-emerald-400"
                                : status === "error"
                                  ? "text-red-600 dark:text-red-400"
                                  : "text-zinc-500"
                        }`}
                    >
                        {status}
                    </span>
                    <button
                        type="button"
                        onClick={() => setOpen(false)}
                        className="flex h-7 w-7 items-center justify-center rounded-lg text-zinc-500 transition hover:bg-zinc-100! dark:hover:bg-zinc-800!"
                        aria-label={t("Minimize (stays connected)", "收起（保持连接）")}
                    >
                        <ChevronDown className="h-4 w-4" />
                    </button>
                </div>
            </div>

            {error && <p className="mb-2 text-xs text-red-600 dark:text-red-400">{error}</p>}
            {transcript && (
                <p className="mb-2 rounded-xl bg-zinc-50 p-2 text-xs text-zinc-700 dark:bg-zinc-800 dark:text-zinc-200">
                    {transcript}
                </p>
            )}

            {approval && (
                <div className="mb-3 rounded-xl border border-amber-300/80 bg-amber-50 p-3 dark:border-amber-500/40 dark:bg-amber-950/40">
                    <div className="mb-1 flex items-center gap-1.5 text-xs font-medium text-amber-700 dark:text-amber-300">
                        <ShieldAlert className="h-4 w-4" />
                        {approval.risk || "approval"}
                    </div>
                    <p className="mb-2 text-xs text-zinc-700 dark:text-zinc-200">{approval.summary}</p>
                    <div className="flex gap-2">
                        <button
                            type="button"
                            onClick={() => decide("approve")}
                            className="flex-1 rounded-xl bg-emerald-600! px-2 py-1.5 text-xs font-medium text-white! transition hover:bg-emerald-700!"
                        >
                            {t("Approve", "批准")}
                        </button>
                        <button
                            type="button"
                            onClick={() => decide("reject")}
                            className="flex-1 rounded-xl border border-zinc-300/80! px-2 py-1.5 text-xs font-medium text-zinc-700! transition hover:bg-zinc-100! dark:border-zinc-600! dark:text-zinc-200! dark:hover:bg-zinc-800!"
                        >
                            {t("Reject", "拒绝")}
                        </button>
                    </div>
                </div>
            )}

            <div className="flex items-center justify-center gap-5">
                {textMode ? (
                    <form onSubmit={submitText} className="flex min-w-0 flex-1 items-center gap-2">
                        <input
                            autoFocus
                            value={text}
                            onChange={(e) => setText(e.target.value)}
                            placeholder={t("Type a command", "输入文字指令")}
                            className="min-w-0 flex-1 rounded-xl border border-zinc-200/80 bg-transparent px-3 py-2.5 text-sm text-zinc-800 outline-none focus:border-indigo-400 dark:border-zinc-700 dark:text-zinc-100"
                        />
                        <button
                            type="submit"
                            className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-indigo-600! text-white! transition hover:bg-indigo-700!"
                            aria-label={t("Send", "发送")}
                        >
                            <Send className="h-4 w-4" />
                        </button>
                    </form>
                ) : (
                    <button
                        type="button"
                        ref={pttRef}
                        onPointerDown={(e) => {
                            if (e.pointerType === "touch") return;
                            setPressed(true);
                            navigator.vibrate?.(30);
                            void startMic();
                        }}
                        onPointerUp={(e) => {
                            if (e.pointerType === "touch") return;
                            setPressed(false);
                            stopMic();
                        }}
                        onPointerLeave={() => {
                            if (pressed) {
                                setPressed(false);
                                stopMic();
                            }
                        }}
                        onTouchStart={(e) => {
                            e.preventDefault();
                            handlePtt("press");
                        }}
                        onTouchEnd={() => {
                            handlePtt("release");
                        }}
                        onTouchCancel={() => {
                            handlePtt("cancel");
                        }}
                        style={{ WebkitTouchCallout: "none" }}
                        className={`relative flex h-24 w-24 flex-none touch-none select-none items-center justify-center rounded-full transition ${
                            listening || pressed || pttState !== "idle"
                                ? "scale-90 bg-indigo-600! text-white!"
                                : "bg-indigo-100! text-indigo-700! hover:bg-indigo-200! dark:bg-indigo-500/25! dark:text-indigo-300! dark:hover:bg-indigo-500/40!"
                        }`}
                        aria-label={t("Push to talk", "按住说话")}
                    >
                        {listening && (
                            <span
                                className="absolute inset-0 rounded-full bg-indigo-400 opacity-60 animate-ping"
                                aria-hidden
                            />
                        )}
                        <span className="relative">
                            {listening ? <MicOff className="h-10 w-10" /> : <Mic className="h-10 w-10" />}
                        </span>
                    </button>
                )}
                <button
                    type="button"
                    onClick={panic}
                    className="flex h-14 w-14 flex-none items-center justify-center rounded-full bg-red-600! text-white! transition hover:bg-red-700!"
                    aria-label={t("Panic stop", "紧急停止")}
                >
                    <OctagonX className="h-6 w-6" />
                </button>
            </div>
            {!textMode && (
                <p className="mt-2 text-center text-xs text-zinc-500">
                    {listening
                        ? t("Ready — start speaking", "可以说话了")
                        : pttState === "latched"
                          ? t("Tap the mic to end", "点击麦克风结束")
                          : pressed || pttState === "holding"
                            ? t("Release to send", "松开发送")
                            : t("Hold to talk", "按住说话")}
                </p>
            )}

            <div className="mt-3 flex items-center gap-2">
                <button
                    type="button"
                    onClick={() => {
                        setOpen(false);
                        stopMic();
                        eventsRef.current?.close();
                        audioRef.current?.close();
                    }}
                    className="min-w-0 flex-1 rounded-xl border border-zinc-200/80! py-1.5 text-xs text-zinc-500! transition hover:bg-zinc-50! dark:border-zinc-700! dark:hover:bg-zinc-800!"
                >
                    {t("Close", "关闭")}
                </button>
                <button
                    type="button"
                    onClick={() => {
                        setTextMode((v) => !v);
                        stopMic();
                    }}
                    className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl border border-zinc-200/80! bg-zinc-50! text-zinc-600! transition hover:bg-zinc-100! dark:border-zinc-700! dark:bg-zinc-800! dark:text-zinc-300!"
                    aria-label={textMode ? t("Switch to voice", "切换到语音") : t("Switch to text", "切换到文字")}
                >
                    {textMode ? <Mic className="h-5 w-5" /> : <Keyboard className="h-5 w-5" />}
                </button>
            </div>
        </div>
    );
}
