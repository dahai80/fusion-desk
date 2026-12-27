// 远程应用的画面不是编辑框。让画面所在窗口的输入法在最近一次点击处组字，
// 只把已确认的文字交给该画面的输入队列，不借用剪贴板。
// fusion-desk: synthetic soft-keyboard keys that must reach the remote even
// though Android IMEs stamp them with keyCode 229.
const NAMED_EDIT_KEYS = new Set(["Backspace", "Delete", "Enter", "Tab"]);

// fusion-desk: Tailremote-style zero-width-space sentinel. Android IMEs
// often emit no delete event at all for an empty field; with content
// present, backspace reliably produces a cancelable beforeinput we can
// turn into a physical key press for the remote host.
const SPACER = "\u200b";
const SPECIAL_INPUT_TYPES: Record<string, string> = {
    deleteContentBackward: "Backspace",
    deleteContentForward: "Delete",
    insertLineBreak: "Enter",
    insertParagraph: "Enter",
};

export class LocalIme {
  readonly field: HTMLTextAreaElement;
  private composing = false;
  private readonly onKey?: (code: string) => void;
  // fusion-desk: set when a named edit key was delivered via keydown, so the
  // beforeinput twin produced by the same press is not sent a second time.
  private lastSynthetic: { key: string; at: number } | null = null;

  constructor(screen: HTMLElement, label: string, signal: AbortSignal, commit: (text: string) => void,
    onKey?: (code: string) => void, private readonly compose?: (text: string) => void) {
    this.onKey = onKey;
    const doc = screen.ownerDocument;
    const field = this.field = doc.createElement("textarea");
    field.className = "remote-ime";
    field.tabIndex = -1;
    field.rows = 1;
    field.wrap = "off";
    field.autocomplete = "off";
    field.autocapitalize = "off";
    field.spellcheck = false;
    field.setAttribute("autocorrect", "off");
    field.setAttribute("aria-label", label);
    field.readOnly = true;
    screen.appendChild(field);
    // fusion-desk: the sentinel must be present before the first backspace.
    this.resetField();
    // On touch screens only an explicit keyboard request should focus the field.
    screen.addEventListener("focus", () => {
      if (!this.touchScreen) field.focus({ preventScroll: true });
    }, { signal });
    const active = () => !field.readOnly && doc.activeElement === field && doc.hasFocus() && !doc.hidden;
    // Chromium 点到别处会在 blur 之前用未选好的拼音触发 compositionend；
    // 点画面内部又不会失焦。两种情况都不能把旧的组字带到新的输入位置。
    doc.addEventListener("pointerdown", () => {
      if (this.composing) this.reset();
    }, { capture: true, signal });
    field.addEventListener("compositionstart", () => {
      this.composing = active();
      field.classList.toggle("composing", this.composing);
      field.classList.toggle("touch-ime", !!this.touchScreen);
    }, { signal });
    field.addEventListener("compositionupdate", (e) => {
      if (this.composing && active()) this.compose?.(e.data);
    }, { signal });
    field.addEventListener("compositionend", (e) => {
      // 取消、失焦或切换应用后迟到的 compositionend 不能提交旧的拼音。
      const send = this.composing && active();
      this.reset();
      if (send && e.data) commit(e.data);
    }, { signal });
    // fusion-desk: soft keyboards often emit synthetic edit keydowns with an
    // empty e.code; the vendored physical path (physicalCode) drops those
    // silently. Intercept named edit keys here and deliver them directly,
    // before the vendored keydown handler can drop them.
    field.addEventListener("keydown", (e) => {
      const key = e.key;
      if (this.composing || e.isComposing || !NAMED_EDIT_KEYS.has(key) || !active()) return;
      e.preventDefault();
      e.stopPropagation();
      this.lastSynthetic = { key, at: Date.now() };
      this.onKey?.(key);
    }, { signal });
    const sendEdit = (special: string) => {
      const previous = this.lastSynthetic;
      this.lastSynthetic = null;
      if (previous?.key === special && Date.now() - previous.at < 100) return;
      if (active()) this.onKey?.(special);
    };
    // fusion-desk: turn Android's delete/line-break beforeinput events into
    // physical key presses. preventDefault keeps the sentinel in the field
    // so the IME keeps sending delete events for consecutive backspaces.
    field.addEventListener("beforeinput", (e) => {
      if (this.composing || (e as InputEvent).isComposing) return;
      const special = SPECIAL_INPUT_TYPES[(e as InputEvent).inputType];
      if (special && e.cancelable && this.onKey) {
        e.preventDefault();
        sendEdit(special);
      }
    }, { signal });
    field.addEventListener("input", (e) => {
      const { isComposing } = e as InputEvent;
      if (this.composing || isComposing) {
        if (this.composing && active()) this.compose?.(field.value.split(SPACER).join(""));
        return;
      }
      // Some keyboards only report the edit after removing the sentinel.
      // A non-cancelable beforeinput must be handled here, exactly once.
      const special = SPECIAL_INPUT_TYPES[(e as InputEvent).inputType];
      if (special && this.onKey) {
        this.resetField();
        sendEdit(special);
        return;
      }
      this.lastSynthetic = null;
      // 直接输入的字符（包括标点、表情）没有 composition 事件。只读实际新增的值：
      // compositionend 已清空编辑框，不能再发送尾随 input 的 data。
      // fusion-desk: the value carries the zero-width sentinel; strip it and
      // restore it so the field never looks empty to the IME.
      const text = field.value.split(SPACER).join("");
      this.resetField();
      if (active() && text) commit(text);
    }, { signal });
    field.addEventListener("paste", e => e.preventDefault(), { signal });
  }

  get touchScreen() {
    return this.field.ownerDocument.defaultView?.matchMedia?.("(any-pointer: coarse)").matches
      || (this.field.ownerDocument.defaultView?.navigator.maxTouchPoints ?? 0) > 0;
  }

  /** 不阻止浏览器处理组字、选词和普通字符；导航键和快捷键仍按物理键发送。 */
  handles(e: KeyboardEvent) {
    if (this.composing || e.isComposing || e.key === "Process") return true;
    if (e.key === "Dead" || e.key === "Compose") return true;
    // fusion-desk: Android soft keyboards mark synthetic edit keys with
    // keyCode 229 while still naming them ("Backspace", "Enter", arrows).
    // Only unnamed 229 events are actual composition noise; named edit and
    // navigation keys must fall through so they are sent as physical keys.
    if (e.keyCode === 229 && !NAMED_EDIT_KEYS.has(e.key)) return true;
    if (e.metaKey || ((e.ctrlKey || e.altKey) && !e.getModifierState("AltGraph"))) return false;
    return !!e.key && Array.from(e.key).length === 1;
  }

  position(x: number, y: number) {
    this.field.style.setProperty("--ime-x", `${x * 100}%`);
    this.field.style.setProperty("--ime-y", `${y * 100}%`);
  }

  reset() {
    this.lastSynthetic = null;
    if (this.composing) this.compose?.("");
    this.composing = false;
    this.field.classList.remove("composing");
    this.resetField();
  }

  /** fusion-desk: restore the empty-looking sentinel field. */
  private resetField() {
    this.field.value = SPACER;
    const len = SPACER.length;
    this.field.setSelectionRange(len, len);
  }
}
