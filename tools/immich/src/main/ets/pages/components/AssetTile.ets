/**
 * AssetTile.ets - 可复用资产方格
 *
 * 显示鉴权缩略图 + 视频时长徽标 + 收藏星标 + 多选勾选框。
 * 缩略图通过 ThumbnailLoader 异步加载为 data URL 后赋值。
 */
import { AssetResponseDto, ThumbnailSize } from '../../model/Models';
import { Theme } from '../../common/Theme';
import { ThumbnailLoader } from '../../common/ThumbnailLoader';
import { Formatters } from './Formatters';

@Component
@Reusable
export struct AssetTile {
  @Prop asset: AssetResponseDto;
  @Prop selected: boolean = false;
  @Prop selectionMode: boolean = false;
  thumbSize: string = ThumbnailSize.THUMBNAIL;
  @State private thumbUrl: string = '';

  aboutToAppear(): void {
    this.loadThumb();
  }

  // @Prop 变化时重新加载（同一 tile 槽位切换资产）
  aboutToReuse(): void {
    this.thumbUrl = '';
    this.loadThumb();
  }

  private loadThumb(): void {
    const cached = ThumbnailLoader.get(this.asset.id, this.thumbSize);
    if (cached !== '') {
      this.thumbUrl = cached;
      return;
    }
    ThumbnailLoader.loadImage(this.asset.id, this.thumbSize, (url: string) => {
      this.thumbUrl = url;
    });
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      // 缩略图
      if (this.thumbUrl !== '') {
        Image(this.thumbUrl)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .draggable(false)
      } else {
        // 占位：深灰底 + 文件名首字
        Stack() {
          if (this.asset.originalFileName !== '') {
            Text(this.asset.originalFileName.substring(0, 1).toUpperCase())
              .fontSize(20)
              .fontColor(Theme.TEXT_TERTIARY)
          }
        }
        .width('100%')
        .height('100%')
        .backgroundColor(Theme.CARD)
      }

      // 左下：收藏星标
      if (this.asset.isFavorite) {
        Stack({ alignContent: Alignment.Center }) {
          Text('★').fontSize(11).fontColor(Theme.FAVORITE)
        }
        .position({ x: 4, y: 4 })
      }

      // 右下：视频时长
      if (this.asset.isVideo()) {
        Stack({ alignContent: Alignment.Center }) {
          Text(Formatters.durationLabel(this.asset.duration))
            .fontSize(10)
            .fontColor(Theme.TEXT)
            .padding({ left: 4, right: 4, top: 1, bottom: 1 })
            .backgroundColor('#000000AA')
            .borderRadius(3)
            .margin({ right: 3, bottom: 3 })
        }
      }

      // 多选勾选框（左上叠加）
      if (this.selectionMode) {
        Stack({ alignContent: Alignment.Center }) {
          if (this.selected) {
            // 选中：青蓝实心圆 + 勾
            Stack({ alignContent: Alignment.Center }) {
              Text('✓').fontSize(14).fontColor(Theme.BLACK).fontWeight(FontWeight.Bold)
            }
            .width(22)
            .height(22)
            .borderRadius(11)
            .backgroundColor(Theme.BRAND)
            .border({ width: 1.5, color: Theme.TEXT })
          } else {
            // 未选：空心圆
            Stack()
              .width(22)
              .height(22)
              .borderRadius(11)
              .backgroundColor('#00000055')
              .border({ width: 1.5, color: Theme.TEXT })
          }
        }
        .position({ x: 5, y: 5 })
        .alignContent(Alignment.TopStart)
      }

      // 选中遮罩
      if (this.selectionMode && this.selected) {
        Stack()
          .width('100%')
          .height('100%')
          .backgroundColor('#4CB2C433')
      }
    }
    .width('100%')
    .aspectRatio(1)
    .backgroundColor(Theme.CARD)
  }
}
