export const open: (surfaceId: number, width: number, height: number, hevc: boolean) => Object | null;
export const submit: (decoder: Object, bytes: Uint8Array) => boolean;
export const rendered: (decoder: Object) => number;
export const close: (decoder: Object) => void;
