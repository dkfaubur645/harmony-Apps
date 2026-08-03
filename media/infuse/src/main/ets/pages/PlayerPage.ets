/**
 * PlayerPage.ets - 全屏播放页
 *
 * XComponent 提供渲染 Surface；PlayerController 驱动 AVPlayer。
 * 手势（可在设置开关）：
 *   单击        显示/隐藏控制层（自动隐藏）
 *   双击        播放/暂停
 *   水平拖动    快进/快退（带时间预览，松手 seek）
 *   右半屏上下滑 调系统音量；左半屏上下滑 调屏幕亮度
 *   进度条      拖拽 seek
 * Info 面板：音轨切换、外部字幕、倍速（0.5~2.0）、缩放、循环。
 * 外部字幕：自动尝试加载同名 .srt/.ass，或手动选择字幕文件。
 * 退出时回写断点进度；进入横屏，退出恢复竖屏；连续播放队列下一集。
 */
import { router, window, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { picker, fileIo } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import display from '@ohos.display';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { VideoItem, PlayParams, AppSettings, SourceType } from '../model/Models';
import { PlayerController, TrackInfo, ZoomMode } from '../common/PlayerController';
import { MediaLibrary } from '../common/MediaLibrary';
import { SettingsStore } from '../common/SettingsStore';
import { MetadataService } from '../common/MetadataService';
import { SubtitleParser, SubCue } from '../common/SubtitleParser';
import { WebDavClient } from '../network/WebDavClient';
import { Formatters } from './components/Formatters';

const TAG = 'PlayerPage';
const SPEEDS: number[] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
const ZOOM_LABELS: string[] = ['自适应', '铺满', '125%', '150%', '200%'];
const SUB_EXT_CANDIDATES: string[] = ['.srt', '.ass', '.ssa', '.vtt', '.chs.srt', '.chi.srt', '.zh.srt', '.chs.ass'];

@Entry
@Component
struct PlayerPage {
  private ctrl: PlayerController = new PlayerController();
  private xc: XComponentController = new XComponentController();
  private lib: MediaLibrary = MediaLibrary.getInstance();
  private store: SettingsStore = SettingsStore.getInstance();
  private hideTimer: number = -1;
  private win: window.Window | null = null;
  private screenW: number = 360;
  private softVolume: number = 1; // 0~1 播放器软音量

  @State private settings: AppSettings = new AppSettings();
  @State private item: VideoItem = new VideoItem();
  private queue: VideoItem[] = [];
  private qIndex: number = 0;

  @State private stateText: string = '加载中…';
  @State private playing: boolean = false;
  @State private currentMs: number = 0;
  @State private durationMs: number = 0;
  @State private controlsVisible: boolean = true;
  @State private speedIndex: number = 2;
  @State private zoomIndex: number = 0;
  @State private seeking: boolean = false;
  @State private seekPreviewMs: number = 0;
  @State private errorMsg: string = '';

  // 手势 HUD
  @State private adjustMode: number = 0; // 0 无 / 1 音量 / 2 亮度
  @State private adjustValue: number = 0;
  private gestureStartX: number = 0;
  private gestureStartVol: number = 0;
  private gestureStartBright: number = 0.5;

  // 音轨
  @State private audioTracks: TrackInfo[] = [];
  @State private audioSelected: number = 0;

  // 字幕
  private cues: SubCue[] = [];
  @State private subText: string = '';
  @State private subEnabled: boolean = false;
  @State private subLabel: string = '';
  @State private showInfo: boolean = false;

  aboutToAppear(): void {
    const params = router.getParams() as PlayParams;
    if (params && params.item) {
      this.item = params.item;
      this.queue = params.queue.length > 0 ? params.queue : [this.item];
      this.qIndex = params.queueIndex;
    }
    this.settings = this.store.get();
    this.speedIndex = SPEEDS.indexOf(this.settings.defaultSpeed);
    if (this.speedIndex < 0) {
      this.speedIndex = 2;
    }
    this.screenW = this.displayWidthVp();

    this.ctrl.setCallbacks({
      onStateChanged: (state: string) => {
        this.playing = state === 'playing';
        if (state === 'prepared' || state === 'playing') {
          this.stateText = '';
          this.durationMs = this.ctrl.durationMs;
          // 加载完成后应用倍速/缩放/循环，并加载字幕
          this.applyPlaybackPrefs();
          this.audioTracks = this.ctrl.audioTracks();
        } else if (state === 'completed') {
          this.handleCompleted();
        }
      },
      onProgress: (cur: number, dur: number) => {
        if (!this.seeking) {
          this.currentMs = cur;
        }
        if (dur > 0) {
          this.durationMs = dur;
        }
        this.updateSubtitle(cur);
      },
      onVideoSize: (w: number, h: number) => { /* 预留 */ },
      onError: (msg: string) => {
        this.errorMsg = msg;
        this.stateText = '';
        this.controlsVisible = true;
      }
    });

    this.initWindow();
    this.fetchMeta();
    this.setOrientation(window.Orientation.AUTO_ROTATION_LANDSCAPE);
  }

  async aboutToDisappear(): Promise<void> {
    this.clearHideTimer();
    await this.writeProgress();
    await this.ctrl.release();
    this.setOrientation(window.Orientation.PORTRAIT);
    if (this.win) {
      try {
        await this.win.setWindowBrightness(-1); // 恢复跟随系统
        await this.win.setWindowKeepScreenOn(false);
      } catch (e) { /* ignore */ }
    }
  }

  // ---------------- 初始化 ----------------

  private async initWindow(): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      this.win = await window.getLastWindow(context);
      if (this.settings.keepScreenOn) {
        await this.win.setWindowKeepScreenOn(true);
      }
    } catch (e) {
      hilog.warn(0x0001, TAG, 'initWindow: %{public}s', JSON.stringify(e));
    }
  }

  private async initAudio(): Promise<void> {
    // 软音量由 AVPlayer.setVolume 控制，初始化时应用当前软音量
    this.ctrl.setVolume(this.softVolume);
  }

  private async setOrientation(o: window.Orientation): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const win = await window.getLastWindow(context);
      await win.setPreferredOrientation(o);
    } catch (e) { /* ignore */ }
  }

  private displayWidthVp(): number {
    try {
      const d = display.getDefaultDisplaySync();
      return d.width / d.densityPixels;
    } catch (e) {
      return 360;
    }
  }

  private async fetchMeta(): Promise<void> {
    // 若无海报且配置了 TMDB，则后台抓取
    if (this.item.metaPoster !== '' || this.settings.tmdbKey.trim() === '') {
      return;
    }
    const ok = await MetadataService.fetch(this.item);
    if (ok) {
      await this.lib.applyMeta(this.item.id, this.item.metaPoster, this.item.metaTitle);
    }
  }

  // ---------------- 控制层自动隐藏 ----------------

  private scheduleHide(): void {
    this.clearHideTimer();
    if (!this.settings.autoHideControls || this.settings.autoHideMs === 0) {
      return;
    }
    this.hideTimer = setTimeout(() => {
      if (this.playing) {
        this.controlsVisible = false;
      }
    }, this.settings.autoHideMs);
  }

  private clearHideTimer(): void {
    if (this.hideTimer >= 0) {
      clearTimeout(this.hideTimer);
      this.hideTimer = -1;
    }
  }

  // ---------------- 播放控制 ----------------

  togglePlay(): void {
    if (this.playing) {
      this.ctrl.pause();
    } else {
      this.ctrl.play();
    }
    this.scheduleHide();
  }

  private applyPlaybackPrefs(): void {
    this.ctrl.setSpeed(SPEEDS[this.speedIndex]);
    this.ctrl.setZoom(this.zoomIndex as ZoomMode);
    this.ctrl.setLoop(this.settings.loopCurrent);
    this.loadExternalSubtitle();
  }

  private async handleCompleted(): Promise<void> {
    this.stateText = '播放完成';
    this.controlsVisible = true;
    await this.writeProgress(true);
    if (this.settings.loopCurrent) {
      this.ctrl.seek(0);
      this.ctrl.play();
      return;
    }
    if (this.settings.continuousPlay && this.qIndex + 1 < this.queue.length) {
      this.playNext();
    }
  }

  private async playNext(): Promise<void> {
    this.qIndex++;
    const next = this.queue[this.qIndex];
    if (!next) {
      return;
    }
    this.item = next;
    this.currentMs = 0;
    this.durationMs = 0;
    this.subText = '';
    this.subEnabled = false;
    this.cues = [];
    this.stateText = '加载中…';
    await this.writeProgress();
    await this.ctrl.release();
    this.ctrl = new PlayerController();
    this.bindCallbacksAgain();
    const surfaceId = this.xc.getXComponentSurfaceId();
    await this.ctrl.open(next, surfaceId, next.resumeMs);
    this.scheduleHide();
    promptAction.showToast({ message: '即将播放：' + Formatters.displayTitle(next) });
  }

  private bindCallbacksAgain(): void {
    this.ctrl.setCallbacks({
      onStateChanged: (state: string) => {
        this.playing = state === 'playing';
        if (state === 'prepared' || state === 'playing') {
          this.stateText = '';
          this.durationMs = this.ctrl.durationMs;
          this.applyPlaybackPrefs();
          this.audioTracks = this.ctrl.audioTracks();
        } else if (state === 'completed') {
          this.handleCompleted();
        }
      },
      onProgress: (cur: number, dur: number) => {
        if (!this.seeking) {
          this.currentMs = cur;
        }
        if (dur > 0) {
          this.durationMs = dur;
        }
        this.updateSubtitle(cur);
      },
      onVideoSize: (w: number, h: number) => {},
      onError: (msg: string) => {
        this.errorMsg = msg;
        this.stateText = '';
        this.controlsVisible = true;
      }
    });
  }

  private async writeProgress(completed: boolean = false): Promise<void> {
    if (!this.settings.rememberPosition || this.item.id === '') {
      return;
    }
    const ms = completed ? this.durationMs : this.currentMs;
    if (ms > 3000) {
      await this.lib.updateProgress(this.item.id, ms, this.durationMs);
    }
  }

  // ---------------- 音量 / 亮度 ----------------

  private adjustVolume(delta: number): void {
    const next = Math.max(0, Math.min(1, this.gestureStartVol + delta));
    this.softVolume = next;
    this.ctrl.setVolume(next);
    this.adjustValue = next;
  }

  private async adjustBrightness(delta: number): Promise<void> {
    if (!this.win) {
      return;
    }
    try {
      const next = Math.max(0.05, Math.min(1, this.gestureStartBright + delta));
      await this.win.setWindowBrightness(next);
      this.adjustValue = next;
    } catch (e) { /* ignore */ }
  }

  // ---------------- 字幕 ----------------

  private async loadExternalSubtitle(): Promise<void> {
    this.cues = [];
    this.subText = '';
    // 自动：WebDAV 尝试同名外部字幕
    if (this.item.source === SourceType.WEBDAV && this.item.sourceBase !== '') {
      const src = this.lib.getSources()
        .find((s) => s.baseUrl === this.item.sourceBase);
      if (src) {
        const base = this.item.sourcePath.replace(/\.[^.]+$/, '');
        for (const ext of SUB_EXT_CANDIDATES) {
          const text = await WebDavClient.getText(src, base + ext);
          if (text !== '') {
            const parsed = SubtitleParser.parse(text);
            if (parsed && parsed.length > 0) {
              this.cues = parsed;
              this.subEnabled = true;
              this.subLabel = '同名字幕 ' + ext;
              return;
            }
          }
        }
      }
    }
  }

  private async pickSubtitleFile(): Promise<void> {
    try {
      const docPicker = new picker.DocumentViewPicker(getContext(this));
      const uris = await docPicker.select({
        maxSelectNumber: 1,
        fileSuffixFilters: ['字幕|.srt,.ssa,.ass,.vtt']
      });
      if (uris.length === 0) {
        return;
      }
      const text = await fileIo.readText(uris[0]);
      const parsed = SubtitleParser.parse(text);
      if (parsed && parsed.length > 0) {
        this.cues = parsed;
        this.subEnabled = true;
        this.subLabel = Formatters.nameOfUri(uris[0]);
        this.showInfo = false;
        promptAction.showToast({ message: `已加载 ${parsed.length} 条字幕` });
      } else {
        promptAction.showToast({ message: '字幕解析失败' });
      }
    } catch (e) {
      promptAction.showToast({ message: '选择字幕已取消' });
    }
  }

  private updateSubtitle(ms: number): void {
    if (!this.subEnabled || this.cues.length === 0) {
      if (this.subText !== '') {
        this.subText = '';
      }
      return;
    }
    const cue = SubtitleParser.cueAt(this.cues, ms);
    const t = cue !== null ? cue.text : '';
    if (t !== this.subText) {
      this.subText = t;
    }
  }

  // ---------------- 缩放 ----------------

  private zoomScale(): number {
    if (this.zoomIndex === 0 || this.zoomIndex === 1) {
      return 1;
    }
    if (this.zoomIndex === 2) {
      return 1.25;
    }
    if (this.zoomIndex === 3) {
      return 1.5;
    }
    return 2;
  }

  // ---------------- UI ----------------

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // 视频渲染面
      XComponent({ id: 'player', type: XComponentType.SURFACE, controller: this.xc })
        .onLoad(() => {
          const surfaceId = this.xc.getXComponentSurfaceId();
          this.ctrl.open(this.item, surfaceId, this.item.resumeMs).then(() => {
            this.scheduleHide();
          });
        })
        .scale({ x: this.zoomScale(), y: this.zoomScale() })
        .width('100%').height('100%')

      // 手势层
      Column()
        .width('100%').height('100%')
        .gesture(
          GestureGroup(GestureMode.Exclusive,
            // 双击优先（放最前，使单击延迟以让位双击）
            TapGesture({ count: 2 }).onAction(() => this.togglePlay()),
            TapGesture({ count: 1 }).onAction(() => {
              this.controlsVisible = !this.controlsVisible;
              if (this.controlsVisible) {
                this.scheduleHide();
              } else {
                this.clearHideTimer();
              }
            }),
            PanGesture({ direction: PanDirection.Horizontal })
              .onActionStart(() => {
                if (!this.settings.gestureSeek) {
                  return;
                }
                this.seeking = true;
                this.seekPreviewMs = this.currentMs;
                this.controlsVisible = true;
                this.clearHideTimer();
              })
              .onActionUpdate((event: GestureEvent) => {
                if (!this.settings.gestureSeek) {
                  return;
                }
                const deltaMs = (event.offsetX / this.screenW) * (this.settings.seekStepSec * 3 * 1000);
                this.seekPreviewMs = Math.max(0, Math.min(this.durationMs, this.currentMs + deltaMs));
              })
              .onActionEnd(() => {
                if (!this.settings.gestureSeek) {
                  return;
                }
                this.ctrl.seek(this.seekPreviewMs);
                this.currentMs = this.seekPreviewMs;
                this.seeking = false;
                this.scheduleHide();
              }),
            PanGesture({ direction: PanDirection.Vertical })
              .onActionStart((event: GestureEvent) => {
                const f = event.fingerList.length > 0 ? event.fingerList[0] : null;
                const x = f !== null ? f.globalX : this.screenW / 2;
                const isLeft = x < this.screenW / 2;
                if (isLeft && !this.settings.gestureBrightness) {
                  return;
                }
                if (!isLeft && !this.settings.gestureVolume) {
                  return;
                }
                this.gestureStartX = x;
                this.adjustMode = isLeft ? 2 : 1;
                this.controlsVisible = false;
                this.clearHideTimer();
                // 记录起始值
                if (this.adjustMode === 1) {
                  this.gestureStartVol = this.softVolume;
                  this.adjustValue = this.softVolume;
                } else {
                  this.gestureStartBright = 0.5;
                  this.adjustValue = 0.5;
                }
              })
              .onActionUpdate((event: GestureEvent) => {
                if (this.adjustMode === 0) {
                  return;
                }
                const delta = -event.offsetY / this.screenW; // 上滑增大
                if (this.adjustMode === 1) {
                  this.adjustVolume(delta * 3);
                } else {
                  this.adjustBrightness(delta * 2);
                }
              })
              .onActionEnd(() => {
                if (this.adjustMode !== 0) {
                  this.adjustMode = 0;
                  this.scheduleHide();
                }
              })
          )
        )

      // 字幕
      if (this.subEnabled && this.subText !== '') {
        Text(this.subText)
          .fontSize(this.settings.subtitleSize)
          .fontColor(this.subColor())
          .textAlign(TextAlign.Center)
          .maxLines(3)
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .backgroundColor(this.settings.subtitleBg ? '#000000AA' : Color.Transparent)
          .borderRadius(4)
          .position({ x: '10%', y: '78%' })
          .width('80%')
      }

      // 加载/状态
      if (this.stateText !== '' && this.errorMsg === '') {
        Column({ space: 10 }) {
          LoadingProgress().width(42).height(42).color($r('app.color.brand_primary'))
          Text(this.stateText).fontSize(13).fontColor('#FFFFFFAA')
        }
      }
      // 错误
      if (this.errorMsg !== '') {
        Column({ space: 10 }) {
          Text('⚠️').fontSize(38)
          Text(this.errorMsg).fontSize(14).fontColor('#FFFFFFCC').textAlign(TextAlign.Center)
          Button('返回').fontSize(13).height(34)
            .backgroundColor($r('app.color.bg_elevated'))
            .onClick(() => router.back())
        }
      }

      // 拖动 seek 预览
      if (this.seeking) {
        Column({ space: 4 }) {
          Text(Formatters.fmtClock(this.seekPreviewMs))
            .fontSize(26).fontWeight(FontWeight.Bold).fontColor('#fff')
          Text('/ ' + Formatters.fmtClock(this.durationMs))
            .fontSize(13).fontColor('#FFFFFF99')
        }
        .padding(16).backgroundColor('#000000AA').borderRadius(12)
      }

      // 音量/亮度 HUD
      if (this.adjustMode !== 0) {
        Column({ space: 8 }) {
          Text(this.adjustMode === 1 ? '🔊' : '☀️').fontSize(28)
          Progress({ value: Math.round(this.adjustValue * 100), total: 100, type: ProgressType.Linear })
            .width(160).color($r('app.color.brand_accent'))
          Text(Math.round(this.adjustValue * 100).toString() + '%').fontSize(12).fontColor('#FFFFFFCC')
        }
        .padding(20).backgroundColor('#000000AA').borderRadius(16)
      }

      // 控制层
      if (this.controlsVisible) {
        this.ControlLayer()
      }
    }
    .width('100%').height('100%')
    .backgroundColor(Color.Black)
    .bindSheet($$this.showInfo, this.InfoPanel(), {
      height: 520, dragBar: true, backgroundColor: $r('app.color.bg_card')
    })
  }

  // ---------------- 控制层 ----------------

  @Builder
  ControlLayer() {
    Column() {
      // 顶部
      Row({ space: 12 }) {
        Text('‹').fontSize(30).fontColor('#fff').padding({ left: 4, right: 8 })
          .onClick(() => router.back())
        Text(Formatters.displayTitle(this.item))
          .fontSize(15).fontColor('#fff')
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Text('⋯').fontSize(22).fontColor('#fff').padding(8)
          .onClick(() => { this.showInfo = true; })
      }
      .width('100%')
      .padding({ left: 12, right: 16, top: 10 })
      .linearGradient({ angle: 180, colors: [['#000000CC', 0], ['#00000000', 1]] })
      .height(64)

      Blank()

      // 中央
      Row({ space: 46 }) {
        Text('-' + this.settings.seekStepSec + 's').fontSize(14).fontColor('#FFFFFFCC')
          .onClick(() => { this.ctrl.seek(this.currentMs - this.settings.seekStepSec * 1000); this.scheduleHide(); })
        Text(this.playing ? '⏸' : '▶')
          .fontSize(46).fontColor('#fff').onClick(() => this.togglePlay())
        Text('+' + this.settings.seekStepSec + 's').fontSize(14).fontColor('#FFFFFFCC')
          .onClick(() => { this.ctrl.seek(this.currentMs + this.settings.seekStepSec * 1000); this.scheduleHide(); })
      }

      Blank()

      // 底部
      Column({ space: 6 }) {
        Row({ space: 10 }) {
          Text(Formatters.fmtClock(this.currentMs)).fontSize(11).fontColor('#fff')
          Slider({ value: this.currentMs, min: 0, max: Math.max(1, this.durationMs) })
            .layoutWeight(1)
            .selectedColor($r('app.color.brand_accent'))
            .trackColor('#FFFFFF33')
            .onChange((value: number, mode: SliderChangeMode) => {
              if (mode === SliderChangeMode.Begin) {
                this.seeking = true;
                this.clearHideTimer();
              }
              this.seekPreviewMs = value;
              if (mode === SliderChangeMode.End) {
                this.ctrl.seek(value);
                this.currentMs = value;
                this.seeking = false;
                this.scheduleHide();
              }
            })
          Text(Formatters.fmtClock(this.durationMs)).fontSize(11).fontColor('#fff')
        }
        .width('100%')
        // 副信息
        Row({ space: 10 }) {
          Text(SPEEDS[this.speedIndex] + '×').fontSize(11).fontColor('#FFFFFFCC')
          Text(ZOOM_LABELS[this.zoomIndex]).fontSize(11).fontColor('#FFFFFFCC')
          if (this.subEnabled) {
            Text('字幕:' + (this.subLabel !== '' ? this.subLabel : '开')).fontSize(11).fontColor('#FFFFFFCC')
          }
          if (this.audioTracks.length > 1) {
            Text('音轨:' + this.audioSelectedLabel()).fontSize(11).fontColor('#FFFFFFCC')
          }
          if (this.settings.loopCurrent) {
            Text('🔁循环').fontSize(11).fontColor('#FFFFFFCC')
          }
          Blank()
          Text(this.queuePosLabel()).fontSize(11).fontColor('#FFFFFF99')
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 14, top: 20 })
      .linearGradient({ angle: 0, colors: [['#000000CC', 0], ['#00000000', 1]] })
    }
    .width('100%').height('100%')
  }

  private audioSelectedLabel(): string {
    const t = this.audioTracks.find((x: TrackInfo) => x.index === this.audioSelected);
    return t !== undefined ? t.label : '默认';
  }

  private queuePosLabel(): string {
    if (this.queue.length <= 1) {
      return '';
    }
    return (this.qIndex + 1) + ' / ' + this.queue.length;
  }

  private subColor(): ResourceColor {
    const c = this.settings.subtitleColor;
    if (c === 1) {
      return '#FFE54B';
    }
    if (c === 2) {
      return '#5BE3FF';
    }
    if (c === 3) {
      return '#7CFF9B';
    }
    return '#FFFFFF';
  }

  // ---------------- Info 面板 ----------------

  @Builder
  InfoPanel() {
    Scroll() {
      Column({ space: 16 }) {
        Text('播放选项').fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).width('100%')

        // 倍速
        Column({ space: 8 }) {
          Text('倍速').fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(SPEEDS, (s: number, i: number) => {
              Text(s + '×')
                .fontSize(13).padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .borderRadius(16)
                .fontColor(this.speedIndex === i ? '#2A1205' : $r('app.color.text_primary'))
                .backgroundColor(this.speedIndex === i ? $r('app.color.brand_primary') : $r('app.color.bg_elevated'))
                .margin({ right: 8, bottom: 8 })
                .onClick(async () => {
                  this.speedIndex = i;
                  this.ctrl.setSpeed(s);
                  await this.store.update((x: AppSettings) => { x.defaultSpeed = s; });
                  this.settings = this.store.get();
                })
            }, (s: number) => s.toString())
          }.width('100%')
        }.width('100%')

        // 缩放
        Column({ space: 8 }) {
          Text('缩放').fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
          Row({ space: 8 }) {
            ForEach(ZOOM_LABELS, (label: string, i: number) => {
              Text(label)
                .fontSize(12).padding({ left: 10, right: 10, top: 7, bottom: 7 })
                .borderRadius(16)
                .fontColor(this.zoomIndex === i ? '#2A1205' : $r('app.color.text_primary'))
                .backgroundColor(this.zoomIndex === i ? $r('app.color.brand_primary') : $r('app.color.bg_elevated'))
                .onClick(() => {
                  this.zoomIndex = i;
                  this.ctrl.setZoom(i as ZoomMode);
                })
            }, (label: string) => label)
          }.width('100%')
        }.width('100%')

        // 音轨
        if (this.audioTracks.length > 1) {
          Column({ space: 8 }) {
            Text('音轨').fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
            Column() {
              ForEach(this.audioTracks, (t: TrackInfo) => {
                Row() {
                  Text(t.label !== '' ? t.label : ('音轨 ' + t.index)).fontSize(14)
                    .fontColor(this.audioSelected === t.index ? $r('app.color.brand_primary') : $r('app.color.text_primary'))
                    .layoutWeight(1)
                  if (this.audioSelected === t.index) {
                    Text('✓').fontSize(16).fontColor($r('app.color.brand_primary'))
                  }
                }.width('100%').padding({ top: 10, bottom: 10 })
                .onClick(() => {
                  this.audioSelected = t.index;
                  this.ctrl.selectAudio(t.index);
                })
              }, (t: TrackInfo) => t.index.toString())
            }
          }.width('100%')
        }

        // 字幕
        Column({ space: 8 }) {
          Text('字幕').fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
          Row() {
            Text(this.subEnabled ? '✓ 外部字幕' : '外部字幕').fontSize(14)
              .fontColor(this.subEnabled ? $r('app.color.brand_primary') : $r('app.color.text_primary'))
              .layoutWeight(1)
            if (this.subEnabled) {
              Text('关闭').fontSize(13).fontColor($r('app.color.text_secondary')).padding(6)
                .onClick(() => { this.subEnabled = false; this.subText = ''; })
            }
          }.width('100%')
          if (this.subEnabled && this.subLabel !== '') {
            Text('当前：' + this.subLabel).fontSize(11).fontColor($r('app.color.text_secondary'))
          }
          Button('选择字幕文件…').width('100%').height(40)
            .backgroundColor($r('app.color.bg_elevated')).fontColor($r('app.color.text_primary'))
            .onClick(() => this.pickSubtitleFile())
        }.width('100%')

        // 循环 / 连续
        Column({ space: 0 }) {
          Row() {
            Text('循环播放当前').fontSize(15).fontColor($r('app.color.text_primary')).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.settings.loopCurrent })
              .selectedColor($r('app.color.brand_primary'))
              .onChange(async (v: boolean) => {
                await this.store.update((x: AppSettings) => { x.loopCurrent = v; });
                this.settings = this.store.get();
                this.ctrl.setLoop(v);
              })
          }.width('100%').padding({ top: 6, bottom: 6 })
          Row() {
            Text('连续播放下一集').fontSize(15).fontColor($r('app.color.text_primary')).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.settings.continuousPlay })
              .selectedColor($r('app.color.brand_primary'))
              .onChange(async (v: boolean) => {
                await this.store.update((x: AppSettings) => { x.continuousPlay = v; });
                this.settings = this.store.get();
              })
          }.width('100%').padding({ top: 6, bottom: 6 })
        }.width('100%')

        // 文件信息
        Column({ space: 4 }) {
          Text('文件信息').fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
          Text(this.item.fileName !== '' ? this.item.fileName : Formatters.nameOfUri(this.item.uri))
            .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
          Text(Formatters.sourceLabel(this.item) + (Formatters.fmtSize(this.item.sizeBytes) !== ''
            ? ' · ' + Formatters.fmtSize(this.item.sizeBytes) : ''))
            .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        }.width('100%')
      }
      .width('100%')
      .padding(16)
    }
    .width('100%').height('100%')
    .scrollBar(BarState.Off)
  }
}
