import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";
import { defineConfig, type Plugin } from "vite";
import path from "node:path";

// Product-layer rebrand: the vendored locale files stay byte-pinned in
// vendor/, and this build-time transform rewrites the visible product
// name in the bundle only.
function fusionBrand(): Plugin {
    return {
        name: "fusion-desk-brand",
        transform(code, id) {
            if (!id.includes(path.join("vendor", "airhand", "client", "src"))) return null;
            return code.replace(/Airhand/g, "fusion-desk").replace(/AIRHAND/g, "FUSION_DESK");
        },
    };
}

export default defineConfig({
    plugins: [react(), tailwindcss(), fusionBrand()],
    resolve: {
        alias: {
            "@vendor": path.resolve(import.meta.dirname, "../vendor/airhand/client/src"),
        },
    },
    server: {
        fs: { allow: [path.resolve(import.meta.dirname, "..")] },
    },
});
