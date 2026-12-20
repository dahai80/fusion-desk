/// <reference types="vite/client" />

// Asset and worker module shims for the vendored client sources, which
// Vite resolves at build time but TypeScript needs declared.
declare module "*.svg" {
    const src: string;
    export default src;
}
declare module "*.webp" {
    const src: string;
    export default src;
}
declare module "*?worker" {
    const workerConstructor: new () => Worker;
    export default workerConstructor;
}
declare module "*?worker&url" {
    const url: string;
    export default url;
}
declare module "*?url" {
    const url: string;
    export default url;
}

// Vendored worker code casts `self` to DedicatedWorkerGlobalScope; the
// DOM lib in this project does not include the worker scope.
interface DedicatedWorkerGlobalScope {
    readonly name: string;
    postMessage(message: unknown, options?: { transfer?: Transferable[] }): void;
    onmessage: ((event: MessageEvent) => void) | null;
    close(): void;
}
declare function postMessage(message: unknown, options?: { transfer?: Transferable[] }): void;
