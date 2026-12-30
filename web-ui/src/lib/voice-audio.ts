// Mic PCM path for the audio lane: float32 capture -> 16 kHz mono -> s16le
// -> bounded WS frames. Pure functions so the math is testable without a
// live AudioContext.

export const floatTo16 = (input: Float32Array): Int16Array => {
    const out = new Int16Array(input.length);
    for (let i = 0; i < input.length; i++) {
        const s = Math.max(-1, Math.min(1, input[i]));
        out[i] = s < 0 ? s * 0x8000 : s * 0x7fff;
    }
    return out;
};

export const downsampleTo16k = (input: Float32Array, sampleRate: number): Float32Array => {
    if (sampleRate === 16000) return input;
    const factor = sampleRate / 16000;
    if (!Number.isInteger(factor) || factor < 1) {
        throw new Error(`unsupported capture rate ${sampleRate}`);
    }
    const step = Math.round(factor);
    const out = new Float32Array(Math.floor(input.length / step));
    for (let i = 0; i < out.length; i++) {
        let sum = 0;
        for (let j = 0; j < step; j++) sum += input[i * step + j];
        out[i] = sum / step;
    }
    return out;
};

export const chunkFrames = (bytes: Uint8Array, max: number): Uint8Array[] => {
    const frames: Uint8Array[] = [];
    for (let off = 0; off < bytes.length; off += max) {
        frames.push(bytes.subarray(off, Math.min(off + max, bytes.length)));
    }
    return frames;
};
