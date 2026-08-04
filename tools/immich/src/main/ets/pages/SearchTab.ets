/**
 * SearchTab.ets - 搜索 + Explore + 你的活动
 *
 * 顶部搜索框（智能 CLIP 搜索）。
 * 中部 Explore 分类横向条带（Places / Videos / Favorites / Landscape 等）。
 * 底部「你的活动」入口（最近添加 / 收藏 / 视频）。
 */
import { router, promptAction } from '@kit.ArkUI';
import { ImmichApi } from '../network/ImmichApi';
import { Theme } from '../common/Theme';
import { ThumbnailLoader } from '../common/ThumbnailLoader';
import { AssetResponseDto, AssetViewerParams, ExploreCategory, ThumbnailSize } from '../model/Models';
import { ExploreStrip } from './components/ExploreStrip';
import { AssetTile } from './components/AssetTile';

interface ActivityEntry {
  label: string;
  icon: string;
  filter: Record<string, Object>;
}

@Component
export struct SearchTab {
  @State private query: string = '';
  @State private searching: boolean = false;
  @State private searchResults: AssetResponseDto[] = [];
  @State private showResults: boolean = false;
  @State private categories: ExploreCategory[] = [];
  @State private exploreLoading: boolean = true;

  private activities: ActivityEntry[] = [];

  async aboutToAppear(): Promise<void> {
    this.activities = this.buildActivities();
    await this.loadExplore();
  }

  private buildActivities(): ActivityEntry[] {
    const empty: Record<string, Object> = {};
    const fav: Record<string, Object> = {};
    fav['isFavorite'] = true;
    const vid: Record<string, Object> = {};
    vid['type'] = 'VIDEO';
    const a: ActivityEntry = { label: '最近添加', icon: '🕐', filter: empty };
    const b: ActivityEntry = { label: '收藏', icon: '★', filter: fav };
    const c: ActivityEntry = { label: '视频', icon: '🎬', filter: vid };
    return [a, b, c];
  }

  private async loadExplore(): Promise<void> {
    this.exploreLoading = true;
    const res = await ImmichApi.getInstance().getExplore();
    this.exploreLoading = false;
    if (res.ok && res.data !== null) {
      this.categories = res.data;
    }
  }

  private async runSearch(): Promise<void> {
    const q = this.query.trim();
    if (q === '') {
      this.showResults = false;
      this.searchResults = [];
      return;
    }
    this.searching = true;
    this.showResults = true;
    const res = await ImmichApi.getInstance().searchSmart(q);
    this.searching = false;
    if (res.ok && res.data !== null) {
      this.searchResults = res.data;
    } else {
      promptAction.showToast({ message: res.error });
      this.searchResults = [];
    }
  }

  private openAsset(asset: AssetResponseDto, ids: string[]): void {
    const params = new AssetViewerParams();
    params.assetId = asset.id;
    params.assetIds = ids;
    params.source = 'search';
    router.pushUrl({ url: 'pages/AssetViewerPage', params: params });
  }

  private openActivity(entry: ActivityEntry): void {
    // 用元数据搜索打开结果页（简化为搜索框注入并立即执行）
    this.query = '';
    this.showResults = false;
    // 收藏 / 视频走 metadata 搜索
    this.runMetadataSearch(entry);
  }

  private async runMetadataSearch(entry: ActivityEntry): Promise<void> {
    this.searching = true;
    this.showResults = true;
    const res = await ImmichApi.getInstance().searchMetadata(entry.filter);
    this.searching = false;
    if (res.ok && res.data !== null) {
      this.searchResults = res.data;
      this.query = entry.label;
    } else {
      promptAction.showToast({ message: res.error });
    }
  }

  private clearSearch(): void {
    this.query = '';
    this.showResults = false;
    this.searchResults = [];
  }

  build() {
    Column() {
      this.SearchBar()
      if (this.showResults) {
        this.ResultsView()
      } else {
        Scroll() {
          Column() {
            // 你的活动
            this.ActivitySection()
            // Explore 分类
            this.ExploreSection()
          }
          .width('100%')
          .padding({ bottom: 16 })
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.BLACK)
  }

  @Builder
  SearchBar() {
    Row({ space: 10 }) {
      Row({ space: 8 }) {
        Text('🔍').fontSize(16).opacity(0.6)
        TextInput({ placeholder: '搜索人物、地点、事物', text: this.query })
          .backgroundColor(Color.Transparent)
          .fontColor(Theme.TEXT)
          .layoutWeight(1)
          .onChange((v: string) => { this.query = v; })
          .onSubmit(() => this.runSearch())
      }
      .layoutWeight(1)
      .height(40)
      .padding({ left: 12, right: 12 })
      .borderRadius(20)
      .backgroundColor(Theme.CARD)
      if (this.showResults) {
        Text('取消').fontSize(14).fontColor(Theme.BRAND)
          .onClick(() => this.clearSearch())
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 10 })
  }

  @Builder
  ActivitySection() {
    Column({ space: 12 }) {
      Text('你的活动')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(Theme.TEXT)
        .width('100%')
        .padding({ left: 16, top: 8 })

      Row({ space: 0 }) {
        ForEach(this.activities, (entry: ActivityEntry) => {
          Column({ space: 6 }) {
            Stack({ alignContent: Alignment.Center }) {
              Text(entry.icon).fontSize(22)
            }
            .width(52)
            .height(52)
            .borderRadius(26)
            .backgroundColor(Theme.CARD)
            Text(entry.label)
              .fontSize(11)
              .fontColor(Theme.TEXT_SECONDARY)
          }
          .layoutWeight(1)
          .onClick(() => this.openActivity(entry))
        }, (entry: ActivityEntry) => entry.label)
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
    }
    .width('100%')
    .margin({ bottom: 24 })
  }

  @Builder
  ExploreSection() {
    Column({ space: 0 }) {
      if (this.exploreLoading) {
        Row() {
          LoadingProgress().width(24).height(24).color(Theme.BRAND)
          Text('加载分类...').fontSize(13).fontColor(Theme.TEXT_SECONDARY).margin({ left: 8 })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 20, bottom: 20 })
      } else if (this.categories.length === 0) {
        Column({ space: 6 }) {
          Text('🧭').fontSize(40)
          Text('暂无分类数据').fontSize(13).fontColor(Theme.TEXT_TERTIARY)
        }
        .width('100%')
        .padding({ top: 20, bottom: 20 })
        .alignItems(HorizontalAlign.Center)
      } else {
        ForEach(this.categories, (cat: ExploreCategory) => {
          ExploreStrip({
            category: cat,
            onTapAsset: (assetId: string, ids: string[]) => {
              // 找到完整 asset 对象
              const dummy = new AssetResponseDto();
              dummy.id = assetId;
              this.openAsset(dummy, ids);
            },
            onTapHeader: (c: ExploreCategory) => {
              this.query = c.label;
              this.runSearch();
            }
          })
        }, (cat: ExploreCategory) => cat.label + cat.sets.length)
      }
    }
    .width('100%')
  }

  @Builder
  ResultsView() {
    if (this.searching) {
      Column({ space: 12 }) {
        LoadingProgress().width(40).height(40).color(Theme.BRAND)
        Text('搜索中...').fontSize(13).fontColor(Theme.TEXT_SECONDARY)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.searchResults.length === 0) {
      Column({ space: 8 }) {
        Text('🔍').fontSize(48)
        Text('没有找到结果').fontSize(14).fontColor(Theme.TEXT_SECONDARY)
        Text('试试其他关键词').fontSize(12).fontColor(Theme.TEXT_TERTIARY)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else {
      Column({ space: 6 }) {
        Text(`结果 ${this.searchResults.length} 项`)
          .fontSize(12)
          .fontColor(Theme.TEXT_SECONDARY)
          .width('100%')
          .padding({ left: 16, top: 4 })
        Scroll() {
          Grid() {
            ForEach(this.searchResults, (asset: AssetResponseDto) => {
              GridItem() {
                Stack() {
                  AssetTile({
                    asset: asset,
                    selected: false,
                    selectionMode: false,
                    thumbSize: ThumbnailSize.THUMBNAIL
                  })
                }
                .width('100%')
                .aspectRatio(1)
              }
              .onClick(() => this.openAsset(asset, this.searchResults.map((a: AssetResponseDto) => a.id)))
            }, (asset: AssetResponseDto) => asset.id)
          }
          .columnsTemplate(`repeat(${Theme.GRID_COLUMNS}, 1fr)`)
          .columnsGap(Theme.GRID_GAP)
          .rowsGap(Theme.GRID_GAP)
          .padding({ left: 2, right: 2 })
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
      }
      .layoutWeight(1)
      .width('100%')
    }
  }
}
