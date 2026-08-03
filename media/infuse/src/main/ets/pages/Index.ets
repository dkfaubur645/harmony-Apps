/**
 * Index.ets - 主页面
 *
 * 底部三标签：媒体库 / 浏览 / 设置；顶栏含搜索。
 * 各标签内容由独立组件渲染；播放统一通过 router 跳 PlayerPage。
 */
import { common } from '@kit.AbilityKit';
import { router } from '@kit.ArkUI';
import { VideoItem, WebDavSource, Collection, PlayParams, LibraryFilter, LibrarySort } from '../model/Models';
import { MediaLibrary } from '../common/MediaLibrary';
import { SettingsStore } from '../common/SettingsStore';
import { HomeTab } from './HomeTab';
import { BrowseTab } from './BrowseTab';
import { SettingsTab } from './SettingsTab';
import { Formatters } from './components/Formatters';
import { PosterCard } from './components/PosterCard';

@Component
@Entry
struct Index {
  private lib: MediaLibrary = MediaLibrary.getInstance();

  @State private activeTab: number = 0; // 0 媒体库 / 1 浏览 / 2 设置
  @State private videos: VideoItem[] = [];
  @State private sources: WebDavSource[] = [];
  @State private collections: Collection[] = [];
  @State private showSearch: boolean = false;
  @State private searchKeyword: string = '';
  @State private searchResults: VideoItem[] = [];

  // 子组件共享状态（顶栏按钮驱动）
  @State private filter: LibraryFilter = LibraryFilter.ALL;
  @State private sort: LibrarySort = LibrarySort.RECENT_ADDED;
  @State private showAddSource: boolean = false;
  @State private showAddUrl: boolean = false;
  @State private importTick: number = 0;

  async aboutToAppear(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    await this.lib.init(context);
    await SettingsStore.getInstance().init(context);
    this.reload();
  }

  onPageShow(): void {
    this.reload();
  }

  reload(): void {
    this.videos = this.lib.getVideos();
    this.sources = this.lib.getSources();
    this.collections = this.lib.getCollections();
  }

  private launchPlay(item: VideoItem, queue: VideoItem[], index: number): void {
    const params: PlayParams = new PlayParams();
    params.item = item;
    params.queue = queue.length > 0 ? queue : [item];
    params.queueIndex = index;
    router.pushUrl({ url: 'pages/PlayerPage', params: params });
  }

  private runSearch(kw: string): void {
    this.searchKeyword = kw;
    this.searchResults = this.lib.search(kw);
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Column() {
        this.TopBar()
        // 内容区
        Column() {
          if (this.activeTab === 0) {
            HomeTab({
              videos: this.videos,
              collections: this.collections,
              filter: $filter,
              sort: $sort,
              onPlay: (item: VideoItem, q: VideoItem[], i: number) => this.launchPlay(item, q, i)
            })
          } else if (this.activeTab === 1) {
            BrowseTab({
              sources: this.sources,
              showAddSource: $showAddSource,
              showAddUrl: $showAddUrl,
              importTick: $importTick,
              onPlay: (item: VideoItem, q: VideoItem[], i: number) => this.launchPlay(item, q, i),
              onChange: () => this.reload()
            })
          } else {
            SettingsTab()
          }
        }
        .layoutWeight(1)
        .width('100%')
        this.BottomBar()
      }
      .width('100%').height('100%')

      // 搜索覆盖层
      if (this.showSearch) {
        this.SearchOverlay()
      }
    }
    .width('100%').height('100%')
    .backgroundColor($r('app.color.bg_dark'))
  }

  // ---------- 顶栏 ----------
  @Builder
  TopBar() {
    Row({ space: 10 }) {
      Text('Infuse').fontSize(24).fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.brand_primary'))
      Text('Player').fontSize(24).fontWeight(FontWeight.Lighter)
        .fontColor($r('app.color.text_primary'))
      Blank()
      Text('🔍').fontSize(20).padding(6)
        .onClick(() => { this.searchKeyword = ''; this.searchResults = []; this.showSearch = true; })
      // 当前 tab 的动作按钮
      if (this.activeTab === 0) {
        Text('筛选').fontSize(13).padding(6).fontColor($r('app.color.text_primary'))
          .onClick(() => { /* HomeTab 内部 showFilter 由长按/无；筛选/排序直接切默认值循环 */ this.cycleFilter(); })
        Text('排序').fontSize(13).padding(6).fontColor($r('app.color.text_primary'))
          .onClick(() => this.cycleSort())
      } else if (this.activeTab === 1) {
        Text('＋直链').fontSize(13).padding(6).fontColor($r('app.color.text_primary'))
          .onClick(() => { this.showAddUrl = true; })
        Text('＋源').fontSize(13).padding(6).fontColor($r('app.color.text_primary'))
          .onClick(() => { this.showAddSource = true; })
        Text('导入').fontSize(13).padding({ left: 8, right: 8, top: 6, bottom: 6 })
          .backgroundColor($r('app.color.brand_primary')).fontColor('#2A1205').borderRadius(6)
          .onClick(() => { this.importTick++; })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 8 })
  }

  /** 筛选在 7 个值之间循环切换（顶栏快捷） */
  private cycleFilter(): void {
    this.filter = ((this.filter + 1) % 7) as LibraryFilter;
  }

  /** 排序在 4 个值之间循环切换 */
  private cycleSort(): void {
    this.sort = ((this.sort + 1) % 4) as LibrarySort;
  }

  // ---------- 底部 Tab ----------
  @Builder
  BottomBar() {
    Row({ space: 0 }) {
      this.TabItem('媒体库', '🎬', 0)
      this.TabItem('浏览', '📁', 1)
      this.TabItem('设置', '⚙️', 2)
    }
    .width('100%')
    .height(60)
    .backgroundColor($r('app.color.bg_card'))
    .border({ width: { top: 0.5 }, color: '#FFFFFF14' })
  }

  @Builder
  TabItem(label: string, icon: string, idx: number) {
    Column({ space: 3 }) {
      Text(icon).fontSize(20)
        .opacity(this.activeTab === idx ? 1 : 0.5)
      Text(label).fontSize(11)
        .fontColor(this.activeTab === idx ? $r('app.color.brand_primary') : $r('app.color.text_secondary'))
        .fontWeight(this.activeTab === idx ? FontWeight.Medium : FontWeight.Normal)
    }
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .onClick(() => { this.activeTab = idx; })
  }

  // ---------- 搜索覆盖层 ----------
  @Builder
  SearchOverlay() {
    Column() {
      // 搜索输入框
      Row({ space: 10 }) {
        Row({ space: 8 }) {
          Text('🔍').fontSize(16).opacity(0.6)
          TextInput({ placeholder: '搜索片名 / 文件名', text: this.searchKeyword })
            .backgroundColor(Color.Transparent)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
            .onChange((v: string) => this.runSearch(v))
        }
        .layoutWeight(1)
        .height(40)
        .padding({ left: 12, right: 12 })
        .borderRadius(20)
        .backgroundColor($r('app.color.bg_elevated'))
        Text('取消').fontSize(14).fontColor($r('app.color.text_primary'))
          .onClick(() => { this.showSearch = false; })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 12 })

      // 结果
      if (this.searchKeyword.trim() === '') {
        Column({ space: 8 }) {
          Text('🔎').fontSize(40).margin({ top: 80 })
          Text('输入关键词搜索你的媒体库').fontSize(13).fontColor($r('app.color.text_secondary'))
        }.width('100%')
      } else if (this.searchResults.length === 0) {
        Column({ space: 8 }) {
          Text('😕').fontSize(40).margin({ top: 80 })
          Text('没有找到「' + this.searchKeyword + '」').fontSize(13).fontColor($r('app.color.text_secondary'))
        }.width('100%')
      } else {
        Scroll() {
          Column({ space: 10 }) {
            Text('结果 ' + this.searchResults.length + ' 项').fontSize(12)
              .fontColor($r('app.color.text_secondary')).width('100%')
            ForEach(this.searchResults, (v: VideoItem) => {
              Row({ space: 12 }) {
                PosterCard({ item: v, cardWidth: 56 })
                Column({ space: 3 }) {
                  Text(Formatters.displayTitle(v)).fontSize(15).fontColor($r('app.color.text_primary'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(Formatters.sourceLabel(v) + ' · ' + Formatters.nameOfUri(v.uri))
                    .fontSize(11).fontColor($r('app.color.text_secondary'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              }
              .width('100%').padding(8).borderRadius(10).backgroundColor($r('app.color.bg_card'))
              .onClick(() => {
                this.showSearch = false;
                this.launchPlay(v, this.searchResults, this.searchResults.findIndex((x: VideoItem) => x.id === v.id));
              })
            }, (v: VideoItem) => v.id)
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 24 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
    }
    .width('100%').height('100%')
    .backgroundColor($r('app.color.bg_dark'))
  }
}
