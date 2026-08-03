/**
 * ExploreStrip.ets - Explore 横向条带
 *
 * 一个分类（如「视频」「收藏」「风景」）下横向滚动的代表资产缩略图。
 * 点击缩略图进入资产查看器，点击标题进入分类完整列表。
 */
import { ExploreCategory } from '../../model/Models';
import { Theme } from '../../common/Theme';
import { ThumbnailLoader } from '../../common/ThumbnailLoader';
import { ThumbnailSize } from '../../model/Models';

@Component
@Reusable
export struct ExploreStrip {
  @Prop category: ExploreCategory;
  onTapAsset: (assetId: string, ids: string[]) => void = () => {};
  onTapHeader: (category: ExploreCategory) => void = () => {};
  @State private thumbUrls: string[] = [];

  aboutToAppear(): void {
    this.loadThumbs();
  }

  aboutToReuse(): void {
    this.thumbUrls = [];
    this.loadThumbs();
  }

  private loadThumbs(): void {
    const urls: string[] = [];
    const ids = this.category.sets.length > 0 ? this.category.sets[0].assetIds : [];
    // 只加载前 8 张封面
    const previewIds = ids.slice(0, 8);
    for (const id of previewIds) {
      const cached = ThumbnailLoader.get(id, ThumbnailSize.THUMBNAIL);
      urls.push(cached);
    }
    this.thumbUrls = urls;
    // 异步补全未命中的
    previewIds.forEach((id: string, i: number) => {
      if (this.thumbUrls[i] === '') {
        ThumbnailLoader.loadImage(id, ThumbnailSize.THUMBNAIL, (url: string) => {
          if (i < this.thumbUrls.length) {
            // 触发数组更新
            const next = [...this.thumbUrls];
            next[i] = url;
            this.thumbUrls = next;
          }
        });
      }
    });
  }

  build() {
    Column({ space: 8 }) {
      // 标题行
      Row() {
        Text(this.category.label)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.TEXT)
        Blank()
        Text('查看全部 ›')
          .fontSize(12)
          .fontColor(Theme.BRAND)
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
      .onClick(() => this.onTapHeader(this.category))

      // 横向缩略图
      Scroll() {
        Row({ space: 4 }) {
          ForEach(this.allIds(), (id: string, idx: number) => {
            Stack() {
              if (idx < this.thumbUrls.length && this.thumbUrls[idx] !== '') {
                Image(this.thumbUrls[idx])
                  .width(110)
                  .height(110)
                  .objectFit(ImageFit.Cover)
                  .borderRadius(8)
                  .draggable(false)
              } else {
                Stack()
                  .width(110)
                  .height(110)
                  .borderRadius(8)
                  .backgroundColor(Theme.CARD)
              }
            }
            .onClick(() => this.onTapAsset(id, this.allIds()))
          }, (id: string) => id)
        }
        .padding({ left: 16, right: 16 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
    }
    .width('100%')
    .margin({ bottom: 20 })
  }

  private allIds(): string[] {
    const ids: string[] = [];
    for (const s of this.category.sets) {
      ids.push(...s.assetIds);
    }
    return ids;
  }
}
