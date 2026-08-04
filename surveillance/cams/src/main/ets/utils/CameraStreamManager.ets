import { camera } from '@kit.CameraKit';
import { common, abilityAccessCtrl, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { PersonDetector, buildSeiPayload } from './PersonDetector';
import { DetectedPerson, PersonDetectorEvent, PersonEventLog, DetectionSnapshot, FrameSize } from './DetectionTypes';
import { RtspServer } from './RtspServer';
import { RtmpPushManager, RtmpPushConfig, parseRtmpUrl, RtmpPushStatus } from './RtmpPushManager';
import { PHONE_RTSP_PORT } from './NetworkUtils';
import { rstr, rstrNum } from './I18nUtils';
import { createEncoder, startEncoder, stopEncoder, releaseEncoder, EncodedFrame,
  createAudioEncoder, startAudioEncoder, stopAudioEncoder, releaseAudioEncoder, setAudioEncoderMuted, AacFrame } from 'librtspencoder.so';

// 重新导出检测类型,便于下游(ActivityStreamScreen 等)从本模块统一 import。
export type { PersonEventLog, DetectedPerson } from './DetectionTypes';

const TAG = 'CameraStreamManager';

export interface StreamStatus {
  isStreaming: boolean;
  isPreviewReady: boolean;
  isPreviewRunning: boolean;
  statusText: string;
  clientCount: number;
  personDetected: boolean;
  personEvents: PersonEventLog[];
  persons: DetectedPerson[];                              // 叠加框(UI 坐标映射前)
  detectionFrameSize: FrameSize;  // 检测帧尺寸,坐标映射用
  lastEventAt: number;                                    // 最近一次 enter/leave 时间
  torchSupported: boolean;
  zoomMin: number;
  zoomMax: number;
  audioMuted: boolean;
  previewWidth: number;
  previewHeight: number;
  cameraOrientation: number;
}

export interface VideoConfig {
  width: number;
  height: number;
  bitrate: number;
  framerate: number;
}

/** pickDetectionProfile 用的主路尺寸(宽高短名,便于在内联字面量上做结构匹配)。 */
interface MainDim {
  w: number;
  h: number;
}

export class CameraStreamManager {
  private context: common.Context;
  private rtspServer: RtspServer;
  private rtmpPushManager: RtmpPushManager | null = null;
  private streamMode: 'rtsp' | 'rtmp' = 'rtsp';
  private rtmpConfig: RtmpPushConfig | null = null;
  private rtmpStatusText: string = '';
  private cameraManager: camera.CameraManager | null = null;
  private cameraInput: camera.CameraInput | null = null;
  private previewOutput: camera.PreviewOutput | null = null;
  private videoOutput: camera.VideoOutput | null = null;
  private session: camera.VideoSession | null = null;
  private encoderSurfaceId: string = '';
  private previewSurfaceId: string = '';
  private audioEncoderReady: boolean = false;
  private audioMuted: boolean = false;
  private useFrontCamera: boolean = true;
  private streaming: boolean = false;
  private previewReady: boolean = false;
  private statusCallback: ((status: StreamStatus) => void) | null = null;
  private personDetectionEnabled: boolean = false;
  private lastSeiAt: number = 0;
  private readonly SEI_INTERVAL_MS: number = 500;
  private pausedForBackground: boolean = false;
  private imageReceiver: image.ImageReceiver | null = null;
  private detectionPreviewOutput: camera.PreviewOutput | null = null;
  private personDetector: PersonDetector;
  private imageArrivalCount: number = 0;

  // 分辨率不再由外部选择：UI 上报当前预览盒显示比例，CameraStreamManager 从设备支持的
  // profiles 中选择“按 cameraOrientation 转换后显示比例”最接近的档位；推流编码器尺寸与
  // videoProfile 严格一致，UI 负责 letterbox，绝不拉伸。
  private previewWidth: number = 1920;
  private previewHeight: number = 1440;
  private cameraOrientation: number = 0;
  private targetDisplayAspectRatio: number = 3 / 4;
  private bitrate: number = 4_500_000;
  private framerate: number = 30;
  private qualityMultiplier: number = 1.0;
  private torchSupported: boolean = false;
  private torchOn: boolean = false;
  private zoomRange: number[] = [1, 1];

  constructor(context: common.Context) {
    this.context = context;
    this.personDetector = new PersonDetector(this.context);
    this.rtspServer = new RtspServer(PHONE_RTSP_PORT);
    this.rtspServer.setOnClientCountChange((count: number) => {
      this.notifyStatus();
    });
    // 检测事件回调:enter/leave 广播 RTSP,并触发 StreamStatus 刷新(spec §8.5/§9.1)。
    this.personDetector.onEvent((e: PersonDetectorEvent) => {
      if (e.type === 'enter' || e.type === 'leave') {
        const payload = JSON.stringify({
          v: 1, t: e.timestamp, ev: e.type,
          n: e.persons.length, best: e.bestConfidence.toFixed(2),
        });
        this.rtspServer.broadcastNotification('person_detected', payload);
      }
      this.notifyStatus();   // 触发 StreamStatus 刷新(含 persons/detectionFrameSize)
    });
  }

  setStatusCallback(cb: (status: StreamStatus) => void): void {
    this.statusCallback = cb;
  }

  setStreamMode(mode: 'rtsp' | 'rtmp'): void {
    if (this.streaming) return;
    this.streamMode = mode;
    console.info(`${TAG} stream mode set to ${mode}`);
  }

  setRtmpConfig(url: string, streamKey: string, username: string, password: string): void {
    const parsed = parseRtmpUrl(url);
    this.rtmpConfig = {
      host: parsed.host,
      port: parsed.port,
      app: parsed.app,
      streamKey: streamKey,
      username: username,
      password: password,
    };
    console.info(`${TAG} RTMP config: host=${parsed.host}, port=${parsed.port}, app=${parsed.app}, key=${streamKey}`);
  }

  getVideoConfig(): VideoConfig {
    return { width: this.previewWidth, height: this.previewHeight, bitrate: this.bitrate, framerate: this.framerate };
  }

  /**
   * 配置画质与帧率。分辨率不再由外部指定，而是根据 UI 当前预览盒显示比例自动选择
   * 设备支持的最匹配档位。码率随实际尺寸自适应计算。streaming 期间禁止修改。
   */
  setVideoConfig(qualityMultiplier: number, framerate: number): boolean {
    if (this.streaming) {
      console.warn(`${TAG} setVideoConfig: cannot change while streaming`);
      return false;
    }
    this.qualityMultiplier = qualityMultiplier;
    this.framerate = framerate;
    // 码率依赖实际生效尺寸，重新计算（若尺寸尚未确定，用当前 previewWidth/Height）。
    this.bitrate = this.computeBitrateFor(this.previewWidth, this.previewHeight);
    console.info(`${TAG} setVideoConfig: qualityMultiplier=${qualityMultiplier} fps=${framerate}, ` +
      `currentSize=${this.previewWidth}x${this.previewHeight} bitrate=${this.bitrate}`);
    return true;
  }

  /**
   * 设置 UI 当前预览盒的目标显示比例(宽/高)。Manager 会根据 cameraOrientation 把每个
   * profile 转成显示方向后的比例，再选择最接近该比例的档位。streaming 期间不重配。
   */
  setTargetDisplayAspectRatio(ratio: number): boolean {
    if (ratio <= 0 || ratio !== ratio) {
      return false;
    }
    const normalized = Math.max(0.1, Math.min(10, ratio));
    if (Math.abs(this.targetDisplayAspectRatio - normalized) < 0.001) {
      return false;
    }
    this.targetDisplayAspectRatio = normalized;
    console.info(`${TAG} setTargetDisplayAspectRatio: ${normalized.toFixed(3)}`);
    return !this.streaming;
  }

  private aspectRatioOf(w: number, h: number): number {
    return Math.max(1, w) / Math.max(1, h);
  }

  /**
   * 在设备支持的 profiles 中挑选目标档位：根据 cameraOrientation 把 profile 的原始尺寸
   * 转换为 UI 显示方向后的比例，优先选择最接近 targetDisplayAspectRatio 的档位；比例
   * 接近时选择更高分辨率。videoProfiles 额外优先满足目标 fps 的候选。
   */
  private pickProfileForScreen(profiles: camera.Profile[]): camera.Profile {
    if (profiles.length === 0) {
      throw new Error('no profiles available');
    }
    const videoProfiles = profiles as camera.VideoProfile[];
    const fpsOk = videoProfiles.filter((p: camera.VideoProfile) => {
      const r = p.frameRateRange;
      return r && r.min <= this.framerate && this.framerate <= r.max;
    });
    const pool = (fpsOk.length > 0 ? fpsOk : profiles) as camera.Profile[];

    let best = pool[0];
    let bestKey = this.profileRankKey(best);
    for (let i = 1; i < pool.length; i++) {
      const key = this.profileRankKey(pool[i]);
      if (key < bestKey) {
        best = pool[i];
        bestKey = key;
      }
    }
    console.info(`${TAG} pickProfile: targetDisplayRatio=${this.targetDisplayAspectRatio.toFixed(3)}, ` +
      `picked=${best.size.width}x${best.size.height}, displayRatio=${this.displayAspectRatioOf(best).toFixed(3)}, ` +
      `fromPool=${fpsOk.length > 0 ? 'fpsOk(' + fpsOk.length + ')' : 'all(' + profiles.length + ')'}`);
    return best;
  }

  private displayAspectRatioOf(p: camera.Profile): number {
    if (this.cameraOrientation === 90 || this.cameraOrientation === 270) {
      return this.aspectRatioOf(p.size.height, p.size.width);
    }
    return this.aspectRatioOf(p.size.width, p.size.height);
  }

  /**
   * 排序键：优先显示比例接近目标预览盒；比例相同/接近时优先高像素档位。
   * 将 ratioDiff 放大为主排序键，area 使用负数作为次排序键。
   */
  private profileRankKey(p: camera.Profile): number {
    const displayRatio = this.displayAspectRatioOf(p);
    const ratioDiff = Math.abs(displayRatio - this.targetDisplayAspectRatio) / this.targetDisplayAspectRatio;
    const area = p.size.width * p.size.height;
    return ratioDiff * 1e12 - area;
  }

  /**
   * 码率自适应：锚定 1080p(2,073,600px)均衡 = 4.5Mbps，按 √(实际像素 / 参考像素) 缩放，
   * 再乘以画质档位与帧率因子(30fps 为基准)。实际分辨率更高时码率相应升高，反之降低。
   */
  private computeBitrateFor(w: number, h: number): number {
    const base1080pBalanced = 4_500_000;
    const refPixels = 1920 * 1080;
    const factor = Math.sqrt(Math.max(1, w * h) / refPixels);
    const fpsFactor = this.framerate / 30;
    return Math.round(base1080pBalanced * factor * this.qualityMultiplier * fpsFactor);
  }

  /**
   * Select the video profile for the streaming VideoOutput. Uses the same target display ratio
   * as the preview path. IMPORTANT: does NOT mutate previewWidth/previewHeight — those hold the
   * preview surface size (set in initPreview) and drive the UI's letterbox aspectRatio.
   * Overwriting them here would desync the preview surface from the container and stretch the
   * preview once streaming starts. We only recompute bitrate from the video size.
   */
  private selectVideoProfile(profiles: camera.VideoProfile[]): camera.VideoProfile {
    const chosen = this.pickProfileForScreen(profiles) as camera.VideoProfile;
    this.bitrate = this.computeBitrateFor(chosen.size.width, chosen.size.height);
    const range = chosen.frameRateRange;
    console.info(`${TAG} selectVideoProfile: video=${chosen.size.width}x${chosen.size.height}, ` +
      `preview=${this.previewWidth}x${this.previewHeight} (unchanged), ` +
      `frameRateRange=${range ? range.min + '-' + range.max : 'n/a'}, requestedFps=${this.framerate}, bitrate=${this.bitrate}`);
    return chosen;
  }

  setAudioMuted(muted: boolean): void {
    this.audioMuted = muted;
    try {
      setAudioEncoderMuted(muted);
    } catch (e) {
      console.error(`setAudioEncoderMuted threw: ${(e as Error).message}`);
    }
    console.info(`${TAG} setAudioMuted: ${muted}`);
  }

  isAudioMuted(): boolean {
    return this.audioMuted;
  }

  private startAudio(): void {
    try {
      const result: string = createAudioEncoder(44100, 2, 128000, (frame: AacFrame) => {
        this.onAudioFrame(frame);
      });
      if (result === 'ok') {
        this.audioEncoderReady = true;
        setAudioEncoderMuted(this.audioMuted);
        startAudioEncoder();
        console.info(`${TAG} audio encoder started`);
      } else {
        console.warn(`${TAG} audio encoder create failed, streaming video-only`);
        this.audioEncoderReady = false;
      }
    } catch (e) {
      console.error(`${TAG} startAudio failed (degrading to video-only): ${(e as Error).message}`);
      this.audioEncoderReady = false;
    }
  }

  private stopAudio(): void {
    try {
      stopAudioEncoder();
    } catch (e) {
      console.warn(`${TAG} stopAudioEncoder error: ${(e as Error).message}`);
    }
    try {
      releaseAudioEncoder();
    } catch (e) {
      console.warn(`${TAG} releaseAudioEncoder error: ${(e as Error).message}`);
    }
    this.audioEncoderReady = false;
    console.info(`${TAG} audio encoder stopped/released`);
  }

  private onAudioFrame(frame: AacFrame): void {
    if (!this.streaming || this.audioMuted) return;
    const data = new Uint8Array(frame.data);
    if (this.streamMode === 'rtmp' && this.rtmpPushManager) {
      this.rtmpPushManager.sendAacData(data, frame.pts, frame.isConfig);
    } else {
      this.rtspServer.sendAacData(data, frame.pts, frame.isConfig);
    }
  }

  async setPersonDetectionEnabled(enabled: boolean): Promise<void> {
    if (this.personDetectionEnabled === enabled) return;    // 幂等
    this.personDetectionEnabled = enabled;
    console.info(`${TAG} setPersonDetectionEnabled: ${enabled}, previewReady=${this.previewReady}`);

    if (enabled) {
      await this.personDetector.setEnabled(true);
      if (this.previewReady && !this.detectionPreviewOutput) {
        await this.attachDetectionChannel();
      }
      // attach 失败(双输出不支持)需降级,否则破坏强不变量
      if (this.previewReady && !this.detectionPreviewOutput) {
        console.warn(`${TAG} setPersonDetectionEnabled: attach failed,降级禁用检测`);
        this.personDetectionEnabled = false;
        await this.personDetector.setEnabled(false);
      }
    } else {
      await this.personDetector.setEnabled(false);
      if (this.detectionPreviewOutput) {
        await this.detachDetectionChannel();
      }
    }
    this.assertDetectionInvariant('setPersonDetectionEnabled');
    this.notifyStatus();
  }

  private pickDetectionProfile(
    supported: camera.Profile[],
    main: MainDim
  ): camera.Profile {
    const TARGET_SHORT = 640;
    const sameAspect = supported.filter((p: camera.Profile) => {
      const r = Math.min(p.size.width, p.size.height) / Math.max(p.size.width, p.size.height);
      const m = Math.min(main.w, main.h) / Math.max(main.w, main.h);
      return Math.abs(r - m) < 0.02;
    });
    const pool = sameAspect.length > 0 ? sameAspect : supported;
    return pool.slice().sort((a: camera.Profile, b: camera.Profile) => {
      const sa = Math.min(a.size.width, a.size.height);
      const sb = Math.min(b.size.width, b.size.height);
      return Math.abs(sa - TARGET_SHORT) - Math.abs(sb - TARGET_SHORT);
    })[0] ?? supported[0];
  }

  private async ensureDetectionChannel(
    outputCapability: camera.CameraOutputCapability,
    mainProfile: camera.Profile
  ): Promise<void> {
    try {
      const detProfile = this.pickDetectionProfile(
        outputCapability.previewProfiles,
        { w: mainProfile.size.width, h: mainProfile.size.height } as MainDim
      );
      const detW = detProfile.size.width;
      const detH = detProfile.size.height;
      this.imageReceiver = image.createImageReceiver(
        { width: detW, height: detH }, image.ImageFormat.JPEG, 8);
      const receiverSurfaceId = await this.imageReceiver.getReceivingSurfaceId();
      if (!this.cameraManager) {
        console.warn(`${TAG} ensureDetectionChannel: cameraManager null`);
        return;
      }
      this.detectionPreviewOutput =
        this.cameraManager.createPreviewOutput(detProfile, receiverSurfaceId);
      this.imageReceiver.on('imageArrival', () => {
        this.imageArrivalCount++;
        if (this.imageReceiver) {
          this.personDetector.handleFrame(this.imageReceiver);
        }
      });
      console.info(`${TAG} ensureDetectionChannel: ${detW}x${detH}, surfaceId=${receiverSurfaceId}`);
    } catch (e) {
      console.warn(`${TAG} ensureDetectionChannel failed: ${(e as Error).message}`);
      this.imageReceiver = null;
      this.detectionPreviewOutput = null;
    }
  }

  private assertDetectionInvariant(site: string): void {
    const ok = (this.detectionPreviewOutput !== null) === this.personDetectionEnabled
            && (this.imageReceiver !== null) === this.personDetectionEnabled;
    if (!ok) {
      console.warn(`${TAG} invariant VIOLATION at ${site}: ` +
        `detectionPreviewOutput=${this.detectionPreviewOutput !== null}, ` +
        `imageReceiver=${this.imageReceiver !== null}, ` +
        `personDetectionEnabled=${this.personDetectionEnabled}`);
    }
  }

  getPersonEvents(): PersonEventLog[] {
    return this.personDetector.getRecentEvents();
  }

  isFrontCamera(): boolean {
    console.info(`${TAG} isFrontCamera() => ${this.useFrontCamera}`);
    return this.useFrontCamera;
  }

  isPreviewReady(): boolean {
    return this.previewReady;
  }

  hasTorchSupport(): boolean {
    return this.torchSupported;
  }

  isTorchOn(): boolean {
    return this.torchOn;
  }

  async setTorch(enabled: boolean): Promise<boolean> {
    const session = this.session;
    if (!session || !this.torchSupported) return false;
    try {
      const mode = enabled ? camera.FlashMode.FLASH_MODE_ALWAYS_OPEN : camera.FlashMode.FLASH_MODE_CLOSE;
      if (!session.isFlashModeSupported(mode)) {
        console.warn(`${TAG} setTorch: mode ${mode} not supported`);
        return false;
      }
      session.setFlashMode(mode);
      this.torchOn = enabled;
      console.info(`${TAG} setTorch: ${enabled}`);
      return true;
    } catch (e) {
      console.error(`${TAG} setTorch failed: ${(e as Error).message}`);
      return false;
    }
  }

  getZoomRange(): number[] {
    return this.zoomRange;
  }

  getZoomRatio(): number {
    const session = this.session;
    if (!session) return 1;
    try {
      return session.getZoomRatio();
    } catch (e) {
      console.warn(`${TAG} getZoomRatio failed: ${(e as Error).message}`);
      return 1;
    }
  }

  async setZoomRatio(ratio: number): Promise<number> {
    const session = this.session;
    if (!session) return 1;
    const min = this.zoomRange[0];
    const max = this.zoomRange[1];
    const clamped = Math.min(max, Math.max(min, ratio));
    try {
      session.setZoomRatio(clamped);
      console.info(`${TAG} setZoomRatio: ${clamped}`);
      return clamped;
    } catch (e) {
      console.error(`${TAG} setZoomRatio failed: ${(e as Error).message}`);
      return this.getZoomRatio();
    }
  }

  async restartPreview(): Promise<void> {
    console.info(`${TAG} restartPreview BEGIN`);
    if (this.streaming) {
      console.warn(`${TAG} restartPreview: cannot restart while streaming`);
      return;
    }
    if (this.session) {
      try { await this.session.stop(); } catch (e) {
        console.warn(`${TAG} restartPreview: session.stop() error: ${(e as Error).message}`);
      }
      try { this.session.release(); } catch (e) {
        console.warn(`${TAG} restartPreview: session.release() error: ${(e as Error).message}`);
      }
      this.session = null;
    }
    if (this.cameraInput) {
      try { this.cameraInput.close(); } catch (e) {
        console.warn(`${TAG} restartPreview: cameraInput.close() error: ${(e as Error).message}`);
      }
      this.cameraInput = null;
    }
    if (this.previewOutput) {
      try { this.previewOutput.release(); } catch (e) {
        console.warn(`${TAG} restartPreview: previewOutput.release() error: ${(e as Error).message}`);
      }
      this.previewOutput = null;
    }
    if (this.detectionPreviewOutput) {
      try { this.detectionPreviewOutput.release(); } catch (e) {
        console.warn(`${TAG} restartPreview: detectionPreviewOutput.release() error: ${(e as Error).message}`);
      }
      this.detectionPreviewOutput = null;
    }
    if (this.imageReceiver) {
      try { this.imageReceiver.release(); } catch (e) {
        console.warn(`${TAG} restartPreview: imageReceiver.release() error: ${(e as Error).message}`);
      }
      this.imageReceiver = null;
    }
    this.previewReady = false;
    console.info(`${TAG} restartPreview: old camera resources released, re-initializing...`);
    await this.initPreview(this.previewSurfaceId);
    console.info(`${TAG} restartPreview END: previewReady=${this.previewReady}`);
  }

  private previewPaused: boolean = false;

  isPreviewRunning(): boolean {
    return this.previewReady && !this.previewPaused;
  }

  /**
   * Pause the live camera preview (freeze the surface) without tearing down the
   * whole camera session, when supported. Falls back to session stop+start.
   * Must not be called while streaming (streaming requires preview running).
   */
  async pausePreview(): Promise<void> {
    if (this.streaming) {
      console.warn(`${TAG} pausePreview: ignored, streaming is active`);
      return;
    }
    if (this.previewPaused || !this.session) {
      return;
    }
    try {
      await this.session.stop();
      this.previewPaused = true;
      console.info(`${TAG} pausePreview: session stopped (preview frozen)`);
      this.notifyStatus();
    } catch (e) {
      console.warn(`${TAG} pausePreview failed: ${(e as Error).message}`);
    }
  }

  /**
   * Resume the live camera preview after pausePreview().
   */
  async resumePreview(): Promise<void> {
    if (!this.previewPaused || !this.session) {
      return;
    }
    try {
      await this.session.start();
      this.previewPaused = false;
      console.info(`${TAG} resumePreview: session started (preview live)`);
      this.notifyStatus();
    } catch (e) {
      console.warn(`${TAG} resumePreview failed, re-initializing preview: ${(e as Error).message}`);
      // Fallback: rebuild the whole preview session.
      await this.restartPreview();
      this.previewPaused = false;
      this.notifyStatus();
    }
  }

  private notifyStatus(): void {
    if (this.statusCallback) {
      this.statusCallback(this.buildStatus(this.getStatusText()));
    }
  }

  private buildStatus(statusText: string): StreamStatus {
    const clientCount = this.streamMode === 'rtsp' ? this.rtspServer.getClientCount() : 0;
    const detState = this.personDetector.getState();
    return {
      isStreaming: this.streaming,
      isPreviewReady: this.previewReady,
      isPreviewRunning: this.previewReady && !this.previewPaused,
      statusText: statusText,
      clientCount: clientCount,
      personDetected: this.personDetectionEnabled ? detState.active : false,
      personEvents: this.personDetector.getRecentEvents(),
      persons: detState.persons,
      detectionFrameSize: detState.frameSize,
      lastEventAt: detState.lastChangeAt,
      torchSupported: this.torchSupported,
      zoomMin: this.zoomRange[0],
      zoomMax: this.zoomRange[1],
      audioMuted: this.audioMuted,
      previewWidth: this.previewWidth,
      previewHeight: this.previewHeight,
      cameraOrientation: this.cameraOrientation,
    };
  }

  private getStatusText(): string {
    if (this.streaming) {
      if (this.streamMode === 'rtmp') {
        if (this.rtmpPushManager && this.rtmpPushManager.isPublishing()) {
          return rstr(this.context, 'cam_status_rtmp_streaming');
        }
        return this.rtmpStatusText || rstr(this.context, 'cam_status_rtmp_connecting');
      }
      const count = this.rtspServer.getClientCount();
      if (count > 0) {
        return rstrNum(this.context, 'cam_status_streaming_clients', count);
      }
      return rstr(this.context, 'cam_status_streaming_waiting');
    }
    if (this.previewReady) {
      return rstr(this.context, 'cam_status_preview_ready');
    }
    return rstr(this.context, 'cam_status_not_started');
  }

  private async ensureCameraPermission(): Promise<boolean> {
    try {
      const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const uiContext = this.context as common.UIAbilityContext;
      const permissions: Array<Permissions> = ['ohos.permission.CAMERA'];
      console.info(`${TAG} ensureCameraPermission: requesting CAMERA permission...`);
      const result = await atManager.requestPermissionsFromUser(uiContext, permissions);
      console.info(`${TAG} ensureCameraPermission: request result authResults=${JSON.stringify(result.authResults)}`);
      return result.authResults.length > 0 && result.authResults[0] === 0;
    } catch (e) {
      const err = e as Error;
      console.error(`${TAG} ensureCameraPermission EXCEPTION: ${err.message}`);
      return false;
    }
  }

  private async ensureMicrophonePermission(): Promise<boolean> {
    try {
      const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const uiContext = this.context as common.UIAbilityContext;
      const permissions: Array<Permissions> = ['ohos.permission.MICROPHONE'];
      console.info(`${TAG} ensureMicrophonePermission: requesting MICROPHONE permission...`);
      const result = await atManager.requestPermissionsFromUser(uiContext, permissions);
      console.info(`${TAG} ensureMicrophonePermission: request result authResults=${JSON.stringify(result.authResults)}`);
      return result.authResults.length > 0 && result.authResults[0] === 0;
    } catch (e) {
      const err = e as Error;
      console.error(`${TAG} ensureMicrophonePermission EXCEPTION: ${err.message}`);
      return false;
    }
  }

  async initPreview(previewSurfaceId: string): Promise<void> {
    this.previewSurfaceId = previewSurfaceId;
    console.info(`${TAG} initPreview BEGIN: surfaceId=${previewSurfaceId}`);
    try {
      console.info(`${TAG} initPreview: checking camera permission...`);
      const hasPermission = await this.ensureCameraPermission();
      if (!hasPermission) {
        console.error(`${TAG} initPreview: CAMERA permission denied`);
        this.statusCallback?.(this.buildStatus(rstr(this.context, 'cam_status_need_camera_permission')));
        return;
      }
      console.info(`${TAG} initPreview: camera permission granted`);

      console.info(`${TAG} initPreview: getting CameraManager...`);
      this.cameraManager = camera.getCameraManager(this.context);
      console.info(`${TAG} initPreview: CameraManager obtained`);

      const cameras = this.cameraManager.getSupportedCameras();
      console.info(`${TAG} initPreview: found ${cameras.length} cameras`);
      if (cameras.length === 0) {
        console.error(`${TAG} initPreview: No cameras found`);
        this.statusCallback?.(this.buildStatus(rstr(this.context, 'cam_status_no_camera')));
        return;
      }

      const cameraDevice = this.useFrontCamera ? cameras[cameras.length - 1] : cameras[0];
      this.cameraOrientation = cameraDevice.cameraOrientation ?? 0;
      console.info(`${TAG} initPreview: selected camera index=${this.useFrontCamera ? cameras.length - 1 : 0}, id=${cameraDevice.cameraId}, orientation=${this.cameraOrientation}`);

      const outputCapability = this.cameraManager.getSupportedOutputCapability(cameraDevice, camera.SceneMode.NORMAL_VIDEO);
      console.info(`${TAG} initPreview: previewProfiles count=${outputCapability.previewProfiles.length}, videoProfiles count=${outputCapability.videoProfiles.length}`);

      console.info(`${TAG} initPreview: creating CameraInput...`);
      this.cameraInput = this.cameraManager.createCameraInput(cameraDevice);
      console.info(`${TAG} initPreview: CameraInput created, opening...`);
      await this.cameraInput.open();
      console.info(`${TAG} initPreview: CameraInput opened`);

      // 根据 UI 当前预览盒比例 + cameraOrientation，从 previewProfiles 挑显示比例最接近的
      // 档位作为预览权威尺寸；UI 继续按该实际尺寸 letterbox，绝不拉伸。
      const previewProfile = this.pickProfileForScreen(outputCapability.previewProfiles);
      this.previewWidth = previewProfile.size.width;
      this.previewHeight = previewProfile.size.height;
      this.bitrate = this.computeBitrateFor(previewProfile.size.width, previewProfile.size.height);
      console.info(`${TAG} initPreview: previewProfile size=${previewProfile.size.width}x${previewProfile.size.height}, format=${previewProfile.format}, bitrate=${this.bitrate}`);
      console.info(`${TAG} initPreview: creating PreviewOutput with surfaceId=${previewSurfaceId}...`);
      this.previewOutput = this.cameraManager.createPreviewOutput(previewProfile, previewSurfaceId);
      console.info(`${TAG} initPreview: PreviewOutput created`);

      // 仅当人形检测已开启时才建检测通道,避免未开启时白白消耗 CPU/内存(spec §7.2)。
      if (this.personDetectionEnabled) {
        await this.ensureDetectionChannel(outputCapability, previewProfile);
      } else {
        this.imageReceiver = null;
        this.detectionPreviewOutput = null;
        console.info(`${TAG} initPreview: detection channel skipped (personDetection disabled)`);
      }

      console.info(`${TAG} initPreview: creating VideoSession...`);
      this.session = this.cameraManager.createSession(camera.SceneMode.NORMAL_VIDEO) as camera.VideoSession;
      console.info(`${TAG} initPreview: VideoSession created: ${this.session !== null}`);
      if (!this.session || !this.cameraInput || !this.previewOutput) {
        console.error(`${TAG} initPreview: Failed to create session/input/output: session=${this.session !== null}, input=${this.cameraInput !== null}, output=${this.previewOutput !== null}`);
        this.statusCallback?.(this.buildStatus(rstr(this.context, 'cam_status_session_failed')));
        return;
      }
      console.info(`${TAG} initPreview: beginConfig...`);
      this.session.beginConfig();
      console.info(`${TAG} initPreview: addInput...`);
      this.session.addInput(this.cameraInput);
      console.info(`${TAG} initPreview: addOutput(preview)...`);
      this.session.addOutput(this.previewOutput);
      if (this.detectionPreviewOutput) {
        console.info(`${TAG} initPreview: addOutput(detection preview)...`);
        this.session.addOutput(this.detectionPreviewOutput);
      }

      console.info(`${TAG} initPreview: commitConfig...`);
      await this.session.commitConfig();
      console.info(`${TAG} initPreview: commitConfig done, starting session...`);
      await this.session.start();
      console.info(`${TAG} initPreview: session started`);

      this.previewReady = true;
      this.torchOn = false;
      if (this.session) {
        try {
          this.torchSupported = this.session.hasFlash();
        } catch (e) {
          this.torchSupported = false;
          console.warn(`${TAG} initPreview: hasFlash() failed: ${(e as Error).message}`);
        }
        try {
          const range = this.session.getZoomRatioRange();
          this.zoomRange = (range && range.length >= 2) ? [range[0], range[1]] : [1, 1];
        } catch (e) {
          this.zoomRange = [1, 1];
          console.warn(`${TAG} initPreview: getZoomRatioRange() failed: ${(e as Error).message}`);
        }
      } else {
        this.torchSupported = false;
        this.zoomRange = [1, 1];
      }
      console.info(`${TAG} initPreview: torchSupported=${this.torchSupported}, zoomRange=[${this.zoomRange[0]},${this.zoomRange[1]}]`);
      this.notifyStatus();
      console.info(`${TAG} initPreview END: success`);
    } catch (e) {
      const err = e as Error;
      console.error(`${TAG} initPreview EXCEPTION: ${err.message}, stack=${err.stack}`);
      this.statusCallback?.(this.buildStatus(rstr(this.context, 'cam_status_preview_init_failed', err.message)));
    }
  }

  async startStream(): Promise<void> {
    if (this.streaming) return;
    console.info(`${TAG} startStream BEGIN`);
    if (!this.previewReady || !this.cameraManager || !this.session) {
      console.error(`${TAG} startStream ABORT: preview not ready (previewReady=${this.previewReady}, cameraManager=${this.cameraManager !== null}, session=${this.session !== null})`);
      this.streaming = false;
      this.statusCallback?.(this.buildStatus(rstr(this.context, 'cam_status_need_camera_permission')));
      return;
    }
    try {
      // 先确定推流用的 video profile(目标比例),编码器尺寸必须与之一致,否则编码会变形。
      let videoProfile: camera.VideoProfile | null = null;
      if (this.cameraManager && this.session) {
        const cameras = this.cameraManager.getSupportedCameras();
        const cameraDevice = this.useFrontCamera ? cameras[cameras.length - 1] : cameras[0];
        const outputCapability = this.cameraManager.getSupportedOutputCapability(cameraDevice, camera.SceneMode.NORMAL_VIDEO);
        const vp = this.selectVideoProfile(outputCapability.videoProfiles);
        videoProfile = vp;
        console.info(`${TAG} startStream: videoProfile size=${vp.size.width}x${vp.size.height}`);
      }
      const encW = videoProfile ? videoProfile.size.width : this.previewWidth;
      const encH = videoProfile ? videoProfile.size.height : this.previewHeight;

      console.info(`${TAG} startStream: creating encoder ${encW}x${encH} bitrate=${this.bitrate} fps=${this.framerate}...`);
      this.encoderSurfaceId = createEncoder(encW, encH, this.bitrate, this.framerate,
        (frame: EncodedFrame) => {
          this.onEncodedFrame(frame);
        });
      console.info(`${TAG} startStream: encoder surfaceId=${this.encoderSurfaceId}`);

      if (!this.encoderSurfaceId) {
        console.error(`${TAG} startStream: Failed to create encoder, surfaceId is empty`);
        this.notifyStatus();
        return;
      }

      if (this.streamMode === 'rtmp') {
        console.info(`${TAG} startStream: RTMP mode, connecting to server...`);
        if (!this.rtmpConfig) {
          console.error(`${TAG} startStream: RTMP config not set`);
          this.statusCallback?.(this.buildStatus(rstr(this.context, 'cam_status_configure_rtmp')));
          return;
        }
        this.rtmpPushManager = new RtmpPushManager(this.context);
        this.rtmpPushManager.setContext(this.context);
        this.rtmpPushManager.setOnStatusChange((status: RtmpPushStatus, message?: string) => {
          if (message) this.rtmpStatusText = message;
          else this.rtmpStatusText = '';
          this.notifyStatus();
        });
        try {
          await this.rtmpPushManager.connect(this.rtmpConfig);
          console.info(`${TAG} startStream: RTMP connect initiated`);
        } catch (connectErr) {
          console.error(`${TAG} startStream: RTMP connect failed: ${(connectErr as Error).message}`);
          this.streaming = false;
          this.rtmpPushManager = null;
          this.notifyStatus();
          return;
        }
      } else {
        console.info(`${TAG} startStream: starting RTSP server...`);
        await this.rtspServer.start();
        console.info(`${TAG} startStream: RTSP server started`);
      }

      if (videoProfile && this.cameraManager && this.session) {
        console.info(`${TAG} startStream: creating VideoOutput...`);
        this.videoOutput = this.cameraManager.createVideoOutput(videoProfile, this.encoderSurfaceId);
        console.info(`${TAG} startStream: VideoOutput created`);

        console.info(`${TAG} startStream: stopping session before reconfig...`);
        try {
          await this.session.stop();
        } catch (stopErr) {
          console.warn(`${TAG} startStream: session.stop() failed (may already be stopped): ${(stopErr as Error).message}`);
        }
        console.info(`${TAG} startStream: session stopped, beginConfig...`);
        this.session.beginConfig();
        this.session.addOutput(this.videoOutput);
        await this.session.commitConfig();
        console.info(`${TAG} startStream: session reconfigured with video output, restarting...`);
        await this.session.start();
        console.info(`${TAG} startStream: session restarted`);

        this.videoOutput.start();
        console.info(`${TAG} startStream: videoOutput started`);
      } else {
        console.warn(`${TAG} startStream: cameraManager or session is null, skipping video output`);
      }

      console.info(`${TAG} startStream: starting encoder...`);
      startEncoder();
      console.info(`${TAG} startStream: encoder started`);

      // Audio: request mic permission and start the AAC pipeline (degrades to video-only on failure).
      const micGranted = await this.ensureMicrophonePermission();
      if (micGranted) {
        this.startAudio();
      } else {
        console.warn(`${TAG} startStream: MICROPHONE permission denied, streaming video-only`);
      }

      if (this.personDetectionEnabled) {
        await this.personDetector.setEnabled(true);
        console.info(`${TAG} startStream: person detection enabled`);
      } else {
        console.info(`${TAG} startStream: person detection NOT enabled`);
      }

      this.streaming = true;
      this.notifyStatus();
      console.info(`${TAG} startStream END: success`);
    } catch (e) {
      const err = e as Error;
      console.error(`${TAG} startStream EXCEPTION: ${err.message}, stack=${err.stack}`);
      this.statusCallback?.(this.buildStatus(rstr(this.context, 'cam_status_start_failed', err.message)));
    }
  }

  async stopStream(): Promise<void> {
    if (!this.streaming) return;
    try {
      this.streaming = false;
      this.pausedForBackground = false;

      // 检测通道由 setPersonDetectionEnabled 的 attach/detach 管理,与推流解耦(spec §7.4)。
      // 此处不再销毁检测器:推流停了但 preview 还在,检测应继续工作。

      this.stopAudio();
      stopEncoder();

      if (this.videoOutput) {
        try { this.videoOutput.stop(); } catch (e) {
          console.warn(`${TAG} stopStream: videoOutput.stop() error: ${(e as Error).message}`);
        }
        if (this.session) {
          try {
            this.session.beginConfig();
            this.session.removeOutput(this.videoOutput);
            await this.session.commitConfig();
          } catch (e) {
            console.warn(`${TAG} stopStream: removeOutput error: ${(e as Error).message}`);
          }
        }
        try { this.videoOutput.release(); } catch (e) {
          console.warn(`${TAG} stopStream: videoOutput.release() error: ${(e as Error).message}`);
        }
        this.videoOutput = null;
      }

      releaseEncoder();
      if (this.streamMode === 'rtmp' && this.rtmpPushManager) {
        await this.rtmpPushManager.disconnect();
        this.rtmpPushManager = null;
      } else {
        await this.rtspServer.stop();
      }

      this.notifyStatus();
      console.info(`${TAG} Stream stopped`);
    } catch (e) {
      console.error(`${TAG} stopStream failed: ${(e as Error).message}`);
    }
  }

  async pauseStream(): Promise<void> {
    console.info(`${TAG} pauseStream BEGIN: streaming=${this.streaming}, pausedForBackground=${this.pausedForBackground}`);
    if (!this.streaming || this.pausedForBackground) {
      console.info(`${TAG} pauseStream: skipped (streaming=${this.streaming}, paused=${this.pausedForBackground})`);
      return;
    }
    try {
      this.pausedForBackground = true;

      console.info(`${TAG} pauseStream: stopping encoder...`);
      stopEncoder();
      this.stopAudio();
      console.info(`${TAG} pauseStream: encoder stopped`);

      if (this.videoOutput) {
        console.info(`${TAG} pauseStream: stopping videoOutput...`);
        try { this.videoOutput.stop(); } catch (e) {
          console.warn(`${TAG} pauseStream: videoOutput.stop() error: ${(e as Error).message}`);
        }
        try {
          if (this.session) {
            this.session.beginConfig();
            this.session.removeOutput(this.videoOutput);
            await this.session.commitConfig();
          }
        } catch (e) {
          console.warn(`${TAG} pauseStream: removeOutput error (expected if session dead): ${(e as Error).message}`);
        }
        this.videoOutput.release();
        this.videoOutput = null;
        console.info(`${TAG} pauseStream: videoOutput released`);
      }

      console.info(`${TAG} pauseStream: releasing session/input/preview (will be dead in background)...`);
      if (this.session) {
        try { await this.session.stop(); } catch (e) {}
        try { this.session.release(); } catch (e) {}
        this.session = null;
      }
      if (this.cameraInput) {
        try { this.cameraInput.close(); } catch (e) {}
        this.cameraInput = null;
      }
      if (this.previewOutput) {
        try { this.previewOutput.release(); } catch (e) {}
        this.previewOutput = null;
      }
      if (this.detectionPreviewOutput) {
        try { this.detectionPreviewOutput.release(); } catch (e) {}
        this.detectionPreviewOutput = null;
      }
      if (this.imageReceiver) {
        try { this.imageReceiver.release(); } catch (e) {}
        this.imageReceiver = null;
      }
      this.previewReady = false;

      console.info(`${TAG} pauseStream: releasing encoder...`);
      releaseEncoder();
      console.info(`${TAG} pauseStream END: all camera resources released, RTSP server kept alive`);
    } catch (e) {
      console.error(`${TAG} pauseStream EXCEPTION: ${(e as Error).message}, stack=${(e as Error).stack}`);
    }
  }

  async resumeStream(): Promise<void> {
    console.info(`${TAG} resumeStream BEGIN: streaming=${this.streaming}, pausedForBackground=${this.pausedForBackground}`);
    if (!this.pausedForBackground) {
      console.info(`${TAG} resumeStream: skipped (not paused)`);
      return;
    }
    try {
      this.pausedForBackground = false;

      // Step 1: Recreate camera session (session/input/preview were released in pauseStream)
      console.info(`${TAG} resumeStream: re-initializing camera preview...`);
      await this.initPreview(this.previewSurfaceId);
      if (!this.session || !this.cameraInput || !this.previewOutput) {
        console.error(`${TAG} resumeStream: initPreview failed, cannot resume`);
        this.streaming = false;
        this.notifyStatus();
        return;
      }
      console.info(`${TAG} resumeStream: camera session recreated`);

      // Step 2: Resolve video profile first, then create encoder at that exact size (must match).
      console.info(`${TAG} resumeStream: getting camera list...`);
      const cameras = this.cameraManager!.getSupportedCameras();
      const cameraDevice = this.useFrontCamera ? cameras[cameras.length - 1] : cameras[0];
      const outputCapability = this.cameraManager!.getSupportedOutputCapability(cameraDevice, camera.SceneMode.NORMAL_VIDEO);
      const videoProfile = this.selectVideoProfile(outputCapability.videoProfiles);

      console.info(`${TAG} resumeStream: creating encoder ${videoProfile.size.width}x${videoProfile.size.height}...`);
      this.encoderSurfaceId = createEncoder(videoProfile.size.width, videoProfile.size.height, this.bitrate, this.framerate,
        (frame: EncodedFrame) => {
          this.onEncodedFrame(frame);
        });
      console.info(`${TAG} resumeStream: encoder surfaceId=${this.encoderSurfaceId}`);

      if (!this.encoderSurfaceId) {
        console.error(`${TAG} resumeStream: Failed to create encoder, stopping stream`);
        this.streaming = false;
        this.notifyStatus();
        return;
      }

      // Step 3: Create video output and add to session
      console.info(`${TAG} resumeStream: creating VideoOutput...`);
      this.videoOutput = this.cameraManager!.createVideoOutput(videoProfile, this.encoderSurfaceId);
      console.info(`${TAG} resumeStream: VideoOutput created`);

      console.info(`${TAG} resumeStream: stopping session to add video output...`);
      try { await this.session.stop(); } catch (e) {
        console.warn(`${TAG} resumeStream: session.stop() error: ${(e as Error).message}`);
      }
      console.info(`${TAG} resumeStream: reconfiguring session with video output...`);
      this.session.beginConfig();
      this.session.addOutput(this.videoOutput);
      await this.session.commitConfig();
      console.info(`${TAG} resumeStream: starting session...`);
      await this.session.start();
      console.info(`${TAG} resumeStream: starting videoOutput...`);
      this.videoOutput.start();
      console.info(`${TAG} resumeStream: session+videoOutput restarted`);

      // Step 4: Start encoder
      console.info(`${TAG} resumeStream: starting encoder...`);
      startEncoder();
      console.info(`${TAG} resumeStream: encoder started`);

      // Step 4b: Restart audio pipeline (permission already granted during initial startStream).
      this.startAudio();

      // Step 5: Re-enable person detection if needed
      if (this.personDetectionEnabled) {
        await this.personDetector.setEnabled(true);
        console.info(`${TAG} resumeStream: person detection re-enabled`);
      }

      console.info(`${TAG} resumeStream END: success`);
    } catch (e) {
      console.error(`${TAG} resumeStream EXCEPTION: ${(e as Error).message}, stack=${(e as Error).stack}`);
      this.streaming = false;
      this.notifyStatus();
    }
  }

  private async attachDetectionChannel(): Promise<void> {
    if (!this.session || !this.cameraInput || !this.previewOutput || this.detectionPreviewOutput) {
      return;
    }
    if (!this.cameraManager) return;
    const cams = this.cameraManager.getSupportedCameras();
    if (cams.length === 0) return;
    const dev = this.useFrontCamera ? cams[cams.length - 1] : cams[0];
    const cap = this.cameraManager.getSupportedOutputCapability(dev, camera.SceneMode.NORMAL_VIDEO);
    const mainProfile = cap.previewProfiles.find((p: camera.Profile) =>
      p.size.width === this.previewWidth && p.size.height === this.previewHeight) ?? cap.previewProfiles[0];

    await this.ensureDetectionChannel(cap, mainProfile);
    if (!this.detectionPreviewOutput) return;

    const wasRunning = this.streaming;
    try { await this.session.stop(); } catch (e) { /* ignore */ }
    // beginConfig 后须手动 re-add 全部 output(CameraKit 不保留原 session 配置)。
    // 不变量:preview + video + detection 三路。若未来新增其他 output(如 audio),
    // 必须在此处与 detachDetectionChannel 同步 re-add,否则会被静默丢弃。
    try {
      this.session.beginConfig();
      this.session.addInput(this.cameraInput);
      this.session.addOutput(this.previewOutput);
      if (this.videoOutput) this.session.addOutput(this.videoOutput);   // ★ 推流中要保留
      this.session.addOutput(this.detectionPreviewOutput);
      await this.session.commitConfig();
      if (wasRunning) await this.session.start();
    } catch (e) {
      console.warn(`${TAG} attachDetectionChannel: session reconfig error: ${(e as Error).message}`);
    }
    console.info(`${TAG} attachDetectionChannel: session reconfigured`);
  }

  private async detachDetectionChannel(): Promise<void> {
    if (!this.session || !this.detectionPreviewOutput) return;
    const wasRunning = this.streaming;
    try { await this.session.stop(); } catch (e) { /* ignore */ }
    try { this.detectionPreviewOutput.release(); } catch (e) {
      console.warn(`${TAG} detach: detectionPreviewOutput.release error: ${(e as Error).message}`);
    }
    try { this.imageReceiver?.release(); } catch (e) {
      console.warn(`${TAG} detach: imageReceiver.release error: ${(e as Error).message}`);
    }
    this.detectionPreviewOutput = null;
    this.imageReceiver = null;
    // 不变量:见 attachDetectionChannel,preview + video 须 re-add。
    try {
      this.session.beginConfig();
      this.session.addInput(this.cameraInput);
      this.session.addOutput(this.previewOutput);
      if (this.videoOutput) this.session.addOutput(this.videoOutput);   // ★ 保留
      await this.session.commitConfig();
      if (wasRunning) await this.session.start();
    } catch (e) {
      console.warn(`${TAG} detachDetectionChannel: session reconfig error: ${(e as Error).message}`);
    }
    console.info(`${TAG} detachDetectionChannel: session reconfigured`);
  }

  async switchCamera(): Promise<void> {
    console.info(`${TAG} switchCamera BEGIN: currentFront=${this.useFrontCamera}, streaming=${this.streaming}`);
    const oldFront = this.useFrontCamera;
    const newFront = !this.useFrontCamera;
    const wasStreaming = this.streaming;

    try {
      if (wasStreaming) {
        console.info(`${TAG} switchCamera: stopping stream...`);
        await this.stopStream();
      }

      // Release current preview
      console.info(`${TAG} switchCamera: releasing session/input/preview...`);
      if (this.session) {
        try { await this.session.stop(); } catch (e) {
          console.warn(`${TAG} switchCamera: session.stop() error: ${(e as Error).message}`);
        }
        try { this.session.release(); } catch (e) {
          console.warn(`${TAG} switchCamera: session.release() error: ${(e as Error).message}`);
        }
        this.session = null;
      }
      if (this.cameraInput) {
        try { this.cameraInput.close(); } catch (e) {
          console.warn(`${TAG} switchCamera: cameraInput.close() error: ${(e as Error).message}`);
        }
        this.cameraInput = null;
      }
      if (this.previewOutput) {
        try { this.previewOutput.release(); } catch (e) {
          console.warn(`${TAG} switchCamera: previewOutput.release() error: ${(e as Error).message}`);
        }
        this.previewOutput = null;
      }
      if (this.detectionPreviewOutput) {
        try { this.detectionPreviewOutput.release(); } catch (e) {
          console.warn(`${TAG} switchCamera: detectionPreviewOutput.release() error: ${(e as Error).message}`);
        }
        this.detectionPreviewOutput = null;
      }
      if (this.imageReceiver) {
        try { this.imageReceiver.release(); } catch (e) {
          console.warn(`${TAG} switchCamera: imageReceiver.release() error: ${(e as Error).message}`);
        }
        this.imageReceiver = null;
      }
      this.previewReady = false;
      console.info(`${TAG} switchCamera: old camera resources released`);

      this.useFrontCamera = newFront;

      // Re-init preview with new camera
      console.info(`${TAG} switchCamera: re-init preview with ${newFront ? 'front' : 'back'} camera...`);
      await this.initPreview(this.previewSurfaceId);
      if (!this.previewReady) {
        console.error(`${TAG} switchCamera: initPreview failed, reverting useFrontCamera to ${oldFront}`);
        this.useFrontCamera = oldFront;
        this.notifyStatus();
        return;
      }
      console.info(`${TAG} switchCamera: preview re-initialized, previewReady=${this.previewReady}`);

      // 检测开启但新摄像头不支持双输出 → 降级(spec §7.5)
      if (this.personDetectionEnabled && !this.detectionPreviewOutput) {
        console.warn(`${TAG} switchCamera: new camera 不支持检测通道,降级禁用检测`);
        this.personDetectionEnabled = false;
        await this.personDetector.setEnabled(false);
      }
      this.assertDetectionInvariant('switchCamera');

      if (wasStreaming) {
        console.info(`${TAG} switchCamera: restarting stream...`);
        await this.startStream();
      }

      this.notifyStatus();
      console.info(`${TAG} switchCamera END: success, useFrontCamera=${this.useFrontCamera}`);
    } catch (e) {
      console.error(`${TAG} switchCamera EXCEPTION: ${(e as Error).message}, stack=${(e as Error).stack}`);
      console.error(`${TAG} switchCamera: reverting useFrontCamera from ${newFront} back to ${oldFront}`);
      this.useFrontCamera = oldFront;
      this.notifyStatus();
      throw new Error(`switchCamera failed: ${(e as Error).message}`);
    }
  }

  /** 统一 RTSP/RTMP NALU 路由(spec §8.4)。 */
  private routeNalu(nalu: Uint8Array, pts: number, _isKey: boolean): void {
    if (this.streamMode === 'rtmp' && this.rtmpPushManager) {
      this.rtmpPushManager.sendH264Data(nalu, pts);
    } else {
      this.rtspServer.sendH264Data(nalu, pts);
    }
  }

  private shouldInjectSei(snapshot: DetectionSnapshot): boolean {
    const now = Date.now();
    if (snapshot.eventType === 'enter' || snapshot.eventType === 'leave') {
      return now - this.lastSeiAt >= 100;   // 状态翻转立即注入,最小 100ms 防抖
    }
    return now - this.lastSeiAt >= this.SEI_INTERVAL_MS;
  }

  private buildDetectionSei(snapshot: DetectionSnapshot): Uint8Array {
    // SEI v2 坐标系元数据:box 归一化坐标基于检测帧(传感器朝向,与编码视频帧同朝向),
    // 接收端裁头像直接乘解码帧尺寸即可;rot = 传感器帧→竖屏显示的顺时针旋转
    // (cameraOrientation),mir = 前摄镜像标记,接收端画框/镜像显示时据此换算。
    // 注入到快照副本上(快照一次性消费,不会污染 PersonDetector 内部状态)。
    snapshot.rotation = this.cameraOrientation;
    snapshot.mirrored = this.useFrontCamera;
    const nal = buildSeiPayload(snapshot);
    this.lastSeiAt = Date.now();
    return nal;
  }

  private onEncodedFrame(frame: EncodedFrame): void {
    const data = new Uint8Array(frame.data);
    console.info(`${TAG} onEncodedFrame: size=${data.length}, pts=${frame.pts}, isKeyFrame=${frame.isKeyFrame}, flags=${frame.flags}`);

    // 检测元数据 SEI 注入(若有 pending 快照,spec §8.4)
    const snapshot = this.personDetector.currentSnapshot();
    if (snapshot && this.shouldInjectSei(snapshot)) {
      const sei = this.buildDetectionSei(snapshot);
      this.routeNalu(sei, frame.pts, false);   // SEI 非关键帧
    }

    this.parseAndSendNalu(data, frame.pts, frame.isKeyFrame);
  }

  private parseAndSendNalu(data: Uint8Array, pts: number, isKeyFrame: boolean): void {
    // Detect format: Annex-B (start codes 00 00 00 01 / 00 00 01) or AVCC (4-byte length prefix)
    const isAnnexB = (data.length >= 4 && data[0] === 0 && data[1] === 0 && data[2] === 0 && data[3] === 1) ||
                     (data.length >= 3 && data[0] === 0 && data[1] === 0 && data[2] === 1);

    if (isAnnexB) {
      this.parseAnnexBNalu(data, pts, isKeyFrame);
    } else {
      this.parseAvccNalu(data, pts, isKeyFrame);
    }
  }

  private parseAnnexBNalu(data: Uint8Array, pts: number, isKeyFrame: boolean): void {
    let offset = 0;
    while (offset < data.length) {
      // Find start code
      if (offset + 3 <= data.length && data[offset] === 0 && data[offset + 1] === 0 && data[offset + 2] === 1) {
        offset += 3;
      } else if (offset + 4 <= data.length && data[offset] === 0 && data[offset + 1] === 0 && data[offset + 2] === 0 && data[offset + 3] === 1) {
        offset += 4;
      } else {
        offset++;
        continue;
      }

      // Find next start code or end of data
      let end = offset;
      while (end < data.length) {
        if (end + 3 <= data.length && data[end] === 0 && data[end + 1] === 0 && data[end + 2] === 1) break;
        if (end + 4 <= data.length && data[end] === 0 && data[end + 1] === 0 && data[end + 2] === 0 && data[end + 3] === 1) break;
        end++;
      }

      if (end > offset) {
        const nalu = data.subarray(offset, end);
        const naluType = nalu.length > 0 ? nalu[0] & 0x1F : 0;
        console.info(`${TAG} NALU(Annex-B): type=${naluType}, len=${nalu.length}, isKeyFrame=${isKeyFrame}`);
        if (this.streamMode === 'rtmp' && this.rtmpPushManager) {
          this.rtmpPushManager.sendH264Data(nalu, pts);
        } else {
          this.rtspServer.sendH264Data(nalu, pts);
        }
        if (naluType === 7) {
          this.rtspServer.setSps(nalu);
          if (this.rtmpPushManager) this.rtmpPushManager.setSps(nalu);
        } else if (naluType === 8) {
          this.rtspServer.setPps(nalu);
          if (this.rtmpPushManager) this.rtmpPushManager.setPps(nalu);
        }
      }
      offset = end;
    }
  }

  private parseAvccNalu(data: Uint8Array, pts: number, isKeyFrame: boolean): void {
    let offset = 0;
    while (offset < data.length) {
      if (offset + 4 > data.length) break;

      const naluLength = (data[offset] << 24) | (data[offset + 1] << 16) | (data[offset + 2] << 8) | data[offset + 3];
      offset += 4;

      if (naluLength <= 0 || offset + naluLength > data.length) break;

      const nalu = data.subarray(offset, offset + naluLength);
      const naluType = nalu.length > 0 ? nalu[0] & 0x1F : 0;
      console.info(`${TAG} NALU(AVCC): type=${naluType}, len=${naluLength}, isKeyFrame=${isKeyFrame}`);
      if (this.streamMode === 'rtmp' && this.rtmpPushManager) {
        this.rtmpPushManager.sendH264Data(nalu, pts);
      } else {
        this.rtspServer.sendH264Data(nalu, pts);
      }
      if (naluType === 7) {
        this.rtspServer.setSps(nalu);
        if (this.rtmpPushManager) this.rtmpPushManager.setSps(nalu);
      } else if (naluType === 8) {
        this.rtspServer.setPps(nalu);
        if (this.rtmpPushManager) this.rtmpPushManager.setPps(nalu);
      }

      offset += naluLength;
    }
  }

  async release(): Promise<void> {
    await this.stopStream();
    await this.personDetector.release();

    if (this.session) {
      try { this.session.release(); } catch (e) { /* ignore on release */ }
      this.session = null;
    }
    if (this.cameraInput) {
      try { this.cameraInput.close(); } catch (e) { /* ignore on release */ }
      this.cameraInput = null;
    }
    if (this.previewOutput) {
      try { this.previewOutput.release(); } catch (e) { /* ignore on release */ }
      this.previewOutput = null;
    }
    if (this.detectionPreviewOutput) {
      try { this.detectionPreviewOutput.release(); } catch (e) {}
      this.detectionPreviewOutput = null;
    }
    if (this.imageReceiver) {
      try { this.imageReceiver.release(); } catch (e) {}
      this.imageReceiver = null;
    }
    this.cameraManager = null;
    this.previewReady = false;
  }
}
