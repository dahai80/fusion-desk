import { useCallback, useEffect, useRef } from "react";
import { ConfirmDialog } from "@vendor/components/ConfirmDialog.tsx";
import { HomeView } from "@vendor/components/HomeView.tsx";
import { SessionView } from "@vendor/components/SessionView.tsx";
import { TouchGestures } from "./components/TouchGestures.tsx";
import { KeyBar } from "./components/KeyBar.tsx";
import { MacAppFullscreen } from "./components/MacAppFullscreen.tsx";
import { ResetView } from "./components/ResetView.tsx";
import { AccountPanel } from "./components/AccountPanel.tsx";
import { VoicePanel } from "./components/VoicePanel.tsx";
import { SettingsView } from "@vendor/components/SettingsView.tsx";
import { TitleBar } from "@vendor/components/TitleBar.tsx";
import { WallpaperProvider } from "@vendor/components/Wallpaper.tsx";
import { WebUnsupported, webUnsupported } from "@vendor/components/WebUnsupported.tsx";
import { api } from "@vendor/lib/api.ts";
import { supportedWebDecoders } from "@vendor/lib/codec.ts";
import { setLang, useLang } from "@vendor/lib/i18n.ts";
import { markPlatform } from "@vendor/lib/platform.ts";
import { isDesktop, observeServer, store, useStore } from "@vendor/lib/store.ts";
import type { RemoteSession } from "@vendor/lib/session.ts";
import { watchVisibility } from "@vendor/lib/visibility.ts";

markPlatform();

// fusion-desk focused console: single-host viewing and control. The
// upstream multi-window surfaces (popouts, terminal tabs) and remote
// power/privacy displays are intentionally not part of this build.

export function App() {
    useLang();
    const unsupported = webUnsupported();
    return unsupported ? <WebUnsupported reason={unsupported} /> : <Main />;
}

function Main() {
    const view = useStore((s) => s.view);
    const sessions = useStore((s) => s.sessions);
    const leaving = useRef(false);
    const signOut = useCallback((changed = false) => {
        if (leaving.current) return;
        leaving.current = true;
        window.location.replace(changed ? "/login?changed" : "/login");
    }, []);

    useEffect(() => {
        if (import.meta.env.DEV || api.kind !== "web") return;
        // A revoked or expired socket cannot reconnect. Distinguish that
        // from a network outage before sending the user to the login page.
        const check = () => {
            if (leaving.current) return;
            void fetch("/account").then((r) => {
                if (r.status === 401) signOut();
            }).catch(() => {});
        };
        const restored = (event: PageTransitionEvent) => { if (event.persisted) check(); };
        window.addEventListener("pageshow", restored);
        const stop = api.onServerStatus((s) => {
            if (s.state === "disconnected" && s.reason.kind === "consoleLost") check();
        });
        return () => {
            stop();
            window.removeEventListener("pageshow", restored);
        };
    }, [signOut]);

    useEffect(() => {
        const unVisibility = watchVisibility(document, store.setConsoleHidden, api.frame?.visibilityWindow());
        const unLang = api.onLangChanged(setLang);
        let live = true;
        void Promise.all([
            api.appInfo(),
            api.serverSettings?.get().catch((e) => {
                console.warn("can't load relay servers", e);
                return undefined;
            }),
        ]).then(([info, cfg]) => {
            if (!live) return;
            store.configureServers(info, cfg);
            setLang(info.lang);
        });
        const unServer = observeServer(api);
        void supportedWebDecoders().then(store.setWebDecoders);
        // Web: closing or reloading the tab drops every session; ask first.
        const confirmLeave = (e: BeforeUnloadEvent) => {
            if (!leaving.current && api.kind === "web" && store.get().sessions.length > 0) e.preventDefault();
        };
        window.addEventListener("beforeunload", confirmLeave);
        return () => {
            unVisibility();
            live = false;
            unServer?.();
            unLang();
            window.removeEventListener("beforeunload", confirmLeave);
        };
    }, []);

    // Terminal tabs are not part of the focused console: only remote
    // desktop sessions get a view here.
    const active = sessions.find(
        (s): s is RemoteSession => s.id === view && isDesktop(s),
    );

    return (
        <div className="app">
            <WallpaperProvider visible={!active}>
                <TitleBar />
                <main className="main">
                    {view === "settings" ? (
                        <SettingsView account={import.meta.env.PROD && <AccountPanel onSignedOut={signOut} />} />
                    ) : active ? (
                        <>
                            <TouchGestures key={active.id} s={active}>
                                <SessionView key={active.id} s={active} afterClipboard={<><MacAppFullscreen s={active} /><ResetView s={active} /></>} />
                            </TouchGestures>
                            <KeyBar key={`kb-${active.id}`} s={active} />
                            <VoicePanel key={`voice-${active.id}`} />
                        </>
                    ) : (
                        <HomeView />
                    )}
                </main>
            </WallpaperProvider>
            <ConfirmDialog />
        </div>
    );
}
