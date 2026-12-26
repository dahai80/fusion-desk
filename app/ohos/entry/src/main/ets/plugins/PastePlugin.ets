import { BinaryMessenger, MethodCall, MethodCallHandler, MethodChannel, MethodResult } from '@ohos/flutter_ohos'
import pasteboard from '@ohos.pasteboard'

// Only the native security component click grants temporary clipboard access.
export class PastePlugin implements MethodCallHandler {
  private static pending: MethodResult | null = null
  private static timeoutId: number = -1

  static register(messenger: BinaryMessenger): void {
    new MethodChannel(messenger, 'fusion.desk/paste').setMethodCallHandler(new PastePlugin())
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    if (call.method !== 'readText') {
      result.notImplemented()
      return
    }
    if (PastePlugin.pending !== null) {
      result.success(null)
      return
    }
    PastePlugin.pending = result
    AppStorage.setOrCreate('fusionPasteVisible', true)
    PastePlugin.timeoutId = setTimeout(() => PastePlugin.cancel(), 30000)
  }

  private static take(): MethodResult | null {
    const pending = PastePlugin.pending
    PastePlugin.pending = null
    clearTimeout(PastePlugin.timeoutId)
    AppStorage.setOrCreate('fusionPasteVisible', false)
    return pending
  }

  static cancel(): void {
    PastePlugin.take()?.success(null)
  }

  static complete(status: PasteButtonOnClickResult): void {
    const reply = PastePlugin.take()
    if (reply === null) return
    if (status !== PasteButtonOnClickResult.SUCCESS) {
      reply.error('paste_denied', 'Paste authorization failed', null)
      return
    }
    try {
      const data = pasteboard.getSystemPasteboard().getDataSync()
      reply.success(data.getPrimaryText() ?? '')
    } catch (_) {
      reply.error('paste_failed', 'Could not read text', null)
    }
  }
}
