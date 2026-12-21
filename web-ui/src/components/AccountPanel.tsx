import { useEffect, useState, type FormEvent } from "react";
import { useLang } from "@vendor/lib/i18n.ts";
import "./account.css";

export function AccountPanel({ onSignedOut }: { onSignedOut: (changed?: boolean) => void }) {
    const lang = useLang();
    const t = (en: string, zh: string) => lang === "zh" ? zh : en;
    const [username, setUsername] = useState("");
    const [editing, setEditing] = useState(false);
    const [busy, setBusy] = useState(false);
    const [error, setError] = useState("");
    const networkError = t("Could not reach the console. Try again.", "无法连接网页控制台，请重试。");

    useEffect(() => {
        const controller = new AbortController();
        void fetch("/account", { signal: controller.signal }).then(async (res) => {
            if (res.status === 401) return onSignedOut();
            if (!res.ok) throw new Error();
            setUsername((await res.json()).username);
        }).catch(() => {
            if (!controller.signal.aborted) setError(networkError);
        });
        return () => controller.abort();
    }, [networkError, onSignedOut]);

    const logout = async () => {
        setBusy(true);
        setError("");
        try {
            const res = await fetch("/logout", { method: "POST" });
            if (res.ok || res.status === 401) return onSignedOut();
            setError(t("Could not sign out. Try again.", "退出失败，请重试。"));
        } catch {
            setError(networkError);
        }
        setBusy(false);
    };

    const change = async (event: FormEvent<HTMLFormElement>) => {
        event.preventDefault();
        if (busy) return;
        const form = new FormData(event.currentTarget);
        const current = String(form.get("current"));
        const next = String(form.get("next"));
        if (next !== form.get("confirm")) {
            return setError(t("New passwords do not match.", "两次输入的新密码不一致。"));
        }
        const invalid = t("Use 15–128 characters and choose a different password.", "新密码需为 15 至 128 个字符，且与当前密码不同。");
        if (next === current || !next.trim() || [...next].length < 15 || [...next].length > 128) {
            return setError(invalid);
        }
        setBusy(true);
        setError("");
        try {
            const res = await fetch("/account/password", {
                method: "POST",
                headers: { "Content-Type": "application/json" },
                body: JSON.stringify({ current, next }),
            });
            if (res.status === 204) return onSignedOut(true);
            if (res.status === 401) return onSignedOut();
            if (res.status === 403) setError(t("Check your current password.", "请检查当前密码。"));
            else if (res.status === 422) setError(invalid);
            else setError(t("Could not save. Check the web configuration and file permissions.",
                "保存失败，请检查网页服务的配置文件和写入权限。"));
        } catch {
            setError(networkError);
        }
        setBusy(false);
    };

    return (
        <section className="group web-account">
            <h2 className="group-title">{t("Web account", "网页账户")}</h2>
            <div className="rows">
                <div className="row">
                    <div className="row-text">
                        <span className="row-title">{username || "…"}</span>
                    </div>
                    <div className="row-control">
                        {!editing && (
                            <button className="ghost-btn" disabled={!username || busy}
                                onClick={() => { setError(""); setEditing(true); }}>
                                {t("Change password", "修改密码")}
                            </button>
                        )}
                        <button className="ghost-btn" disabled={busy} onClick={logout}>
                            {t("Sign out", "退出登录")}
                        </button>
                    </div>
                </div>
                {editing && (
                    <form method="post" className="row stack" onSubmit={change}>
                        <input hidden readOnly name="username" autoComplete="username" value={username} />
                        <label className="field">
                            <span className="field-label">{t("Current password", "当前密码")}</span>
                            <input className="text-input" name="current" type="password" autoComplete="current-password" required />
                        </label>
                        <label className="field">
                            <span className="field-label">{t("New password (15–128 characters)", "新密码（15 至 128 个字符）")}</span>
                            <input className="text-input" name="next" type="password" autoComplete="new-password" required />
                        </label>
                        <label className="field">
                            <span className="field-label">{t("Confirm new password", "确认新密码")}</span>
                            <input className="text-input" name="confirm" type="password" autoComplete="new-password" required />
                        </label>
                        <p className="row-desc">
                            {t("All devices will be signed out. The host pairing code stays the same.",
                                "修改后所有设备都要重新登录，被控端配对码保持不变。")}
                        </p>
                        <div className="form-actions">
                            <button className="primary-btn" type="submit" disabled={busy}>
                                {t("Save and sign in again", "保存并重新登录")}
                            </button>
                            <button className="ghost-btn" type="button" disabled={busy}
                                onClick={() => { setEditing(false); setError(""); }}>
                                {t("Cancel", "取消")}
                            </button>
                        </div>
                    </form>
                )}
                {error && <div role="alert" className="row field-error">{error}</div>}
            </div>
        </section>
    );
}
