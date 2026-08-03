/**
 * SettingsTab.ets - 设置页（Tab 3）
 *
 * 分组：播放行为 / 播放手势 / 字幕 / 合集管理 / 网络源 / 数据 / 关于。
 * 设置即时持久化（SettingsStore）。
 */
import { promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppSettings, Collection } from '../model/Models';
import { SettingsStore } from '../common/SettingsStore';
import { MediaLibrary } from '../common/MediaLibrary';

const TAG = 'Settings';
const SUB_COLORS: string[] = ['#FFFFFF', '#FFE54B', '#5BE3FF', '#7CFF9B'];
const SUB_COLOR_NAMES: string[] = ['白色', '黄色', '青色', '绿色'];
const HIDE_LABELS: string[] = ['3 秒', '5 秒', '10 秒', '从不'];

@Component
export struct SettingsTab {
  private store: SettingsStore = SettingsStore.getInstance();
  private lib: MediaLibrary = MediaLibrary.getInstance();

  @State private s: AppSettings = new AppSettings();
  @State private collections: Collection[] = [];

  // 弹层
  @State private showCollMgr: boolean = false;
  @State private showNewColl: boolean = false;
  @State private showTmdb: boolean = false;
  @State private showHideMs: boolean = false;
  @State private newCollName: string = '';
  @State private renameId: string = '';
  @State private renameName: string = '';
  @State private tmdbInput: string = '';

  aboutToAppear(): void {
    this.s = this.store.get();
    this.collections = this.lib.getCollections();
  }

  private async apply(mut: (x: AppSettings) => void): Promise<void> {
    await this.store.update(mut);
    this.s = this.store.get();
  }

  build() {
    Scroll() {
      Column({ space: 18 }) {
        this.GroupTitle('播放行为')
        this.ToggleRow('记住播放位置', '退出时保存进度，下次从断点续播', this.s.rememberPosition,
          (v: boolean) => { this.apply((x: AppSettings) => { x.rememberPosition = v; }); })
        this.ToggleRow('连续播放', '当前视频结束后自动播放队列下一集', this.s.continuousPlay,
          (v: boolean) => { this.apply((x: AppSettings) => { x.continuousPlay = v; }); })
        this.ToggleRow('循环播放当前', '单集循环（不进入下一集）', this.s.loopCurrent,
          (v: boolean) => { this.apply((x: AppSettings) => { x.loopCurrent = v; }); })
        this.ToggleRow('保持屏幕常亮', '播放时阻止自动锁屏', this.s.keepScreenOn,
          (v: boolean) => { this.apply((x: AppSettings) => { x.keepScreenOn = v; }); })
        this.NavRow('默认倍速', this.speedLabel(this.s.defaultSpeed), () => { /* 在播放器内设置 */ })
        this.NavRow('控制层自动隐藏', this.hideLabel(), () => { this.showHideMs = true; })

        this.GroupTitle('播放手势')
        this.ToggleRow('左右滑动快进/快退', `拖满全屏约 ±${this.s.seekStepSec * 3} 秒`, this.s.gestureSeek,
          (v: boolean) => { this.apply((x: AppSettings) => { x.gestureSeek = v; }); })
        this.ToggleRow('右侧上下滑调音量', '播放器右半屏垂直手势', this.s.gestureVolume,
          (v: boolean) => { this.apply((x: AppSettings) => { x.gestureVolume = v; }); })
        this.ToggleRow('左侧上下滑调亮度', '播放器左半屏垂直手势', this.s.gestureBrightness,
          (v: boolean) => { this.apply((x: AppSettings) => { x.gestureBrightness = v; }); })

        this.GroupTitle('字幕')
        this.NavRow('字幕字号', this.s.subtitleSize + ' pt', () => {
          const ns = this.s.subtitleSize >= 28 ? 12 : this.s.subtitleSize + 2;
          this.apply((x: AppSettings) => { x.subtitleSize = ns; });
        })
        this.NavRow('字幕颜色', SUB_COLOR_NAMES[this.s.subtitleColor], () => {
          const nc = (this.s.subtitleColor + 1) % SUB_COLOR_NAMES.length;
          this.apply((x: AppSettings) => { x.subtitleColor = nc; });
        })
        this.ToggleRow('字幕背景', '半透明黑色底', this.s.subtitleBg,
          (v: boolean) => { this.apply((x: AppSettings) => { x.subtitleBg = v; }); })

        this.GroupTitle('合集管理')
        this.NavRow('合集（' + this.collections.length + '）', '点击管理', () => { this.showCollMgr = true; })
        this.NavRow('＋ 新建合集', '', () => { this.newCollName = ''; this.showNewColl = true; })

        this.GroupTitle('元数据')
        this.NavRow('TMDB API Key', this.s.tmdbKey === '' ? '未设置（用本地海报）' : '已设置', () => {
          this.tmdbInput = this.s.tmdbKey; this.showTmdb = true;
        })
        Text('配置后可自动抓取电影/剧集海报与标题；不配置则使用本地生成的海报。Key 仅保存在本机。')
          .fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')

        this.GroupTitle('数据')
        this.NavRow('清空媒体库', '移除全部视频与进度', () => {
          this.lib.clearVideos().then(() => promptAction.showToast({ message: '媒体库已清空' }));
        })

        this.GroupTitle('关于')
        this.NavRow('版本', 'Infuse Player 1.0', () => {})
        this.NavRow('格式支持', 'MP4/MKV/MOV/WEBM/TS/M4V/M3U8 等', () => {})
        this.NavRow('说明',
          '受 HarmonyOS 能力限制，SMB/NFS/UPnP、Trakt/iCloud 同步、投屏、内嵌字幕渲染暂未支持。',
          () => {})
        Text('致敬 Firecore Infuse，本应用为 HarmonyOS 平台的本地/网络播放器实现。')
          .fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 40 })
    }
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .bindSheet($$this.showCollMgr, this.CollMgrSheet(), {
      height: 520, dragBar: true, backgroundColor: $r('app.color.bg_card')
    })
    .bindSheet($$this.showNewColl, this.NewCollSheet(), {
      height: 260, dragBar: true, backgroundColor: $r('app.color.bg_card')
    })
    .bindSheet($$this.showTmdb, this.TmdbSheet(), {
      height: 300, dragBar: true, backgroundColor: $r('app.color.bg_card')
    })
    .bindSheet($$this.showHideMs, this.HideSheet(), {
      height: 320, dragBar: true, backgroundColor: $r('app.color.bg_card')
    })
  }

  // ---------- 通用行 ----------
  @Builder
  GroupTitle(title: string) {
    Text(title).fontSize(13).fontColor($r('app.color.brand_primary'))
      .width('100%').margin({ top: 6 })
  }

  @Builder
  ToggleRow(title: string, sub: string, value: boolean, onChange: (v: boolean) => void) {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(title).fontSize(15).fontColor($r('app.color.text_primary'))
        if (sub !== '') {
          Text(sub).fontSize(11).fontColor($r('app.color.text_secondary'))
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: value })
        .selectedColor($r('app.color.brand_primary'))
        .onChange((v: boolean) => onChange(v))
    }
    .width('100%').padding(12).borderRadius(12).backgroundColor($r('app.color.bg_card'))
  }

  @Builder
  NavRow(title: string, value: string, onTap: () => void) {
    Row({ space: 12 }) {
      Text(title).fontSize(15).fontColor($r('app.color.text_primary')).layoutWeight(1)
      if (value !== '') {
        Text(value).fontSize(13).fontColor($r('app.color.text_secondary')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Text('›').fontSize(16).fontColor($r('app.color.text_secondary'))
    }
    .width('100%').padding(14).borderRadius(12).backgroundColor($r('app.color.bg_card'))
    .onClick(() => onTap())
  }

  // ---------- 合集管理 ----------
  @Builder
  CollMgrSheet() {
    Column({ space: 8 }) {
      Text('合集管理').fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%').margin({ top: 6 })
      if (this.collections.length === 0) {
        Text('暂无合集').fontSize(13).fontColor($r('app.color.text_secondary')).padding(20)
      } else {
        Scroll() {
          Column() {
            ForEach(this.collections, (c: Collection) => {
              Row({ space: 10 }) {
                Text('📁').fontSize(18)
                Text(c.name).fontSize(15).fontColor($r('app.color.text_primary')).layoutWeight(1)
                Text(c.videoIds.length.toString() + ' 部').fontSize(12).fontColor($r('app.color.text_secondary'))
                Text('改名').fontSize(13).fontColor($r('app.color.text_secondary')).padding(8)
                  .onClick(() => { this.renameId = c.id; this.renameName = c.name; this.showNewColl = true; })
                Text('删').fontSize(13).fontColor($r('app.color.text_secondary')).padding(8)
                  .onClick(() => {
                    this.lib.removeCollection(c.id).then(() => { this.collections = this.lib.getCollections(); });
                  })
              }.width('100%').padding({ top: 10, bottom: 10 })
            }, (c: Collection) => c.id)
          }
        }.layoutWeight(1).scrollBar(BarState.Off)
      }
    }
    .width('100%').height('100%').padding(16)
  }

  @Builder
  NewCollSheet() {
    Column({ space: 12 }) {
      Text(this.renameId !== '' ? '重命名合集' : '新建合集').fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).margin({ top: 8 }).width('100%')
      TextInput({ placeholder: '合集名称', text: $$this.renameName })
        .height(44).backgroundColor($r('app.color.bg_dark')).fontColor($r('app.color.text_primary'))
      Row({ space: 10 }) {
        Button('取消').layoutWeight(1).height(42)
          .backgroundColor($r('app.color.bg_elevated')).fontColor($r('app.color.text_primary'))
          .onClick(() => { this.showNewColl = false; this.renameId = ''; })
        Button('保存').layoutWeight(1).height(42)
          .backgroundColor($r('app.color.brand_primary')).fontColor('#2A1205')
          .onClick(async () => {
            if (this.renameId !== '') {
              await this.lib.renameCollection(this.renameId, this.renameName);
            } else {
              await this.lib.addCollection(this.renameName);
            }
            this.renameId = '';
            this.collections = this.lib.getCollections();
            this.showNewColl = false;
          })
      }.width('100%')
    }.width('100%').padding(16)
  }

  @Builder
  TmdbSheet() {
    Column({ space: 12 }) {
      Text('TMDB API Key').fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).margin({ top: 8 }).width('100%')
      TextInput({ placeholder: '在 themoviedb.org 注册获取', text: $$this.tmdbInput })
        .height(44).backgroundColor($r('app.color.bg_dark')).fontColor($r('app.color.text_primary'))
      Row({ space: 10 }) {
        Button('清除').layoutWeight(1).height(42)
          .backgroundColor($r('app.color.bg_elevated')).fontColor($r('app.color.text_primary'))
          .onClick(async () => { await this.apply((x: AppSettings) => { x.tmdbKey = ''; }); this.showTmdb = false; })
        Button('保存').layoutWeight(1).height(42)
          .backgroundColor($r('app.color.brand_primary')).fontColor('#2A1205')
          .onClick(async () => {
            await this.apply((x: AppSettings) => { x.tmdbKey = this.tmdbInput.trim(); });
            this.showTmdb = false;
          })
      }.width('100%')
    }.width('100%').padding(16)
  }

  @Builder
  HideSheet() {
    Column({ space: 4 }) {
      Text('控制层自动隐藏').fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%').margin({ top: 6, bottom: 8 })
      ForEach(HIDE_LABELS, (label: string, idx: number) => {
        Row() {
          Text(label).fontSize(15).fontColor(this.hideLabel() === label ? $r('app.color.brand_primary') : $r('app.color.text_primary'))
          Blank()
          if (this.hideLabel() === label) {
            Text('✓').fontSize(16).fontColor($r('app.color.brand_primary'))
          }
        }
        .width('100%').padding({ top: 12, bottom: 12 })
        .onClick(async () => {
          const ms = idx === 0 ? 3000 : idx === 1 ? 5000 : idx === 2 ? 10000 : 0;
          await this.apply((x: AppSettings) => { x.autoHideMs = ms; x.autoHideControls = ms > 0; });
          this.showHideMs = false;
        })
      }, (label: string) => label)
    }.width('100%').padding({ left: 16, right: 16, bottom: 16 })
  }

  // ---------- 工具 ----------
  private speedLabel(v: number): string {
    return v === 1 ? '1.0× 正常' : v + '×';
  }

  private hideLabel(): string {
    if (!this.s.autoHideControls || this.s.autoHideMs === 0) {
      return '从不';
    }
    if (this.s.autoHideMs <= 3000) {
      return '3 秒';
    }
    if (this.s.autoHideMs <= 5000) {
      return '5 秒';
    }
    return '10 秒';
  }

  refresh(): void {
    this.s = this.store.get();
    this.collections = this.lib.getCollections();
  }
}
