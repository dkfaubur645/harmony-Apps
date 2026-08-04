/**
 * PhotosTab.ets - 照片时间线
 *
 * 顶部：标题栏 + 设置入口。
 * 内容：按月（默认）/日分组的时间线网格。每组 sticky 日期头 + 方格网格。
 * 交互：点击进查看器；长按进多选模式（收藏/归档/删除）。
 */
import { router, promptAction, display } from '@kit.ArkUI';
import { ImmichApi } from '../network/ImmichApi';
import { Theme } from '../common/Theme';
import {
  AssetResponseDto,
  AssetViewerParams,
  TimeBucket,
  TimeBucketSize,
  ThumbnailSize
} from '../model/Models';
import { Formatters } from './components/Formatters';
import { AssetTile } from './components/AssetTile';

interface BucketGroup {
  bucket: string;          // 时间桶键，如 "2025-08"
  assets: AssetResponseDto[];
}

@Component
export struct PhotosTab {
  onOpenSettings: () => void = () => {};

  @State private groups: BucketGroup[] = [];
  @State private loading: boolean = true;
  @State private bucketSize: TimeBucketSize = TimeBucketSize.MONTH;
  @State private selectionMode: boolean = false;
  @State private selected: Set<string> = new Set();
  @State private showSizeMenu: boolean = false;

  private scroller: Scroller = new Scroller();

  async aboutToAppear(): Promise<void> {
    await this.loadBuckets();
  }

  /** 拉时间桶列表 + 逐桶加载资产（合并为一个分组数组） */
  private async loadBuckets(): Promise<void> {
    this.loading = true;
    this.groups = [];
    const api = ImmichApi.getInstance();
    const res = await api.getTimeBuckets(this.bucketSize);
    if (!res.ok || res.data === null) {
      this.loading = false;
      promptAction.showToast({ message: res.error });
      return;
    }
    const buckets: TimeBucket[] = res.data;
    // 先放空骨架（即时反馈）
    const skeleton: BucketGroup[] = buckets.map((b: TimeBucket): BucketGroup => {
      const g: BucketGroup = { bucket: b.timeBucket, assets: [] };
      return g;
    });
    this.groups = skeleton;
    this.loading = false;
    // 逐桶填充资产
    for (let i = 0; i < buckets.length; i++) {
      const b = buckets[i];
      const bucketRes = await api.getBucket(b.timeBucket, this.bucketSize);
      if (bucketRes.ok && bucketRes.data !== null) {
        const next = [...this.groups];
        const filled: BucketGroup = { bucket: b.timeBucket, assets: bucketRes.data };
        next[i] = filled;
        this.groups = next;
      }
    }
  }

  private openViewer(asset: AssetResponseDto, group: BucketGroup): void {
    const ids = group.assets.map((a: AssetResponseDto) => a.id);
    const params = new AssetViewerParams();
    params.assetId = asset.id;
    params.assetIds = ids;
    params.source = 'timeline';
    router.pushUrl({ url: 'pages/AssetViewerPage', params: params });
  }

  private toggleSelect(id: string): void {
    const next = new Set(this.selected);
    if (next.has(id)) {
      next.delete(id);
    } else {
      next.add(id);
    }
    this.selected = next;
    // 全部取消则退出多选
    if (next.size === 0) {
      this.selectionMode = false;
    }
  }

  private enterSelection(id: string): void {
    this.selectionMode = true;
    this.selected = new Set([id]);
  }

  private selectAllInGroup(group: BucketGroup): void {
    const next = new Set(this.selected);
    for (const a of group.assets) {
      next.add(a.id);
    }
    this.selected = next;
  }

  private exitSelection(): void {
    this.selectionMode = false;
    this.selected = new Set();
  }

  private get selectedCount(): number {
    return this.selected.size;
  }

  private get selectedIds(): string[] {
    return Array.from(this.selected);
  }

  // ---- 批量操作 ----

  private async batchFavorite(): Promise<void> {
    const res = await ImmichApi.getInstance().setFavorite(this.selectedIds, true);
    if (res.ok) {
      promptAction.showToast({ message: `已收藏 ${this.selectedCount} 项` });
      this.applyLocal((a: AssetResponseDto) => { a.isFavorite = true; });
      this.exitSelection();
    } else {
      promptAction.showToast({ message: res.error });
    }
  }

  private async batchArchive(): Promise<void> {
    const res = await ImmichApi.getInstance().setArchived(this.selectedIds, true);
    if (res.ok) {
      promptAction.showToast({ message: `已归档 ${this.selectedCount} 项` });
      // 归档后从时间线移除
      this.groups = this.groups
        .map((g: BucketGroup): BucketGroup => {
          const ng: BucketGroup = { bucket: g.bucket, assets: g.assets.filter((a: AssetResponseDto) => !this.selected.has(a.id)) };
          return ng;
        })
        .filter((g: BucketGroup) => g.assets.length > 0);
      this.exitSelection();
    } else {
      promptAction.showToast({ message: res.error });
    }
  }

  private async batchTrash(): Promise<void> {
    const res = await ImmichApi.getInstance().trash(this.selectedIds);
    if (res.ok) {
      promptAction.showToast({ message: `已删除 ${this.selectedCount} 项` });
      this.groups = this.groups
        .map((g: BucketGroup): BucketGroup => {
          const ng: BucketGroup = { bucket: g.bucket, assets: g.assets.filter((a: AssetResponseDto) => !this.selected.has(a.id)) };
          return ng;
        })
        .filter((g: BucketGroup) => g.assets.length > 0);
      this.exitSelection();
    } else {
      promptAction.showToast({ message: res.error });
    }
  }

  /** 本地同步更新资产字段（乐观刷新） */
  private applyLocal(mut: (a: AssetResponseDto) => void): void {
    this.groups = this.groups.map((g: BucketGroup): BucketGroup => {
      const assets = g.assets.map((a: AssetResponseDto) => {
        if (this.selected.has(a.id)) {
          mut(a);
        }
        return a;
      });
      const ng: BucketGroup = { bucket: g.bucket, assets };
      return ng;
    });
  }

  private switchSize(size: TimeBucketSize): void {
    this.bucketSize = size;
    this.showSizeMenu = false;
    this.loadBuckets();
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        this.TopBar()
        if (this.loading && this.groups.length === 0) {
          this.LoadingState()
        } else if (this.groups.length === 0) {
          this.EmptyState()
        } else {
          this.Timeline()
        }
      }
      .width('100%')
      .height('100%')

      // 多选操作条
      if (this.selectionMode) {
        this.SelectionBar()
      }

      // 分组粒度菜单
      if (this.showSizeMenu) {
        this.SizeMenu()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.BLACK)
  }

  @Builder
  TopBar() {
    Row() {
      Text('照片')
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor(Theme.TEXT)
      Blank()
      Text(this.bucketSize === TimeBucketSize.MONTH ? '月' : '日')
        .fontSize(13)
        .fontColor(Theme.TEXT_SECONDARY)
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor(Theme.CARD)
        .borderRadius(14)
        .margin({ right: 8 })
        .onClick(() => { this.showSizeMenu = !this.showSizeMenu; })
      Text('⚙️')
        .fontSize(20)
        .opacity(0.8)
        .onClick(() => this.onOpenSettings())
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 10 })
  }

  @Builder
  Timeline() {
    Scroll(this.scroller) {
      Column() {
        ForEach(this.groups, (group: BucketGroup, gIdx: number) => {
          if (group.assets.length > 0) {
            this.GroupHeader(group)
            this.GroupGrid(group)
          }
        }, (group: BucketGroup) => group.bucket + group.assets.length)
      }
      .width('100%')
      .padding({ bottom: this.selectionMode ? 80 : 16 })
    }
    .layoutWeight(1)
    .width('100%')
    .scrollBar(BarState.Auto)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  GroupHeader(group: BucketGroup) {
    Row() {
      Column({ space: 2 }) {
        Text(Formatters.dateLabel(group.bucket))
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.TEXT)
        Text(`${group.assets.length} 项`)
          .fontSize(11)
          .fontColor(Theme.TEXT_SECONDARY)
      }
      .alignItems(HorizontalAlign.Start)
      Blank()
      if (this.selectionMode) {
        Text('全选')
          .fontSize(12)
          .fontColor(Theme.BRAND)
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .backgroundColor(Theme.ELEVATED)
          .borderRadius(10)
          .onClick(() => this.selectAllInGroup(group))
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 8 })
  }

  @Builder
  GroupGrid(group: BucketGroup) {
    Grid() {
      ForEach(group.assets, (asset: AssetResponseDto) => {
        GridItem() {
          Stack() {
            AssetTile({
              asset: asset,
              selected: this.selected.has(asset.id),
              selectionMode: this.selectionMode,
              thumbSize: ThumbnailSize.THUMBNAIL
            })
          }
          .width('100%')
          .aspectRatio(1)
        }
        .onClick(() => {
          if (this.selectionMode) {
            this.toggleSelect(asset.id);
          } else {
            this.openViewer(asset, group);
          }
        })
        .gesture(
          LongPressGesture()
            .onAction(() => {
              if (!this.selectionMode) {
                this.enterSelection(asset.id);
              } else {
                this.toggleSelect(asset.id);
              }
            })
        )
      }, (asset: AssetResponseDto) => asset.id + String(this.selected.has(asset.id)) + String(this.selectionMode))
    }
    .columnsTemplate(`repeat(${Theme.GRID_COLUMNS}, 1fr)`)
    .columnsGap(Theme.GRID_GAP)
    .rowsGap(Theme.GRID_GAP)
    .width('100%')
    .padding({ left: 2, right: 2 })
    .height(this.gridHeight(group.assets.length))
  }

  /**
   * 计算网格高度（Scroll 内嵌 Grid 需显式高度）。
   * 每格近似正方形，边长 = (屏宽 - 列间距) / 列数。
   */
  private gridHeight(count: number): number {
    if (count === 0) {
      return 0;
    }
    const rows = Math.ceil(count / Theme.GRID_COLUMNS);
    const screenW = this.screenWidth();
    const colWidth = (screenW - Theme.GRID_GAP * (Theme.GRID_COLUMNS - 1) - 4) / Theme.GRID_COLUMNS;
    return rows * colWidth + Theme.GRID_GAP * (rows - 1);
  }

  private screenWidth(): number {
    try {
      const d = display.getDefaultDisplaySync();
      return px2vp(d.width);
    } catch (e) {
      return 360;
    }
  }

  @Builder
  LoadingState() {
    Column({ space: 12 }) {
      LoadingProgress().width(48).height(48).color(Theme.BRAND)
      Text('加载照片...').fontSize(13).fontColor(Theme.TEXT_SECONDARY)
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  EmptyState() {
    Column({ space: 12 }) {
      Text('📷').fontSize(56)
      Text('暂无照片').fontSize(15).fontColor(Theme.TEXT_SECONDARY)
      Text('连接服务器后照片将显示在这里').fontSize(12).fontColor(Theme.TEXT_TERTIARY)
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  SelectionBar() {
    Row({ space: 0 }) {
      Text('✕').fontSize(18).fontColor(Theme.TEXT)
        .padding({ left: 14, right: 14 })
        .onClick(() => this.exitSelection())
      Text(`${this.selectedCount}`).fontSize(14).fontColor(Theme.TEXT).fontWeight(FontWeight.Bold)
      Blank()
      this.SelectionAction('★', () => this.batchFavorite())
      this.SelectionAction('📦', () => this.batchArchive())
      this.SelectionAction('🗑', () => this.batchTrash())
    }
    .width('100%')
    .height(56)
    .backgroundColor(Theme.CARD)
    .border({ width: { top: 0.5 }, color: Theme.DIVIDER })
  }

  @Builder
  SelectionAction(icon: string, action: () => void) {
    Text(icon)
      .fontSize(20)
      .fontColor(Theme.TEXT)
      .padding({ left: 18, right: 18 })
      .onClick(() => action())
  }

  @Builder
  SizeMenu() {
    Column({ space: 0 }) {
      Text(this.bucketSize === TimeBucketSize.MONTH ? '✓ 按月分组' : '  按月分组')
        .fontSize(14).fontColor(Theme.TEXT).padding({ left: 16, top: 12, bottom: 12, right: 16 })
        .width('100%')
        .onClick(() => this.switchSize(TimeBucketSize.MONTH))
      Stack().width('100%').height(0.5).backgroundColor(Theme.DIVIDER)
      Text(this.bucketSize === TimeBucketSize.DAY ? '✓ 按日分组' : '  按日分组')
        .fontSize(14).fontColor(Theme.TEXT).padding({ left: 16, top: 12, bottom: 12, right: 16 })
        .width('100%')
        .onClick(() => this.switchSize(TimeBucketSize.DAY))
    }
    .width(160)
    .backgroundColor(Theme.ELEVATED)
    .borderRadius(10)
    .position({ x: '65%', y: 56 })
    .shadow({ radius: 12, color: '#00000099', offsetY: 2 })
  }
}
