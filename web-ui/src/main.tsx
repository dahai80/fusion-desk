import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
// Apply the theme first so the first frame already matches light/dark.
import "@vendor/lib/theme.ts";
import { App } from "./App";
import { store } from "@vendor/lib/store.ts";
import "@vendor/styles.css";
import "@vendor/glass.css";
import "@vendor/home.css";
import "./global.css";

if (import.meta.env.DEV) Object.assign(window, { __fusionDesk: { store } });

createRoot(document.getElementById("root")!).render(
    <StrictMode>
        <App />
    </StrictMode>,
);
