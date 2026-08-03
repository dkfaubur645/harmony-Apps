/**
 * HomeTab.ets - 媒体库主页（Tab 1）
 *
 * 分区：合集横滑 / 继续观看横滑 / 最近添加横滑 / 全部视频海报墙。
 * 顶栏工具（筛选 / 排序 / 添加）由 Index 提供，本组件负责内容与筛选/排序弹层。
 */
import { VideoItem, Collection, LibraryFilter, LibrarySort } from '../model/Models';
import { MediaLibrary } from '../common/MediaLibrary';
import { display } from '@kit.ArkUI';
import { Formatters } from './components/Formatters';
import { PosterCard, VideoRowCard } from './components/PosterCard';

const FILTER_LABELS: string[] = ['全部', '未看完', '已看完', '收藏', '本地', '直链', 'WebDAV'];
const SORT_LABELS: string[] = ['最近添加', '最近播放', '标题', '时长'];

@Component
export struct HomeTab {
  private lib: MediaLibrary = MediaLibrary.getInstance();

  @Prop videos: VideoItem[];
  @Prop collections: Collection[];
  // 筛选/排序状态由父组件 Index 驱动（顶栏按钮）
  @Link filter: LibraryFilter;
  @Link sort: LibrarySort;

  // 播放回调
  onPlay: (item: VideoItem, queue: VideoItem[], index: number) => void =
    (item: VideoItem, q: VideoItem[], i: number) => {};

  // 弹层
  @State private showFilter: boolean = false;
  @State private showSort: boolean = false;
  @State private showAction: boolean = false;
  @State private actionItem: VideoItem = new VideoItem();
  @State private showCollection: boolean = false;
  @State private viewingCollection: Collection = new Collection();
  @State private showCollPicker: boolean = false;

  private get filtered(): VideoItem[] {
    return this.lib.query(this.filter, this.sort);
  }
  private get continueList(): VideoItem[] {
    return this.lib.getContinueWatching();
  }
  private get recentList(): VideoItem[] {
    return this.lib.getRecentlyAdded(12);
  }
  private get favorites(): VideoItem[] {
    return this.lib.getFavorites();
  }

  build() {
    Column() {
      if (this.videos.length === 0) {
        this.EmptyState()
      } else {
        Scroll() {
          Column({ space: 22 }) {
            // 合集
            if (this.collections.length > 0) {
              this.SectionRow('合集', this.collections.length.toString(), () => {})
              this.CollectionsRow()
            }
            // 继续观看
            if (this.continueList.length > 0) {
              this.SectionRow('继续观看', '', () => {})
              this.HorizontalPosters(this.continueList, 130)
            }
            // 最近添加
            if (this.recentList.length > 0 && this.filter === LibraryFilter.ALL) {
              this.SectionRow('最近添加', '', () => {})
              this.HorizontalPosters(this.recentList, 130)
            }
            // 收藏
            if (this.favorites.length > 0 && this.filter === LibraryFilter.ALL) {
              this.SectionRow('收藏', '', () => {})
              this.HorizontalPosters(this.favorites, 130)
            }
            // 全部
            this.SectionRow('全部视频', this.filtered.length.toString() + ' 个', () => {})
            this.PosterGrid()
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 40 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showFilter, this.FilterSheet(), {
      height: 380, dragBar: true, backgroundColor: $r('app.color.bg_card')
    })
    .bindSheet($$this.showSort, this.SortSheet(), {
      height: 300, dragBar: true, backgroundColor: $r('app.color.bg_card')
    })
    .bindSheet($$this.showAction, this.ActionSheet(), {
      height: 300, dragBar: true, backgroundColor: $r('app.color.bg_card')
    })
    .bindSheet($$this.showCollection, this.CollectionDetailSheet(), {
      height: 560, dragBar: true, backgroundColor: $r('app.color.bg_card')
    })
    .bindSheet($$this.showCollPicker, this.CollPickerSheet(), {
      height: 460, dragBar: true, backgroundColor: $r('app.color.bg_card')
    })
  }

  // ---------- 长按菜单 ----------
  @Builder
  ContextMenu(v: VideoItem) {
    Menu() {
      MenuItem({ content: '更多操作' })
        .onClick(() => { this.actionItem = v; this.showAction = true; })
    }
  }

  // ---------- 区块标题 ----------
  @Builder
  SectionRow(title: string, sub: string, onMore: () => void) {
    Row() {
      Text(title).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Blank()
      Text(sub).fontSize(12).fontColor($r('app.color.text_secondary'))
    }
    .width('100%')
  }

  // ---------- 横滑海报 ----------
  @Builder
  HorizontalPosters(list: VideoItem[], w: number) {
    Scroll() {
      Row({ space: 10 }) {
        ForEach(list, (v: VideoItem) => {
          Column() {
            PosterCard({ item: v, cardWidth: w })
          }
          .onClick(() => this.playItem(v))
          .bindContextMenu(this.ContextMenu(v), ResponseType.LongPress)
        }, (v: VideoItem) => v.id)
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  // ---------- 海报墙网格 ----------
  @Builder
  PosterGrid() {
    if (this.filtered.length === 0) {
      Column({ space: 8 }) {
        Text('🔍').fontSize(40)
        Text('当前筛选下没有视频').fontSize(13).fontColor($r('app.color.text_secondary'))
      }
      .width('100%').padding({ top: 30, bottom: 30 })
    } else {
      Grid() {
        ForEach(this.filtered, (v: VideoItem) => {
          GridItem() {
            Column() {
              PosterCard({ item: v, cardWidth: this.gridCardWidth() })
            }
            .onClick(() => this.playItem(v))
          }
        }, (v: VideoItem) => v.id)
      }
      .columnsTemplate('1fr 1fr 1fr')
      .columnsGap(12)
      .rowsGap(16)
      .width('100%')
      .height(this.gridTotalHeight())
    }
  }

  /** 海报墙每张卡片宽度 vp（屏宽 - 左右各16 padding - 2 个 12 gap，3 列） */
  private gridCardWidth(): number {
    return Math.floor((this.screenWidth() - 16 * 2 - 12 * 2) / 3);
  }

  /** 海报墙总高度：行数 × (卡片高 + 标题) + 间隙 */
  private gridTotalHeight(): number {
    const cols = 3;
    const rows = Math.ceil(this.filtered.length / cols);
    const cardH = this.gridCardWidth() * 1.5 + 32; // 海报 + 标题两行
    return rows * cardH + (rows - 1) * 16;
  }

  private screenWidth(): number {
    try {
      const d = display.getDefaultDisplaySync();
      return d.width / d.densityPixels;
    } catch (e) {
      return 360;
    }
  }

  // ---------- 合集行 ----------
  @Builder
  CollectionsRow() {
    Scroll() {
      Row({ space: 10 }) {
        ForEach(this.collections, (c: Collection) => {
          Column({ space: 4 }) {
            Stack({ alignContent: Alignment.Center }) {
              Column()
                .width(130).height(195).borderRadius(12)
                .linearGradient({
                  angle: 135,
                  colors: [['#42275A', 0], ['#734B6D', 1]]
                })
              Column({ space: 4 }) {
                Text('📁').fontSize(28)
                Text(c.videoIds.length.toString() + ' 部').fontSize(11).fontColor('#FFFFFFCC')
              }
            }
            Text(c.name).fontSize(12).fontColor($r('app.color.text_primary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width(130)
          }
          .onClick(() => {
            this.viewingCollection = c;
            this.showCollection = true;
          })
        }, (c: Collection) => c.id)
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  // ---------- 合集详情弹层 ----------
  @Builder
  CollectionDetailSheet() {
    Column({ space: 12 }) {
      Text(this.viewingCollection.name).fontSize(17).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      if (this.lib.collectionVideos(this.viewingCollection.id).length === 0) {
        Text('合集中暂无视频，在视频上长按或菜单加入。')
          .fontSize(13).fontColor($r('app.color.text_secondary')).padding(20)
      } else {
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.lib.collectionVideos(this.viewingCollection.id), (v: VideoItem) => {
              VideoRowCard({ item: v })
                .onClick(() => { this.showCollection = false; this.playItem(v); })
            }, (v: VideoItem) => v.id)
          }
        }
        .layoutWeight(1).scrollBar(BarState.Off)
      }
    }
    .width('100%').height('100%').padding(16)
  }

  // ---------- 空态 ----------
  @Builder
  EmptyState() {
    Column({ space: 12 }) {
      Text('🎬').fontSize(54)
      Text('媒体库还是空的').fontSize(16).fontColor($r('app.color.text_primary'))
      Text('切到「浏览」导入本地视频、添加直链或连接 WebDAV 网络源')
        .fontSize(12).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
        .width('80%')
    }
    .width('100%').height('100%')
    .justifyContent(FlexAlign.Center)
  }

  // ---------- 筛选弹层 ----------
  @Builder
  FilterSheet() {
    Column({ space: 4 }) {
      Text('筛选').fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%').margin({ top: 6, bottom: 8 })
      ForEach(FILTER_LABELS, (label: string, idx: number) => {
        Row() {
          Text(label).fontSize(15).fontColor(this.filter === idx ? $r('app.color.brand_primary') : $r('app.color.text_primary'))
          Blank()
          if (this.filter === idx) {
            Text('✓').fontSize(16).fontColor($r('app.color.brand_primary'))
          }
        }
        .width('100%').padding({ top: 12, bottom: 12 })
        .onClick(() => { this.filter = idx as LibraryFilter; this.showFilter = false; })
      }, (label: string) => label)
    }
    .width('100%').padding({ left: 16, right: 16, bottom: 16 })
  }

  // ---------- 排序弹层 ----------
  @Builder
  SortSheet() {
    Column({ space: 4 }) {
      Text('排序').fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%').margin({ top: 6, bottom: 8 })
      ForEach(SORT_LABELS, (label: string, idx: number) => {
        Row() {
          Text(label).fontSize(15).fontColor(this.sort === idx ? $r('app.color.brand_primary') : $r('app.color.text_primary'))
          Blank()
          if (this.sort === idx) {
            Text('✓').fontSize(16).fontColor($r('app.color.brand_primary'))
          }
        }
        .width('100%').padding({ top: 12, bottom: 12 })
        .onClick(() => { this.sort = idx as LibrarySort; this.showSort = false; })
      }, (label: string) => label)
    }
    .width('100%').padding({ left: 16, right: 16, bottom: 16 })
  }

  // ---------- 单条操作弹层 ----------
  @Builder
  ActionSheet() {
    Column({ space: 0 }) {
      Text(Formatters.displayTitle(this.actionItem)).fontSize(14).fontColor($r('app.color.text_secondary'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').padding({ top: 8, bottom: 8 })
      this.ActionRow('立即播放', () => { this.showAction = false; this.playItem(this.actionItem); })
      this.ActionRow(this.actionItem.favorite ? '取消收藏' : '加入收藏', async () => {
        await this.lib.toggleFavorite(this.actionItem.id);
        this.actionItem.favorite = !this.actionItem.favorite;
        this.showAction = false;
      })
      this.ActionRow('加入合集…', () => { this.showAction = false; this.showCollPicker = true; })
      this.ActionRow('从媒体库移除', () => {
        this.lib.removeVideo(this.actionItem.id).then(() => { this.showAction = false; });
      })
    }
    .width('100%').padding({ left: 16, right: 16, bottom: 16 })
  }

  @Builder
  ActionRow(label: string, onTap: () => void) {
    Row() {
      Text(label).fontSize(15).fontColor($r('app.color.text_primary'))
      Blank()
      Text('›').fontSize(16).fontColor($r('app.color.text_secondary'))
    }
    .width('100%').padding({ top: 14, bottom: 14 })
    .onClick(() => onTap())
  }

  // ---------- 选择合集弹层 ----------
  @Builder
  CollPickerSheet() {
    Column({ space: 4 }) {
      Text('加入合集').fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%').margin({ top: 6, bottom: 8 })
      if (this.collections.length === 0) {
        Text('还没有合集，去「设置 → 合集管理」创建一个吧。')
          .fontSize(13).fontColor($r('app.color.text_secondary')).padding(20)
      } else {
        Scroll() {
          Column() {
            ForEach(this.collections, (c: Collection) => {
              Row() {
                Text('📁').fontSize(18).margin({ right: 10 })
                Text(c.name).fontSize(15).fontColor($r('app.color.text_primary')).layoutWeight(1)
                Text(c.videoIds.length.toString()).fontSize(12).fontColor($r('app.color.text_secondary'))
              }
              .width('100%').padding({ top: 12, bottom: 12 })
              .onClick(() => {
                this.lib.toggleInCollection(c.id, this.actionItem.id).then(() => { this.showCollPicker = false; });
              })
            }, (c: Collection) => c.id)
          }
        }
        .layoutWeight(1).scrollBar(BarState.Off)
      }
    }
    .width('100%').height('100%').padding({ left: 16, right: 16, bottom: 16 })
  }

  // ---------- 行为 ----------
  private playItem(v: VideoItem): void {
    // 连续播放队列 = 当前筛选结果
    const queue = this.filtered;
    const idx = queue.findIndex((x: VideoItem) => x.id === v.id);
    this.onPlay(v, queue, idx >= 0 ? idx : 0);
  }

  /** filter/sort 已是 @Link，父组件直接赋值即可生效，无需方法 */
}
