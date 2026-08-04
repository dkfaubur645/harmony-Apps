/**
 * LibraryTab.ets - 资料库
 *
 * 列表入口：本地相册（占位）、合作伙伴（占位）、共享链接（占位）、
 *           收藏、归档、回收站。
 * 收藏/归档/回收站各自展开为带恢复/删除操作的资产网格页（内嵌切换）。
 */
import { router, promptAction } from '@kit.ArkUI';
import { ImmichApi } from '../network/ImmichApi';
import { Theme } from '../common/Theme';
import { AssetResponseDto, AssetViewerParams, ThumbnailSize } from '../model/Models';
import { AssetTile } from './components/AssetTile';

type View = 'list' | 'favorites' | 'archive' | 'trash';

@Component
export struct LibraryTab {
  @State private view: View = 'list';
  @State private assets: AssetResponseDto[] = [];
  @State private loading: boolean = false;
  @State private selected: Set<string> = new Set();
  @State private selectionMode: boolean = false;

  build() {
    Column() {
      if (this.view === 'list') {
        this.ListView()
      } else {
        this.GridView()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.BLACK)
  }

  @Builder
  ListView() {
    Column() {
      // 标题
      Row() {
        Text('资料库')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.TEXT)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 10 })

      Scroll() {
        Column({ space: 0 }) {
          this.Entry('📱', '本设备', '管理设备上的本地照片', false)
          this.Entry('👥', '合作伙伴', '查看与你的伙伴共享的库', false)
          this.Entry('🔗', '共享链接', '管理公开分享链接', false)
          this.Entry('★', '收藏', '收藏的照片和视频', true, 'favorites')
          this.Entry('📦', '归档', '从主时间线隐藏的内容', true, 'archive')
          this.Entry('🗑', '回收站', '已删除内容（30 天后清空）', true, 'trash')
        }
        .width('100%')
        .padding({ left: 12, right: 12, bottom: 16 })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  Entry(icon: string, title: string, desc: string, enabled: boolean, target: View = 'list') {
    Row({ space: 14 }) {
      Stack({ alignContent: Alignment.Center }) {
        Text(icon).fontSize(22)
      }
      .width(48)
      .height(48)
      .borderRadius(12)
      .backgroundColor(Theme.CARD)
      Column({ space: 3 }) {
        Text(title).fontSize(15).fontWeight(FontWeight.Medium).fontColor(Theme.TEXT)
        Text(desc).fontSize(11).fontColor(Theme.TEXT_SECONDARY)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text('›').fontSize(20).fontColor(Theme.TEXT_TERTIARY)
      if (!enabled) {
        Text('即将推出')
          .fontSize(9)
          .fontColor(Theme.TEXT_TERTIARY)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .backgroundColor(Theme.ELEVATED)
          .borderRadius(4)
          .position({ x: -56, y: 18 })
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(Theme.CARD)
    .borderRadius(12)
    .margin({ top: 6, bottom: 6 })
    .opacity(enabled ? 1 : 0.5)
    .onClick(() => {
      if (enabled) {
        this.view = target;
        this.loadAssets();
      }
    })
  }

  @Builder
  GridView() {
    Column() {
      // 顶部：返回 + 标题 + 多选操作
      Row() {
        Text('‹').fontSize(22).fontColor(Theme.TEXT)
          .onClick(() => { this.view = 'list'; this.exitSelection(); })
        Text(this.viewTitle())
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.TEXT)
          .margin({ left: 8 })
        Blank()
        if (this.selectionMode && this.view === 'trash') {
          Text('恢复').fontSize(13).fontColor(Theme.BRAND).margin({ right: 14 })
            .onClick(() => this.batchRestore())
          Text('彻底删除').fontSize(13).fontColor(Theme.ERROR).margin({ right: 8 })
            .onClick(() => this.batchDeleteForever())
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 14, bottom: 10 })

      if (this.loading) {
        Column({ space: 10 }) {
          LoadingProgress().width(36).height(36).color(Theme.BRAND)
          Text('加载中...').fontSize(13).fontColor(Theme.TEXT_SECONDARY)
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else if (this.assets.length === 0) {
        Column({ space: 8 }) {
          Text(this.view === 'trash' ? '🗑' : '📭').fontSize(48)
          Text('空').fontSize(14).fontColor(Theme.TEXT_SECONDARY)
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Grid() {
            ForEach(this.assets, (asset: AssetResponseDto) => {
              GridItem() {
                Stack() {
                  AssetTile({
                    asset: asset,
                    selected: this.selected.has(asset.id),
                    selectionMode: this.selectionMode,
                    thumbSize: ThumbnailSize.THUMBNAIL
                  })
                }
                .width('100%').aspectRatio(1)
              }
              .onClick(() => {
                if (this.selectionMode) {
                  this.toggleSelect(asset.id);
                } else {
                  this.openAsset(asset);
                }
              })
              .gesture(LongPressGesture().onAction(() => {
                if (!this.selectionMode) {
                  this.selectionMode = true;
                  this.selected = new Set([asset.id]);
                } else {
                  this.toggleSelect(asset.id);
                }
              }))
            }, (asset: AssetResponseDto) => asset.id + String(this.selected.has(asset.id)))
          }
          .columnsTemplate(`repeat(${Theme.GRID_COLUMNS}, 1fr)`)
          .columnsGap(Theme.GRID_GAP)
          .rowsGap(Theme.GRID_GAP)
          .padding({ left: 2, right: 2, bottom: this.selectionMode ? 60 : 16 })
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)

        if (this.selectionMode) {
          Row() {
            Text('✕').fontColor(Theme.TEXT).padding({ left: 14, right: 14 })
              .onClick(() => this.exitSelection())
            Text(`${this.selected.size} 已选`).fontSize(13).fontColor(Theme.TEXT)
            Blank()
            if (this.view === 'favorites') {
              Text('取消收藏').fontSize(13).fontColor(Theme.BRAND).padding({ right: 14 })
                .onClick(() => this.batchUnfavorite())
            } else if (this.view === 'archive') {
              Text('取消归档').fontSize(13).fontColor(Theme.BRAND).padding({ right: 14 })
                .onClick(() => this.batchUnarchive())
            }
          }
          .width('100%')
          .height(56)
          .backgroundColor(Theme.CARD)
          .border({ width: { top: 0.5 }, color: Theme.DIVIDER })
        }
      }
    }
    .width('100%')
    .height('100%')
  }

  private viewTitle(): string {
    switch (this.view) {
      case 'favorites': return '收藏';
      case 'archive': return '归档';
      case 'trash': return '回收站';
      default: return '资料库';
    }
  }

  private async loadAssets(): Promise<void> {
    this.loading = true;
    this.assets = [];
    let filter: Record<string, Object> = {};
    if (this.view === 'favorites') {
      filter = {};
      filter['isFavorite'] = true;
      filter['isArchived'] = false;
    } else if (this.view === 'archive') {
      filter = {};
      filter['isArchived'] = true;
    } else if (this.view === 'trash') {
      filter = {};
      filter['isTrashed'] = true;
    }
    const res = await ImmichApi.getInstance().searchMetadata(filter);
    this.loading = false;
    if (res.ok && res.data !== null) {
      this.assets = res.data;
    } else {
      promptAction.showToast({ message: res.error });
    }
  }

  private openAsset(asset: AssetResponseDto): void {
    const params = new AssetViewerParams();
    params.assetId = asset.id;
    params.assetIds = this.assets.map((a: AssetResponseDto) => a.id);
    params.source = this.view;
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
    if (next.size === 0) {
      this.selectionMode = false;
    }
  }

  private exitSelection(): void {
    this.selectionMode = false;
    this.selected = new Set();
  }

  private get selectedIds(): string[] {
    return Array.from(this.selected);
  }

  private async batchUnfavorite(): Promise<void> {
    const res = await ImmichApi.getInstance().setFavorite(this.selectedIds, false);
    if (res.ok) {
      this.assets = this.assets.filter((a: AssetResponseDto) => !this.selected.has(a.id));
      this.exitSelection();
      promptAction.showToast({ message: '已取消收藏' });
    }
  }

  private async batchUnarchive(): Promise<void> {
    const res = await ImmichApi.getInstance().setArchived(this.selectedIds, false);
    if (res.ok) {
      this.assets = this.assets.filter((a: AssetResponseDto) => !this.selected.has(a.id));
      this.exitSelection();
      promptAction.showToast({ message: '已取消归档' });
    }
  }

  private async batchRestore(): Promise<void> {
    const res = await ImmichApi.getInstance().restore(this.selectedIds);
    if (res.ok) {
      this.assets = this.assets.filter((a: AssetResponseDto) => !this.selected.has(a.id));
      this.exitSelection();
      promptAction.showToast({ message: '已恢复' });
    }
  }

  private async batchDeleteForever(): Promise<void> {
    promptAction.showDialog({
      title: '彻底删除',
      message: `将永久删除 ${this.selected.size} 项，无法恢复。确认？`,
      buttons: [
        { text: '取消', color: Theme.TEXT_SECONDARY },
        { text: '删除', color: Theme.ERROR }
      ]
    }).then((r) => {
      if (r.index === 1) {
        this.doDeleteForever();
      }
    });
  }

  private async doDeleteForever(): Promise<void> {
    const res = await ImmichApi.getInstance().deleteForever(this.selectedIds);
    if (res.ok) {
      this.assets = this.assets.filter((a: AssetResponseDto) => !this.selected.has(a.id));
      this.exitSelection();
      promptAction.showToast({ message: '已彻底删除' });
    }
  }
}
