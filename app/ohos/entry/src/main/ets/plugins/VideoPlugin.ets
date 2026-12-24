import {
  FlutterPlugin, FlutterPluginBinding, MethodCall, MethodCallHandler,
  MethodChannel, MethodResult, SurfaceTextureEntry, TextureRegistry
} from '@ohos/flutter_ohos';
import * as video from 'libfusion_video.so';

// A texture belongs to a Flutter engine, not a route. Keep its ID stable across
// reconnects and resolution changes, but never keep a codec bound to a dead surface.
export class VideoPlugin implements FlutterPlugin, MethodCallHandler {
  private channel: MethodChannel | null = null;
  private registry: TextureRegistry | null = null;
  private texture: SurfaceTextureEntry | null = null;
  private decoder: Object | null = null;

  getUniqueClassName(): string {
    return 'FusionDeskVideoPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.registry = binding.getTextureRegistry();
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'fusion.desk/video');
    this.channel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
    this.releaseTexture();
    this.registry = null;
  }

  private stop(): void {
    if (this.decoder !== null) {
      video.close(this.decoder);
      this.decoder = null;
    }
  }

  private releaseTexture(): void {
    this.stop();
    if (this.texture !== null) {
      this.registry?.unregisterTexture(this.texture.getTextureId());
      this.texture = null;
    }
  }

  private createTexture(): number | null {
    const registry = this.registry;
    if (registry === null) {
      return null;
    }
    if (this.texture === null) {
      const entry = registry.registerTexture(registry.getTextureId());
      if (!Number.isSafeInteger(entry.getSurfaceId()) || entry.getSurfaceId() <= 0) {
        registry.unregisterTexture(entry.getTextureId());
        return null;
      }
      this.texture = entry;
    }
    return this.texture.getTextureId();
  }

  private start(call: MethodCall): Map<string, boolean> | null {
    const width = call.argument('width') as number;
    const height = call.argument('height') as number;
    const codec = call.argument('codec') as string;
    const entry = this.texture;
    const registry = this.registry;
    if (entry === null || registry === null ||
      !Number.isInteger(width) || !Number.isInteger(height) ||
      width < 1 || height < 1 || width > 16384 || height > 16384 ||
      (codec !== 'h264' && codec !== 'h265')) {
      return null;
    }
    this.stop();
    registry.setTextureBufferSize(entry.getTextureId(), width, height);
    this.decoder = video.open(entry.getSurfaceId(), width, height, codec === 'h265');
    if (this.decoder === null) {
      return null;
    }
    const report = new Map<string, boolean>();
    report.set('hardware', true);
    return report;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    try {
      switch (call.method) {
        case 'createTexture':
          result.success(this.createTexture());
          return;
        case 'start':
          result.success(this.start(call));
          return;
        case 'decode': {
          const bytes = call.argument('bytes') as Uint8Array;
          result.success(this.decoder !== null && bytes instanceof Uint8Array &&
            video.submit(this.decoder, bytes));
          return;
        }
        case 'renderedFrames':
          result.success(this.decoder !== null ? video.rendered(this.decoder) : 0);
          return;
        case 'destroyTexture':
          if (this.texture?.getTextureId() === (call.argument('textureId') as number)) {
            this.releaseTexture();
          }
          result.success(null);
          return;
        case 'dispose':
          this.releaseTexture();
          result.success(null);
          return;
        default:
          result.notImplemented();
      }
    } catch (e) {
      result.error('video_bridge', 'HarmonyOS video operation failed', null);
    }
  }
}
