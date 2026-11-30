import { FrameCallback } from '@kit.ArkUI';
import { Game, GameState, TRACKS, TrackInfo } from '../game/Game';
import { TouchControls } from '../game/TouchControls';

/** 最小渲染间隔(ms)：90Hz 屏逐帧绘制，120Hz 屏隔帧绘制(约 60fps)，降低负载 */
const MIN_FRAME_MS: number = 10;

class LoopFrameCallback extends FrameCallback {
  private tick: (frameTimeNs: number) => void;

  constructor(tick: (frameTimeNs: number) => void) {
    super();
    this.tick = tick;
  }

  onFrame(frameTimeInNano: number): void {
    this.tick(frameTimeInNano);
  }
}

@Entry
@Component
struct Index {
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private game: Game = new Game();
  private canvasReady: boolean = false;
  private running: boolean = false;
  private framePending: boolean = false;
  private lastTick: number = 0;
  private frameCallback: LoopFrameCallback = new LoopFrameCallback((t: number): void => {
    this.onFrame(t);
  });
  @State uiState: number = GameState.MENU;
  @State selectedTrack: number = 0;
  @State resultRank: number = 1;
  @State resultTime: string = '';
  @State resultBest: string = '';

  aboutToDisappear(): void {
    this.running = false;
  }

  onPageShow(): void {
    if (this.canvasReady) {
      this.startLoop();
    }
  }

  /** 切到后台：自动暂停比赛并停止绘制，回来时停在暂停界面 */
  onPageHide(): void {
    this.running = false;
    this.game.pause();
    this.syncUiState();
  }

  /**
   * 游戏循环跟随屏幕刷新(vsync)驱动：每帧只画一次，窗口不可见时不会有帧回调。
   * 不能用 setInterval —— 后台或渲染跟不上时绘制指令会在 Canvas 里无限堆积，
   * 回到前台一次性回放会卡死主线程(THREAD_BLOCK_6S)。
   */
  private startLoop(): void {
    if (this.running) {
      return;
    }
    this.running = true;
    this.lastTick = 0;
    this.requestFrame();
  }

  private requestFrame(): void {
    if (this.framePending) {
      return;
    }
    this.framePending = true;
    this.getUIContext().postFrameCallback(this.frameCallback);
  }

  private onFrame(frameTimeNs: number): void {
    this.framePending = false;
    if (!this.running) {
      return;
    }
    const now: number = frameTimeNs / 1e6;
    if (this.lastTick > 0 && now - this.lastTick < MIN_FRAME_MS) {
      this.requestFrame();
      return;
    }
    let dt: number = this.lastTick > 0 ? (now - this.lastTick) / 1000 : 1 / 60;
    this.lastTick = now;
    if (dt > 0.05) {
      dt = 0.05;
    }
    this.game.update(dt);
    const w: number = this.ctx.width;
    const h: number = this.ctx.height;
    if (w > 0 && h > 0) {
      this.game.render(this.ctx, w, h);
    }
    this.syncUiState();
    this.requestFrame();
  }

  private syncUiState(): void {
    if (this.uiState !== this.game.state) {
      if (this.game.state === GameState.FINISHED) {
        this.resultRank = this.game.finalRank;
        this.resultTime = this.game.formatTime(this.game.raceTime);
        this.resultBest = this.game.formatTime(this.game.bestLapTime);
      }
      this.uiState = this.game.state;
    }
  }

  /**
   * 比赛按键画在 Canvas 上，这里把每根手指的按下/移动/抬起转交给 TouchControls 命中，
   * 这样多指同时操作、按住滑动换键都能正确处理。
   */
  private handleTouch(event: TouchEvent): void {
    const controls: TouchControls = this.game.controls;
    if (event.type === TouchType.Cancel) {
      controls.reset();
      return;
    }
    if (event.type === TouchType.Move) {
      for (const t of event.touches) {
        controls.pointerMove(t.id, t.x, t.y);
      }
      return;
    }
    const changed: TouchObject[] = event.changedTouches.length > 0 ? event.changedTouches : event.touches;
    for (const t of changed) {
      if (t.type === TouchType.Down) {
        controls.pointerDown(t.id, t.x, t.y);
      } else if (t.type === TouchType.Up) {
        controls.pointerUp(t.id, t.x, t.y);
      } else if (t.type === TouchType.Cancel) {
        controls.pointerCancel(t.id);
      }
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Canvas(this.ctx)
        .width('100%')
        .height('100%')
        .onReady(() => {
          this.canvasReady = true;
          this.startLoop();
        })
        .onTouch((event: TouchEvent) => {
          this.handleTouch(event);
        })

      // ---------- 主菜单 ----------
      if (this.uiState === GameState.MENU) {
        Column() {
          Text('3D 卡丁车')
            .fontSize(42)
            .fontWeight(FontWeight.Bold)
            .fontColor('#ffffff')
            .textShadow({ radius: 8, color: '#000000', offsetX: 2, offsetY: 2 })
          Text('KART RACING')
            .fontSize(14)
            .fontColor('#ffd700')
            .letterSpacing(6)
            .margin({ top: 4, bottom: 18 })

          Row({ space: 14 }) {
            ForEach(TRACKS, (item: TrackInfo, index: number) => {
              Column({ space: 6 }) {
                Text(item.name)
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.selectedTrack === index ? '#1a1a2e' : '#ffffff')
                Text(item.desc)
                  .fontSize(11)
                  .fontColor(this.selectedTrack === index ? '#333344' : '#bbbbcc')
                Text(`对手 x${item.aiCount}`)
                  .fontSize(11)
                  .fontColor(this.selectedTrack === index ? '#333344' : '#bbbbcc')
              }
              .width(150)
              .padding(14)
              .borderRadius(14)
              .backgroundColor(this.selectedTrack === index ? '#ffd700' : 'rgba(0,0,0,0.45)')
              .border({
                width: 2,
                color: this.selectedTrack === index ? '#ffffff' : 'rgba(255,255,255,0.25)'
              })
              .onClick(() => {
                this.selectedTrack = index;
              })
            }, (item: TrackInfo, index: number) => `${index}`)
          }

          Button('开始比赛')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor('#1a1a2e')
            .backgroundColor('#2ecc71')
            .width(200)
            .height(50)
            .margin({ top: 22 })
            .onClick(() => {
              this.game.startRace(this.selectedTrack);
            })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('rgba(10,10,30,0.35)')
      }

      // 比赛中的方向键、加速/刹车、暂停键由 Game 画在 Canvas 上，触摸见 handleTouch

      // ---------- 暂停 ----------
      if (this.uiState === GameState.PAUSED) {
        Column({ space: 18 }) {
          Text('暂停')
            .fontSize(36)
            .fontWeight(FontWeight.Bold)
            .fontColor('#ffffff')
          Button('继续比赛')
            .width(180)
            .backgroundColor('#2ecc71')
            .fontColor('#1a1a2e')
            .fontWeight(FontWeight.Bold)
            .onClick(() => {
              this.game.resume();
            })
          Button('返回主菜单')
            .width(180)
            .backgroundColor('#e63946')
            .fontColor('#ffffff')
            .onClick(() => {
              this.game.quitToMenu();
            })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('rgba(0,0,0,0.55)')
      }

      // ---------- 结算 ----------
      if (this.uiState === GameState.FINISHED) {
        Column({ space: 10 }) {
          Text(this.resultRank === 1 ? '🏆 冠军!' : `第 ${this.resultRank} 名`)
            .fontSize(40)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.resultRank === 1 ? '#ffd700' : '#ffffff')
          Text(`总用时  ${this.resultTime}`)
            .fontSize(20)
            .fontColor('#ffffff')
          Text(`最快圈  ${this.resultBest}`)
            .fontSize(20)
            .fontColor('#7CFC00')

          Row({ space: 16 }) {
            Button('再来一局')
              .backgroundColor('#2ecc71')
              .fontColor('#1a1a2e')
              .fontWeight(FontWeight.Bold)
              .onClick(() => {
                this.game.startRace(this.selectedTrack);
              })
            Button('返回主菜单')
              .backgroundColor('#4a4a6a')
              .fontColor('#ffffff')
              .onClick(() => {
                this.game.quitToMenu();
              })
          }
          .margin({ top: 16 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('rgba(0,0,0,0.6)')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
  }
}
