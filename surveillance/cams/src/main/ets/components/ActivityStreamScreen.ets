import { RecordingFile, readableFileSize } from '../model/RecordingFile';
import { buildPhoneRtspAddress } from '../utils/NetworkUtils';
import { CameraStreamManager, StreamStatus, PersonEventLog, DetectedPerson } from '../utils/CameraStreamManager';
import { FrameSize } from '../utils/DetectionTypes';
import { DetectionOverlay } from './DetectionOverlay';
import { common } from '@kit.AbilityKit';
import { pasteboard, BusinessError } from '@kit.BasicServicesKit';
import { promptAction, window } from '@kit.ArkUI';
import { PrefStore } from '../utils/PrefStore';
import { rstrOf, rstrNumOf } from '../utils/I18nUtils';
import {
  showToast,
  QUALITY_OPTIONS,
  FPS_OPTIONS,
  QualityOption,
  SnapshotGroup,
  groupSnapshotsByDate,
} from './NvrStreamShared';

@Component
export struct ActivityStreamScreen {
  recordings: RecordingFile[] = [];
  bgColor: string = '#F7F8FA';
  surfaceColor: string = '#FFFFFF';
  onSurfaceColor: string = '#1B1B1D';
  onSurfaceVariantColor: string = '#6B6F76';
  accentColor: string = '#20B486';
  onPrimaryColor: string = '#FFFFFF';
  surfaceVariantColor: string = '#F0F1F5';
  secondaryContainerColor: string = '#D6F3E8';
  errorColor: string = '#E53935';
  outlineVariantColor: string = '#E8E9ED';
  onOpenRecording: (file: RecordingFile) => void = () => {};
  onRefreshRecordings: () => void = () => {};
  onFullscreenChange: (isFullscreen: boolean) => void = () => {};
  rtmpUrlInput: string = '';
  rtmpStreamKeyInput: string = '';
  rtmpUsernameInput: string = '';
  rtmpPasswordInput: string = '';
  @State selectedStreamTool: string = 'rtsp';
  @State isStreaming: boolean = false;
  @State isPreviewRunning: boolean = true;
  @State useFrontCamera: boolean = true;
  @State statusText: string = '';
  @State rtspAddress: string = buildPhoneRtspAddress();
  @State clientCount: number = 0;
  @State personDetectionEnabled: boolean = false;
  @State personDetected: boolean = false;
  @State personEvents: PersonEventLog[] = [];
  @State persons: DetectedPerson[] = [];
  @State detectionFrameSize: FrameSize = { width: 0, height: 0 };
  @State lastEventAt: number = 0;
  @State previewSize: FrameSize = { width: 0, height: 0 };
  @State actualPreviewSize: FrameSize = { width: 0, height: 0 };
  @State cameraOrientation: number = 0;
  @StorageLink('isAppForeground') @Watch('onAppForegroundChange') isAppForeground: boolean = true;
  @State torchSupported: boolean = false;
  @State torchOn: boolean = false;
  @State zoomRange: number[] = [1, 1];
  @State zoomRatio: number = 1;
  @State qualityKey: string = 'balanced';
  @State fpsValue: number = 30;
  @State elapsedText: string = '00:00:00';
  @State settingsSheetVisible: boolean = false;
  @State isMuted: boolean = false;
  @State isFullscreen: boolean = false;
  @State fullscreenControlsVisible: boolean = true;
  @State screenWidth: number = 0;
  @State screenHeight: number = 0;
  // 竖屏预览区 Stack 的可用空间（不含黑边的渲染盒）。用于 letterbox 计算真实 XComponent 尺寸。
  @State previewBoxWidth: number = 0;
  @State previewBoxHeight: number = 0;
  private fullscreenControlsTimerId: number = -1;
  private streamStartedAtMs: number = 0;
  private elapsedTimerId: number = -1;
  private prefStore: PrefStore | null = null;
  private streamManager: CameraStreamManager | null = null;
  private xComponentController: XComponentController = new XComponentController();
  private previewSurfaceId: string = '';

  buildRtmpUrl(): string {
    const host = this.rtmpUrlInput.replace(/^rtmp:\/\//i, '');
    return `rtmp://${host}/${this.rtmpStreamKeyInput}`;
  }

  streamTargetText(): Resource | string {
    if (this.selectedStreamTool === 'rtmp') {
      return this.rtmpUrlInput
        ? $r('app.string.stream_target', this.buildRtmpUrl())
        : $r('app.string.rtmp_target_not_configured');
    }
    return $r('app.string.stream_address', this.rtspAddress);
  }

  aboutToAppear(): void {
    this.rtspAddress = buildPhoneRtspAddress();
    const context = this.getUIContext().getHostContext() as common.Context;
    this.streamManager = new CameraStreamManager(context);
    this.streamManager.setStatusCallback((status: StreamStatus) => {
      this.isStreaming = status.isStreaming;
      this.isPreviewRunning = status.isPreviewRunning;
      this.statusText = status.statusText;
      this.clientCount = status.clientCount;
      this.personDetected = status.personDetected;
      this.personEvents = status.personEvents;
      this.persons = status.persons ?? [];
      this.detectionFrameSize = status.detectionFrameSize ?? ({ width: 0, height: 0 } as FrameSize);
      this.lastEventAt = status.lastEventAt ?? 0;
      this.torchSupported = status.torchSupported;
      this.isMuted = status.audioMuted;
      this.actualPreviewSize = { width: status.previewWidth, height: status.previewHeight };
      this.cameraOrientation = status.cameraOrientation ?? 0;
      if (status.zoomMax > status.zoomMin) {
        this.zoomRange = [status.zoomMin, status.zoomMax];
      }
      if (status.isStreaming && this.streamStartedAtMs === 0) {
        this.streamStartedAtMs = Date.now();
        this.startElapsedTimer();
      } else if (!status.isStreaming && this.streamStartedAtMs !== 0) {
        this.streamStartedAtMs = 0;
        this.elapsedText = '00:00:00';
        this.stopElapsedTimer();
      }
    });
    this.prefStore = new PrefStore(context);
    this.loadSavedSettings().catch((e: Error) => {
      console.error(`ActivityStreamScreen loadSavedSettings failed: ${e.message}`);
    });
    console.info(`ActivityStreamScreen aboutToAppear: isAppForeground=${this.isAppForeground}`);
  }

  aboutToDisappear(): void {
    this.stopElapsedTimer();
    this.stopFullscreenControlsTimer();
    this.restoreOrientation();
    if (this.streamManager) {
      this.streamManager.release();
      this.streamManager = null;
    }
  }

  private startElapsedTimer(): void {
    this.stopElapsedTimer();
    this.updateElapsedText();
    this.elapsedTimerId = setInterval(() => {
      this.updateElapsedText();
    }, 1000);
  }

  private stopElapsedTimer(): void {
    if (this.elapsedTimerId !== -1) {
      clearInterval(this.elapsedTimerId);
      this.elapsedTimerId = -1;
    }
  }

  private updateElapsedText(): void {
    if (this.streamStartedAtMs === 0) {
      this.elapsedText = '00:00:00';
      return;
    }
    const totalSec = Math.max(0, Math.floor((Date.now() - this.streamStartedAtMs) / 1000));
    const h = Math.floor(totalSec / 3600);
    const m = Math.floor((totalSec % 3600) / 60);
    const s = totalSec % 60;
    this.elapsedText = `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`;
  }

  private previewAspectRatio(): number {
    if (this.actualPreviewSize.width > 0 && this.actualPreviewSize.height > 0) {
      // CameraKit 上报的是 sensor/profile 的横向尺寸；竖屏页面里 cameraOrientation=90/270
      // 会旋转显示，因此 UI 计算 letterbox 必须交换宽高，否则会按横向比例压扁画面。
      // 全屏已强制横屏，仍使用 profile 原始横向比例。
      if (!this.isFullscreen && (this.cameraOrientation === 90 || this.cameraOrientation === 270)) {
        return this.actualPreviewSize.height / this.actualPreviewSize.width;
      }
      return this.actualPreviewSize.width / this.actualPreviewSize.height;
    }
    // 尺寸尚未就绪时返回 1.0（正方形），等实际尺寸上报后再按真实比例 letterbox，绝不拉伸。
    return 1.0;
  }

  /**
   * 传感器帧 → 当前显示朝向的有效顺时针旋转(供 DetectionOverlay 映射检测框)。
   * cameraOrientation 定义的是"传感器帧 → 竖屏(自然方向)显示的顺时针旋转";
   * 全屏已强制横屏(相对竖屏旋转 90°),画面按传感器朝向直接显示,故减去 90。
   * 方向约定与 CameraKit cameraOrientation 一致(顺时针);若真机出现对角线镜像,
   * 反转此处 90 的正负号即可(见 BoxMapping.mapBoxToSurface 注释)。
   */
  private effectiveRotationCW(): number {
    const displayRotation = this.isFullscreen ? 90 : 0;
    return (this.cameraOrientation - displayRotation + 360) % 360;
  }

  /**
   * 竖屏预览盒的目标比例（宽/高）。取 3:4，与 4:3 相机档位在 cameraOrientation=90/270
   * 后的竖屏显示比例一致。盒本身背景为黑，若设备只能提供更宽档位也能自然 letterbox。
   */
  private previewBoxTargetRatio(): number {
    return 3 / 4;
  }

  private findQuality(key: string): QualityOption {
    return QUALITY_OPTIONS.find((q: QualityOption) => q.key === key) ?? QUALITY_OPTIONS[1];
  }

  // 实际生效的尺寸/码率由 manager 决定（分辨率以设备屏幕为准，码率随实际尺寸自适应）。
  private currentOutputText(): string {
    const cfg = this.streamManager?.getVideoConfig();
    if (!cfg) return `${this.fpsValue}fps`;
    return `${cfg.width}\u00d7${cfg.height} \u00b7 ${cfg.framerate}fps`;
  }

  private enterFullscreen(): void {
    console.info(`[FS_DBG] enterFullscreen: called, prev isFullscreen=${this.isFullscreen}, onFullscreenChange set=${this.onFullscreenChange !== null}`);
    this.isFullscreen = true;
    this.fullscreenControlsVisible = true;
    this.resetFullscreenControlsTimer();
    this.onFullscreenChange(true);
    const context = this.getUIContext().getHostContext() as common.Context;
    try {
      window.getLastWindow(context).then((win: window.Window) => {
        win.setPreferredOrientation(window.Orientation.LANDSCAPE);
      });
    } catch (e) {
      console.error(`enterFullscreen setOrientation failed: ${(e as Error).message}`);
    }
  }

  private exitFullscreen(): void {
    this.isFullscreen = false;
    this.stopFullscreenControlsTimer();
    this.onFullscreenChange(false);
    // Activity 流页面本身是竖屏布局，退出全屏必须强制回到竖屏；
    // 若用 AUTO_ROTATION，设备自动旋转开启时仍会停在横屏，导致竖屏布局
    // 被横向挤压，并重新出现顶部标题栏与底部菜单栏。
    const context = this.getUIContext().getHostContext() as common.Context;
    try {
      window.getLastWindow(context).then((win: window.Window) => {
        win.setPreferredOrientation(window.Orientation.PORTRAIT);
      });
    } catch (e) {
      console.error(`exitFullscreen setOrientation failed: ${(e as Error).message}`);
    }
  }

  private restoreOrientation(): void {
    if (!this.isFullscreen) return;
    const context = this.getUIContext().getHostContext() as common.Context;
    try {
      window.getLastWindow(context).then((win: window.Window) => {
        win.setPreferredOrientation(window.Orientation.PORTRAIT);
      });
    } catch (e) {
      console.error(`restoreOrientation failed: ${(e as Error).message}`);
    }
  }

  private resetFullscreenControlsTimer(): void {
    this.stopFullscreenControlsTimer();
    if (this.fullscreenControlsVisible) {
      this.fullscreenControlsTimerId = setTimeout(() => {
        this.fullscreenControlsVisible = false;
      }, 4000);
    }
  }

  private stopFullscreenControlsTimer(): void {
    if (this.fullscreenControlsTimerId !== -1) {
      clearTimeout(this.fullscreenControlsTimerId);
      this.fullscreenControlsTimerId = -1;
    }
  }

  private getFullscreenVideoWidth(): Length {
    if (this.screenWidth <= 0 || this.screenHeight <= 0) return '100%';
    const videoAspect = this.previewAspectRatio();
    const screenAspect = this.screenWidth / this.screenHeight;
    if (videoAspect > screenAspect) {
      return this.screenWidth;
    } else {
      return Math.round(this.screenHeight * videoAspect);
    }
  }

  private getFullscreenVideoHeight(): Length {
    if (this.screenWidth <= 0 || this.screenHeight <= 0) return '100%';
    const videoAspect = this.previewAspectRatio();
    const screenAspect = this.screenWidth / this.screenHeight;
    if (videoAspect > screenAspect) {
      return Math.round(this.screenWidth / videoAspect);
    } else {
      return this.screenHeight;
    }
  }

  /**
   * 竖屏预览区的 letterbox 宽：在可用盒(previewBoxWidth × previewBoxHeight)内，按视频
   * 真实比例缩放，保证不拉伸。视频更宽→宽撑满，高按比例算（上下留黑边）；视频更高→
   * 高撑满，宽按比例算（左右留黑边）。
   */
  private getPortraitVideoWidth(): Length {
    if (this.previewBoxWidth <= 0 || this.previewBoxHeight <= 0) return '100%';
    const videoAspect = this.previewAspectRatio();
    const boxAspect = this.previewBoxWidth / this.previewBoxHeight;
    if (videoAspect >= boxAspect) {
      return this.previewBoxWidth;
    } else {
      return Math.round(this.previewBoxHeight * videoAspect);
    }
  }

  private getPortraitVideoHeight(): Length {
    if (this.previewBoxWidth <= 0 || this.previewBoxHeight <= 0) return '100%';
    const videoAspect = this.previewAspectRatio();
    const boxAspect = this.previewBoxWidth / this.previewBoxHeight;
    if (videoAspect >= boxAspect) {
      return Math.round(this.previewBoxWidth / videoAspect);
    } else {
      return this.previewBoxHeight;
    }
  }

  private connectHintText(): string {
    return this.selectedStreamTool === 'rtmp'
      ? rstrOf(this, 'ipcam_how_to_connect_rtmp_hint')
      : rstrOf(this, 'ipcam_how_to_connect_rtsp_hint');
  }

  private async loadSavedSettings(): Promise<void> {
    if (!this.prefStore) return;
    const savedMode = await this.prefStore.getString('ipcam_stream_mode', 'rtsp');
    const savedQuality = await this.prefStore.getString('ipcam_quality', 'balanced');
    const savedFps = await this.prefStore.getNumber('ipcam_fps', 30);
    const savedPersonDetection = await this.prefStore.getBoolean('ipcam_person_detection', false);

    this.selectedStreamTool = savedMode === 'rtmp' ? 'rtmp' : 'rtsp';
    this.qualityKey = this.findQuality(savedQuality).key;
    this.fpsValue = FPS_OPTIONS.includes(savedFps) ? savedFps : 30;

    const manager = this.streamManager;
    if (!manager) return;
    manager.setStreamMode(this.selectedStreamTool === 'rtmp' ? 'rtmp' : 'rtsp');
    if (this.selectedStreamTool === 'rtmp') {
      manager.setRtmpConfig(this.rtmpUrlInput, this.rtmpStreamKeyInput, this.rtmpUsernameInput, this.rtmpPasswordInput);
    }
    // 分辨率不再由 UI 选择，统一以设备屏幕分辨率为准；此处只传画质档位与帧率。
    const applied = manager.setVideoConfig(this.findQuality(this.qualityKey).multiplier, this.fpsValue);
    if (applied && manager.isPreviewReady() && !this.isStreaming) {
      await manager.restartPreview();
      this.torchSupported = manager.hasTorchSupport();
      this.torchOn = manager.isTorchOn();
      this.zoomRange = manager.getZoomRange();
      this.zoomRatio = manager.getZoomRatio();
    }
    if (savedPersonDetection) {
      this.personDetectionEnabled = true;
      manager.setPersonDetectionEnabled(true);
    }
  }

  private applyVideoConfig(): void {
    const manager = this.streamManager;
    this.prefStore?.putString('ipcam_quality', this.qualityKey);
    this.prefStore?.putNumber('ipcam_fps', this.fpsValue);
    if (!manager) return;
    // 分辨率由 manager 按设备屏幕自动选择；UI 只传画质档位与帧率。
    const applied = manager.setVideoConfig(this.findQuality(this.qualityKey).multiplier, this.fpsValue);
    if (applied && manager.isPreviewReady() && !this.isStreaming) {
      manager.restartPreview().then(() => {
        this.torchSupported = manager.hasTorchSupport();
        this.torchOn = manager.isTorchOn();
        this.zoomRange = manager.getZoomRange();
        this.zoomRatio = manager.getZoomRatio();
      }).catch((e: Error) => {
        console.error(`ActivityStreamScreen applyVideoConfig: restartPreview failed: ${e.message}`);
      });
    }
  }

  private onSelectQuality(key: string): void {
    if (this.isStreaming || this.qualityKey === key) return;
    this.qualityKey = key;
    this.applyVideoConfig();
  }

  private onSelectFps(fps: number): void {
    if (this.isStreaming || this.fpsValue === fps) return;
    this.fpsValue = fps;
    this.applyVideoConfig();
  }

  private onToggleTorch(on: boolean): void {
    const manager = this.streamManager;
    if (!manager || !this.torchSupported) return;
    manager.setTorch(on).then((ok: boolean) => {
      this.torchOn = ok ? on : manager.isTorchOn();
    }).catch((e: Error) => {
      console.error(`ActivityStreamScreen onToggleTorch failed: ${e.message}`);
    });
  }

  private onZoomChange(value: number): void {
    this.zoomRatio = value;
    const manager = this.streamManager;
    if (!manager) return;
    manager.setZoomRatio(value).then((applied: number) => {
      this.zoomRatio = applied;
    }).catch((e: Error) => {
      console.error(`ActivityStreamScreen onZoomChange failed: ${e.message}`);
    });
  }

  private copyAddressToClipboard(): void {
    const text = this.selectedStreamTool === 'rtmp' ? this.buildRtmpUrl() : this.rtspAddress;
    try {
      const pasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(pasteData).then(() => {
        showToast(rstrOf(this, 'toast_address_copied'));
      }).catch((e: BusinessError) => {
        console.error(`ActivityStreamScreen copyAddressToClipboard failed: ${e.message}`);
        showToast(rstrOf(this, 'toast_copy_failed'));
      });
    } catch (e) {
      console.error(`ActivityStreamScreen copyAddressToClipboard exception: ${(e as Error).message}`);
    }
  }

  onAppForegroundChange(): void {
    console.info(`ActivityStreamScreen onAppForegroundChange: isAppForeground=${this.isAppForeground}, isStreaming=${this.isStreaming}, streamManager=${this.streamManager !== null}`);
    if (!this.streamManager) {
      console.warn('ActivityStreamScreen onAppForegroundChange: streamManager is null, skip');
      return;
    }
    if (this.isAppForeground) {
      console.info('ActivityStreamScreen onAppForegroundChange: calling resumeStream()');
      this.streamManager.resumeStream();
    } else {
      console.info('ActivityStreamScreen onAppForegroundChange: calling pauseStream()');
      this.streamManager.pauseStream();
    }
  }

  private cameraDisplayName(recording: RecordingFile): string {
    return recording.cameraName && recording.cameraName.trim() !== ''
      ? recording.cameraName
      : rstrOf(this, 'recording_unknown_camera');
  }

  private recordingMetaText(recording: RecordingFile): string {
    const timeStr = recording.startTime ? new Date(recording.startTime).toLocaleTimeString() : '';
    const sizeStr = readableFileSize(recording.fileSize);
    return timeStr ? `${timeStr} · ${sizeStr}` : sizeStr;
  }

  private personEventMetaText(evt: PersonEventLog): string {
    const d = new Date(evt.timestamp);
    const time = `${d.getHours().toString().padStart(2, '0')}:${d.getMinutes().toString().padStart(2, '0')}:${d.getSeconds().toString().padStart(2, '0')}`;
    if (evt.type === 'leave') {
      return rstrOf(this, 'person_event_leave', time);
    }
    return rstrOf(this, 'person_event_enter', time, evt.personCount.toString(), `${(evt.bestConfidence * 100).toFixed(0)}%`);
  }

  private activityCountText(): string {
    return rstrNumOf(this, 'activity_log_count', this.recordings.length);
  }

  @Builder
  QualityChip(opt: QualityOption) {
    Text(rstrOf(this, opt.labelKey))
      .fontSize(13)
      .fontColor(this.qualityKey === opt.key ? this.onPrimaryColor : this.onSurfaceColor)
      .fontWeight(this.qualityKey === opt.key ? FontWeight.Medium : FontWeight.Normal)
      .layoutWeight(1)
      .textAlign(TextAlign.Center)
      .padding({ top: 9, bottom: 9 })
      .backgroundColor(this.qualityKey === opt.key ? this.accentColor : this.surfaceVariantColor)
      .borderRadius(10)
      .opacity(this.isStreaming ? 0.5 : 1)
      .enabled(!this.isStreaming)
      .onClick(() => this.onSelectQuality(opt.key))
  }

  @Builder
  FpsChip(fps: number) {
    Text(`${fps} fps`)
      .fontSize(13)
      .fontColor(this.fpsValue === fps ? this.onPrimaryColor : this.onSurfaceColor)
      .fontWeight(this.fpsValue === fps ? FontWeight.Medium : FontWeight.Normal)
      .layoutWeight(1)
      .textAlign(TextAlign.Center)
      .padding({ top: 9, bottom: 9 })
      .backgroundColor(this.fpsValue === fps ? this.accentColor : this.surfaceVariantColor)
      .borderRadius(10)
      .opacity(this.isStreaming ? 0.5 : 1)
      .enabled(!this.isStreaming)
      .onClick(() => this.onSelectFps(fps))
  }

  @Builder
  StreamSettingsSheet() {
    Column() {
      // Video settings header
      Row() {
        Text($r('app.string.ipcam_video_settings'))
          .fontSize(18)
          .fontColor(this.onSurfaceColor)
          .fontWeight(FontWeight.Bold)
          .layoutWeight(1)
        if (this.isStreaming) {
          Text($r('app.string.ipcam_settings_locked_hint'))
            .fontSize(11)
            .fontColor(this.onSurfaceVariantColor)
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 实际分辨率以设备屏幕为准（见 CameraStreamManager.pickProfileForScreen），
      // 此处只显示，不再提供选择器。绝不允许拉伸画面，允许黑边。
      Text(this.currentOutputText())
        .fontSize(12)
        .fontColor(this.onSurfaceVariantColor)
        .margin({ top: 14 })
        .width('100%')

      Text($r('app.string.ipcam_quality'))
        .fontSize(12)
        .fontColor(this.onSurfaceVariantColor)
        .margin({ top: 14 })
        .width('100%')
      Row({ space: 8 }) {
        ForEach(QUALITY_OPTIONS, (opt: QualityOption) => {
          this.QualityChip(opt)
        }, (opt: QualityOption) => opt.key)
      }
      .width('100%')
      .margin({ top: 6 })

      Text($r('app.string.ipcam_framerate'))
        .fontSize(12)
        .fontColor(this.onSurfaceVariantColor)
        .margin({ top: 14 })
        .width('100%')
      Row({ space: 8 }) {
        ForEach(FPS_OPTIONS, (fps: number) => {
          this.FpsChip(fps)
        }, (fps: number) => fps.toString())
      }
      .width('100%')
      .margin({ top: 6 })

      // Stream mode selector
      Text($r('app.string.stream_mode_label'))
        .fontSize(12)
        .fontColor(this.onSurfaceVariantColor)
        .fontWeight(FontWeight.Medium)
        .margin({ top: 20 })
        .width('100%')
      Row({ space: 4 }) {
        Text($r('app.string.rtsp_server'))
          .fontSize(14)
          .fontColor(this.selectedStreamTool === 'rtsp' ? this.onPrimaryColor : this.onSurfaceVariantColor)
          .fontWeight(this.selectedStreamTool === 'rtsp' ? FontWeight.Medium : FontWeight.Normal)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .padding({ top: 9, bottom: 9 })
          .backgroundColor(this.selectedStreamTool === 'rtsp' ? this.accentColor : Color.Transparent)
          .borderRadius(10)
          .onClick(() => {
            if (this.isStreaming) return;
            this.selectedStreamTool = 'rtsp';
            this.streamManager?.setStreamMode('rtsp');
            this.prefStore?.putString('ipcam_stream_mode', 'rtsp');
          })
        Text($r('app.string.rtmp_stream'))
          .fontSize(14)
          .fontColor(this.selectedStreamTool === 'rtmp' ? this.onPrimaryColor : this.onSurfaceVariantColor)
          .fontWeight(this.selectedStreamTool === 'rtmp' ? FontWeight.Medium : FontWeight.Normal)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .padding({ top: 9, bottom: 9 })
          .backgroundColor(this.selectedStreamTool === 'rtmp' ? this.accentColor : Color.Transparent)
          .borderRadius(10)
          .onClick(() => {
            if (this.isStreaming) return;
            this.selectedStreamTool = 'rtmp';
            if (this.streamManager) {
              this.streamManager.setStreamMode('rtmp');
              this.streamManager.setRtmpConfig(
                this.rtmpUrlInput, this.rtmpStreamKeyInput,
                this.rtmpUsernameInput, this.rtmpPasswordInput,
              );
            }
            this.prefStore?.putString('ipcam_stream_mode', 'rtmp');
          })
      }
      .width('100%')
      .padding(3)
      .backgroundColor(this.surfaceVariantColor)
      .borderRadius(13)
      .margin({ top: 6 })

      // Stream target / address
      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.link'))
          .fontSize(14)
          .fontColor([this.onSurfaceVariantColor])
        Text(this.streamTargetText())
          .fontSize(12)
          .fontColor(this.onSurfaceVariantColor)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        SymbolGlyph($r('sys.symbol.square_on_square_fill'))
          .fontSize(14)
          .fontColor([this.accentColor])
          .onClick(() => this.copyAddressToClipboard())
      }
      .width('100%')
      .margin({ top: 12 })

      if (this.isStreaming) {
        Row({ space: 6 }) {
          Text($r('app.string.ipcam_uptime'))
            .fontSize(12)
            .fontColor(this.onSurfaceVariantColor)
          Text(this.elapsedText)
            .fontSize(12)
            .fontColor(this.onSurfaceColor)
            .fontWeight(FontWeight.Medium)
        }
        .width('100%')
        .margin({ top: 8 })
      }

      Text(this.connectHintText())
        .fontSize(12)
        .fontColor(this.onSurfaceVariantColor)
        .margin({ top: 8 })
        .width('100%')

      if (this.torchSupported || this.zoomRange[1] > this.zoomRange[0]) {
        Row({ space: 16 }) {
          if (this.torchSupported) {
            Row({ space: 6 }) {
              Text($r('app.string.ipcam_torch'))
                .fontSize(13)
                .fontColor(this.onSurfaceVariantColor)
              Toggle({ type: ToggleType.Switch, isOn: this.torchOn })
                .onChange((on: boolean) => this.onToggleTorch(on))
            }
          }
          if (this.zoomRange[1] > this.zoomRange[0]) {
            Row({ space: 8 }) {
              Text($r('app.string.ipcam_zoom'))
                .fontSize(13)
                .fontColor(this.onSurfaceVariantColor)
              Slider({ value: this.zoomRatio, min: this.zoomRange[0], max: this.zoomRange[1], step: 0.1 })
                .layoutWeight(1)
                .selectedColor(this.accentColor)
                .onChange((value: number) => this.onZoomChange(value))
              Text(`${this.zoomRatio.toFixed(1)}x`)
                .fontSize(12)
                .fontColor(this.onSurfaceVariantColor)
            }
            .layoutWeight(1)
          }
        }
        .width('100%')
        .margin({ top: 16 })
      }

      if (this.selectedStreamTool === 'rtsp') {
        Column() {
          Column() {
            QRCode(this.rtspAddress)
              .width(150)
              .height(150)
          }
          .padding(10)
          .backgroundColor('#FFFFFF')
          .borderRadius(12)
          Text($r('app.string.scan_to_connect'))
            .fontSize(12)
            .fontColor(this.onSurfaceVariantColor)
            .margin({ top: 10 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding(16)
        .margin({ top: 16 })
        .backgroundColor(this.surfaceVariantColor)
        .borderRadius(16)
      }

      // Streaming toggle
      Row() {
        Text(this.isStreaming ? '推流中' : '未推流')
          .fontSize(14)
          .fontColor(this.isStreaming ? this.accentColor : this.onSurfaceVariantColor)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.isStreaming })
          .selectedColor(this.accentColor)
          .onChange((on: boolean) => {
            if (on) {
              if (this.selectedStreamTool === 'rtmp' && this.streamManager) {
                this.streamManager.setStreamMode('rtmp');
                this.streamManager.setRtmpConfig(
                  this.rtmpUrlInput, this.rtmpStreamKeyInput,
                  this.rtmpUsernameInput, this.rtmpPasswordInput,
                );
              }
              this.streamManager?.startStream();
            } else {
              this.streamManager?.stopStream();
            }
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween)
      .alignItems(VerticalAlign.Center)
      .margin({ top: 20 })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 8, bottom: 24 })
  }

  build(): void {
    if (this.isFullscreen) {
      // Fullscreen layout, following the pattern proven in cameraviewer/LivePage.ets:
      //   Stack {
      //     XComponent(SURFACE)          // video, bottom layer
      //     gesture Column (Default)     // 100%x100%, owns tap-to-toggle-hud
      //     controls (Transparent)       // visible bar; buttons are hittable, gaps fall
      //                                   // through to the gesture layer
      //   }
      // The SURFACE XComponent does NOT consume touches here because the gesture layer
      // above it (Default hit-test) takes them first. Controls use Transparent so their
      // buttons stay clickable while empty areas pass taps down to toggle the HUD.
      Stack({ alignContent: Alignment.Center }) {
        // Letterboxed preview, centered on the black Stack background.
        XComponent({
          id: 'rtspCameraPreviewFullscreen',
          type: XComponentType.SURFACE,
          controller: this.xComponentController
        })
          .onLoad(() => {
            this.previewSurfaceId = this.xComponentController.getXComponentSurfaceId();
            console.info(`ActivityStreamScreen fullscreen XComponent.onLoad: surfaceId=${this.previewSurfaceId}`);
            if (this.streamManager && this.previewSurfaceId) {
              this.streamManager.initPreview(this.previewSurfaceId).then(() => {
                this.torchSupported = this.streamManager?.hasTorchSupport() ?? false;
                this.torchOn = this.streamManager?.isTorchOn() ?? false;
                this.zoomRange = this.streamManager?.getZoomRange() ?? [1, 1];
                this.zoomRatio = this.streamManager?.getZoomRatio() ?? 1;
              }).catch((e: Error) => {
                console.error(`ActivityStreamScreen fullscreen XComponent.onLoad: initPreview failed: ${e.message}`);
              });
            }
          })
          .width(this.getFullscreenVideoWidth())
          .height(this.getFullscreenVideoHeight())
          .onAreaChange((_old: Area, newArea: Area) => {
            const size: FrameSize = {
              width: newArea.width as number,
              height: newArea.height as number,
            };
            this.previewSize = size;
          })

        // ★ 检测叠加框(仅检测开启且有人且 previewSize 就绪时显示)
        if (this.personDetected && this.persons.length > 0 &&
            this.previewSize.width > 0 && this.previewSize.height > 0) {
          DetectionOverlay({
            persons: this.persons,
            detectionFrameSize: this.detectionFrameSize,
            previewSize: this.previewSize,
            rotationCW: this.effectiveRotationCW(),
            mirrored: this.useFrontCamera,
          })
        }

        // Gesture layer: covers the whole screen and owns "tap to toggle controls".
        Column()
          .width('100%')
          .height('100%')
          .onClick(() => {
            this.fullscreenControlsVisible = !this.fullscreenControlsVisible;
            this.resetFullscreenControlsTimer();
          })

        // Controls overlay (Transparent): buttons are tappable; empty areas let taps fall
        // through to the gesture layer to toggle the HUD.
        if (this.fullscreenControlsVisible) {
          Column() {
            Blank().layoutWeight(1)
            Row() {
              // Preview play/pause (controls the camera preview).
              SymbolGlyph(this.isPreviewRunning ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
                .fontSize(26)
                .fontColor(['#FFFFFF'])
                .opacity(this.isStreaming ? 0.4 : 1)
                .onClick(() => {
                  if (!this.streamManager) return;
                  if (this.isPreviewRunning) {
                    this.streamManager.pausePreview();
                  } else {
                    this.streamManager.resumePreview();
                  }
                })
              SymbolGlyph(this.isMuted ? $r('sys.symbol.speaker_slash') : $r('sys.symbol.speaker_wave_2'))
                .fontSize(22)
                .fontColor(['#FFFFFF'])
                .margin({ left: 12 })
                .opacity(this.isStreaming ? 1 : 0.4)
                .onClick(() => {
                  this.isMuted = !this.isMuted;
                  this.streamManager?.setAudioMuted(this.isMuted);
                })
              Blank().layoutWeight(1)
              if (this.isStreaming) {
                Row({ space: 6 }) {
                  Text(this.currentOutputText())
                    .fontSize(11)
                    .fontColor('#CCCCCC')
                  Text(this.elapsedText)
                    .fontSize(11)
                    .fontColor('#CCCCCC')
                }
                .margin({ right: 12 })
              }
              // Right group: 切换 → 设置 → 退出全屏 (exit is rightmost).
              SymbolGlyph($r('sys.symbol.switch_camera'))
                .fontSize(22)
                .fontColor(['#FFFFFF'])
                .margin({ right: 16 })
                .onClick(() => {
                  if (this.streamManager) {
                    this.streamManager.switchCamera().then(() => {
                      this.useFrontCamera = this.streamManager!.isFrontCamera();
                      this.torchSupported = this.streamManager!.hasTorchSupport();
                      this.torchOn = this.streamManager!.isTorchOn();
                      this.zoomRange = this.streamManager!.getZoomRange();
                      this.zoomRatio = this.streamManager!.getZoomRatio();
                    }).catch((e: Error) => {
                      console.error(`switchCamera failed: ${e.message}`);
                      this.useFrontCamera = this.streamManager!.isFrontCamera();
                    });
                  }
                })
              SymbolGlyph($r('sys.symbol.line_3_horizontal'))
                .fontSize(22)
                .fontColor(['#FFFFFF'])
                .margin({ right: 16 })
                .onClick(() => { this.settingsSheetVisible = true; })
              SymbolGlyph($r('sys.symbol.arrow_up_left_and_arrow_down_right'))
                .fontSize(22)
                .fontColor(['#FFFFFF'])
                .onClick(() => this.exitFullscreen())
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 8, bottom: 10 })
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .height('100%')
          .linearGradient({
            direction: GradientDirection.Top,
            colors: [['#BB000000', 0.0], ['#00000000', 0.45], ['#00000000', 1.0]]
          })
          .hitTestBehavior(HitTestMode.Transparent)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#000000')
      .onAreaChange((_oldValue: Area, newValue: Area) => {
        this.screenWidth = Math.round(newValue.width as number);
        this.screenHeight = Math.round(newValue.height as number);
      })
      .bindSheet($$this.settingsSheetVisible, this.StreamSettingsSheet(), {
        height: '70%',
        dragBar: true,
        backgroundColor: this.bgColor,
        onDisappear: () => {},
      })
    } else {
      Column() {
        // === Dark camera area ===
        Column() {
          // Video row: preview + right-side buttons
          Row() {
            // Stack: video + bottom control overlay. Pattern mirrors cameraviewer/LivePage:
            // XComponent (SURFACE) on the bottom; a Transparent control overlay on top so its
            // buttons are hittable while empty areas pass touches through to the surface.
            Stack({ alignContent: Alignment.Center }) {
              XComponent({
                id: 'rtspCameraPreview',
                type: XComponentType.SURFACE,
                controller: this.xComponentController
              })
              .onLoad(() => {
                this.previewSurfaceId = this.xComponentController.getXComponentSurfaceId();
                console.info(`ActivityStreamScreen XComponent.onLoad: surfaceId=${this.previewSurfaceId}`);
                if (this.streamManager && this.previewSurfaceId) {
                  this.streamManager.initPreview(this.previewSurfaceId).then(() => {
                    this.torchSupported = this.streamManager?.hasTorchSupport() ?? false;
                    this.torchOn = this.streamManager?.isTorchOn() ?? false;
                    this.zoomRange = this.streamManager?.getZoomRange() ?? [1, 1];
                    this.zoomRatio = this.streamManager?.getZoomRatio() ?? 1;
                  }).catch((e: Error) => {
                    console.error(`ActivityStreamScreen XComponent.onLoad: initPreview failed: ${e.message}`);
                  });
                }
              })
              // ★ letterbox:按视频真实比例在可用盒内计算精确宽高，绝不拉伸；外层 Stack 背景填黑做黑边。
              .width(this.getPortraitVideoWidth())
              .height(this.getPortraitVideoHeight())
              .onAreaChange((_old: Area, newArea: Area) => {
                this.previewSize = {
                  width: newArea.width as number,
                  height: newArea.height as number,
                };
              })

              // ★ 检测叠加框(仅检测开启且有人且 previewSize 就绪时显示)
              if (this.personDetected && this.persons.length > 0 &&
                  this.previewSize.width > 0 && this.previewSize.height > 0) {
                DetectionOverlay({
                  persons: this.persons,
                  detectionFrameSize: this.detectionFrameSize,
                  previewSize: this.previewSize,
                  rotationCW: this.effectiveRotationCW(),
                  mirrored: this.useFrontCamera,
                })
              }

              // Bottom control overlay (Transparent): buttons are tappable; empty areas let
              // taps fall through to the XComponent surface below.
              Column() {
                Blank().layoutWeight(1)
                Row() {
                  SymbolGlyph(this.isPreviewRunning ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
                    .fontSize(26)
                    .fontColor(['#FFFFFF'])
                    .opacity(this.isStreaming ? 0.4 : 1)
                    .onClick(() => {
                      if (!this.streamManager) return;
                      if (this.isPreviewRunning) {
                        this.streamManager.pausePreview();
                      } else {
                        this.streamManager.resumePreview();
                      }
                    })
                  SymbolGlyph(this.isMuted ? $r('sys.symbol.speaker_slash') : $r('sys.symbol.speaker_wave_2'))
                    .fontSize(22)
                    .fontColor(['#FFFFFF'])
                    .margin({ left: 12 })
                    .opacity(this.isStreaming ? 1 : 0.4)
                    .onClick(() => {
                      this.isMuted = !this.isMuted;
                      this.streamManager?.setAudioMuted(this.isMuted);
                    })
                  Blank().layoutWeight(1)
                  SymbolGlyph($r('sys.symbol.arrow_up_left_and_arrow_down_right'))
                    .fontSize(22)
                    .fontColor(['#FFFFFF'])
                    .onClick(() => this.enterFullscreen())
                }
                .width('100%')
                .padding({ left: 14, right: 10, top: 8, bottom: 10 })
                .alignItems(VerticalAlign.Center)
              }
              .width('100%')
              .height('100%')
              .linearGradient({
                direction: GradientDirection.Top,
                colors: [['#BB000000', 0.0], ['#00000000', 0.45], ['#00000000', 1.0]]
              })
              .hitTestBehavior(HitTestMode.Transparent)
            }
            // 预览盒:取竖屏显示比例 3:4。对于 cameraOrientation=90/270 的 4:3 相机档位，
            // UI 会交换宽高后正好匹配该盒；其他比例则在黑底中居中 letterbox，绝不拉伸。
            .layoutWeight(1)
            .aspectRatio(this.previewBoxTargetRatio())
            .backgroundColor('#000000')
            .onAreaChange((_old: Area, newArea: Area) => {
              this.previewBoxWidth = Math.round(newArea.width as number);
              this.previewBoxHeight = Math.round(newArea.height as number);
              if (this.previewBoxWidth > 0 && this.previewBoxHeight > 0) {
                const ratio = this.previewBoxWidth / this.previewBoxHeight;
                const shouldRestart = this.streamManager?.setTargetDisplayAspectRatio(ratio) ?? false;
                if (shouldRestart && this.streamManager?.isPreviewReady() && !this.isStreaming) {
                  this.streamManager.restartPreview().then(() => {
                    this.torchSupported = this.streamManager?.hasTorchSupport() ?? false;
                    this.torchOn = this.streamManager?.isTorchOn() ?? false;
                    this.zoomRange = this.streamManager?.getZoomRange() ?? [1, 1];
                    this.zoomRatio = this.streamManager?.getZoomRatio() ?? 1;
                  }).catch((e: Error) => {
                    console.error(`ActivityStreamScreen previewBox ratio restartPreview failed: ${e.message}`);
                  });
                }
              }
            })

            // Right-side control buttons
            Column({ space: 0 }) {
              Column({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.switch_camera'))
                  .fontSize(22)
                  .fontColor(['#FFFFFF'])
                Text('切换')
                  .fontSize(10)
                  .fontColor('#BBBBBB')
              }
              .width('100%')
              .alignItems(HorizontalAlign.Center)
              .padding({ top: 14, bottom: 14 })
              .onClick(() => {
                if (this.streamManager) {
                  this.streamManager.switchCamera().then(() => {
                    this.useFrontCamera = this.streamManager!.isFrontCamera();
                    this.torchSupported = this.streamManager!.hasTorchSupport();
                    this.torchOn = this.streamManager!.isTorchOn();
                    this.zoomRange = this.streamManager!.getZoomRange();
                    this.zoomRatio = this.streamManager!.getZoomRatio();
                  }).catch((e: Error) => {
                    console.error(`switchCamera failed: ${e.message}`);
                    this.useFrontCamera = this.streamManager!.isFrontCamera();
                  });
                }
              })

              Column({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.line_3_horizontal'))
                  .fontSize(22)
                  .fontColor(['#FFFFFF'])
                Text('设置')
                  .fontSize(10)
                  .fontColor('#BBBBBB')
              }
              .width('100%')
              .alignItems(HorizontalAlign.Center)
              .padding({ top: 14, bottom: 14 })
              .onClick(() => { this.settingsSheetVisible = true; })
            }
            .width(62)
            .backgroundColor('#111111')
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }
        .backgroundColor('#000000')
        .width('100%')

        // === Person detection card ===
        Column() {
          Row() {
            Text($r('app.string.person_detection'))
              .fontSize(16)
              .fontColor(this.onSurfaceColor)
              .fontWeight(FontWeight.Medium)
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.personDetectionEnabled })
              .onChange((on: boolean) => {
                this.personDetectionEnabled = on;
                this.streamManager?.setPersonDetectionEnabled(on).catch((e: Error) => {
                  console.error(`setPersonDetectionEnabled failed: ${e.message}`);
                });
                this.prefStore?.putBoolean('ipcam_person_detection', on);
              })
          }
          .width('100%')
          .justifyContent(FlexAlign.SpaceBetween)
          .alignItems(VerticalAlign.Center)

          if (this.personDetectionEnabled) {
            Row({ space: 6 }) {
              Circle({ width: 8, height: 8 })
                .fill(this.personDetected ? this.errorColor : this.onSurfaceVariantColor)
              Text(this.personDetected ? $r('app.string.person_detected') : $r('app.string.person_detection_idle'))
                .fontSize(13)
                .fontColor(this.personDetected ? this.errorColor : this.onSurfaceVariantColor)
                .fontWeight(FontWeight.Medium)
            }
            .width('100%')
            .margin({ top: 10 })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 16, bottom: 16 })
        .backgroundColor(this.surfaceColor)
        .margin({ top: 12, left: 16, right: 16 })
        .borderRadius(16)


        // === Person detection events ===
        if (this.personDetectionEnabled) {
          Row() {
            Text($r('app.string.person_event_log'))
              .fontSize(16)
              .fontColor(this.onSurfaceVariantColor)
              .fontWeight(FontWeight.Medium)
              .layoutWeight(1)
            if (this.personEvents.length > 0) {
              Text(String(this.personEvents.length))
                .fontSize(12)
                .fontColor(this.onSurfaceVariantColor)
            }
          }
          .width('100%')
          .padding({ left: 18, right: 18, top: 14, bottom: 4 })

          if (this.personEvents.length === 0) {
            Text($r('app.string.person_no_events'))
              .fontSize(14)
              .fontColor(this.onSurfaceVariantColor)
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 16, bottom: 16, left: 18, right: 18 })
          } else {
            ForEach(this.personEvents, (evt: PersonEventLog) => {
              Row() {
                Circle({ width: 8, height: 8 })
                  .fill(this.errorColor)
                  .margin({ right: 12 })
                Column() {
                  Text(new Date(evt.timestamp).toLocaleTimeString())
                    .fontSize(14)
                    .fontColor(this.onSurfaceColor)
                    .fontWeight(FontWeight.Medium)
                  Text(this.personEventMetaText(evt))
                    .fontSize(12)
                    .fontColor(this.onSurfaceVariantColor)
                    .margin({ top: 2 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .borderRadius(14)
              .backgroundColor(this.surfaceColor)
              .padding(14)
              .margin({ top: 8, left: 18, right: 18 })
            }, (evt: PersonEventLog) => evt.timestamp.toString())
          }
        }

        // === Activity log ===
        Column() {
          Row() {
            Text($r('app.string.activity_log'))
              .fontSize(16)
              .fontColor(this.onSurfaceVariantColor)
              .fontWeight(FontWeight.Medium)
              .layoutWeight(1)
            if (this.recordings.length > 0) {
              Text(this.activityCountText())
                .fontSize(12)
                .fontColor(this.onSurfaceVariantColor)
                .margin({ right: 12 })
            }
            SymbolGlyph($r('sys.symbol.arrow_clockwise'))
              .fontSize(18)
              .fontColor([this.accentColor])
              .onClick(() => this.onRefreshRecordings())
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ top: 14, bottom: 4 })

          if (this.recordings.length === 0) {
            Column() {
              Stack() {
                Circle({ width: 88, height: 88 })
                  .fill(this.secondaryContainerColor)
                SymbolGlyph($r('sys.symbol.histogram'))
                  .fontSize(36)
                  .fontColor([this.accentColor])
              }
              .width(88)
              .height(88)
              Text($r('app.string.no_activity'))
                .fontSize(16)
                .fontColor(this.onSurfaceColor)
                .fontWeight(FontWeight.Medium)
                .margin({ top: 16 })
              Text($r('app.string.no_activity_hint'))
                .fontSize(13)
                .fontColor(this.onSurfaceVariantColor)
                .textAlign(TextAlign.Center)
                .margin({ top: 6 })
            }
            .width('100%')
            .padding({ top: 28, bottom: 28 })
            .alignItems(HorizontalAlign.Center)
          } else {
            ForEach(groupSnapshotsByDate(this.recordings, this.getUIContext().getHostContext() as common.Context), (group: SnapshotGroup) => {
              Text(group.label)
                .fontSize(14)
                .fontColor(this.onSurfaceVariantColor)
                .fontWeight(FontWeight.Medium)
                .width('100%')
                .margin({ top: 12 })
              ForEach(group.items, (recording: RecordingFile) => {
                Row() {
                  Stack() {
                    Circle({ width: 44, height: 44 })
                      .fill(this.secondaryContainerColor)
                    SymbolGlyph($r('sys.symbol.video_fill'))
                      .fontSize(18)
                      .fontColor([this.accentColor])
                  }
                  .width(44)
                  .height(44)
                  .margin({ right: 12 })
                  Column() {
                    Text(this.cameraDisplayName(recording))
                      .fontSize(15)
                      .fontColor(this.onSurfaceColor)
                      .fontWeight(FontWeight.Medium)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.recordingMetaText(recording))
                      .fontSize(12)
                      .fontColor(this.onSurfaceVariantColor)
                      .margin({ top: 3 })
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  SymbolGlyph($r('sys.symbol.chevron_right'))
                    .fontSize(18)
                    .fontColor([this.onSurfaceVariantColor])
                }
                .width('100%')
                .borderRadius(16)
                .backgroundColor(this.surfaceColor)
                .padding(12)
                .margin({ top: 8 })
                .onClick(() => this.onOpenRecording(recording))
              }, (recording: RecordingFile) => recording.filePath)
            }, (group: SnapshotGroup) => `${group.label}_${group.items.map(i => i.filePath).join(',')}`)
          }
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 0, bottom: 100 })
        .backgroundColor(this.bgColor)
      }
      .width('100%')
      .height('100%')
      .bindSheet($$this.settingsSheetVisible, this.StreamSettingsSheet(), {
        height: '70%',
        dragBar: true,
        backgroundColor: this.bgColor,
        onDisappear: () => {},
      })
    }
  }
}
