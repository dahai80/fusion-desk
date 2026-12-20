// Codec capability surface: what the console shows when the browser or
// the host cannot decode the stream. Uses the vendored priority logic
// (CODEC_PRIORITY: av1, h265, h264) for the choice.

import type { Codec } from "../../../vendor/airhand/client/src/lib/api.ts";
import { bestCodec } from "../../../vendor/airhand/client/src/lib/codec.ts";

export interface CapabilityState {
    ok: boolean;
    codec?: Codec;
    reason?: string;
}

export function capabilityState(
    webDecoders: Codec[],
    hostCodecs: Codec[],
): CapabilityState {
    if (webDecoders.length === 0) {
        return {
            ok: false,
            reason: "no WebCodecs decoder in this browser: update Chrome, or use a browser with H.264/HEVC/AV1 hardware decoding",
        };
    }
    if (hostCodecs.length === 0) {
        return {
            ok: false,
            reason: "the host offers no video codec this browser can decode",
        };
    }
    const codec = bestCodec(webDecoders, hostCodecs);
    if (!codec) {
        return {
            ok: false,
            reason: "the host codecs and this browser's decoders do not overlap",
        };
    }
    return { ok: true, codec };
}
