/**
 * PosterCard.ets - 媒体库海报卡片组件
 *
 * PosterCard   —— 竖向海报（网格用，2:3 比例，本地生成/远程海报）
 * VideoRowCard —— 横向条目（继续观看/搜索结果用）
 */
import { VideoItem } from '../../model/Models';
import { MetadataService } from '../../common/MetadataService';
import { Formatters } from './Formatters';

@Component
export struct PosterCard {
  item: VideoItem = new VideoItem();
  /** 海报宽度 vp，高度按 1.5 倍 */
  cardWidth: number = 150;
  radius: number = 12;

  build() {
    Column({ space: 0 }) {
      Stack() {
        this.PosterImage()
        // 进度条
        if (this.item.durationMs > 0 && this.item.resumeMs > 0) {
          Column() {
            Blank()
            Row() {
              Column()
                .width(`${Formatters.progressRatio(this.item) * 100}%`)
                .height(3)
                .backgroundColor($r('app.color.brand_accent'))
              Blank()
            }
            .width('100%')
            .height(3)
            .backgroundColor('#FFFFFF33')
          }
          .width('100%')
          .height('100%')
        }
        // 收藏角标
        if (this.item.favorite) {
          Text('★')
            .fontSize(12)
            .fontColor($r('app.color.brand_accent'))
            .padding({ left: 4, right: 4, top: 1, bottom: 1 })
            .backgroundColor('#00000099')
            .borderRadius(4)
            .position({ x: 6, y: 6 })
        }
      }
      .width(this.cardWidth)
      .height(this.cardWidth * 1.5)
      .clip(true)
      .borderRadius(this.radius)

      Text(Formatters.displayTitle(this.item))
        .fontSize(12)
        .fontColor($r('app.color.text_primary'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(this.cardWidth)
        .margin({ top: 6 })
    }
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  PosterImage() {
    // 有 TMDB 海报用网络图，否则本地生成
    if (Formatters.posterUrl(this.item) !== '') {
      Image(Formatters.posterUrl(this.item))
        .width(this.cardWidth)
        .height(this.cardWidth * 1.5)
        .objectFit(ImageFit.Cover)
        .backgroundColor($r('app.color.bg_elevated'))
    } else {
      this.LocalPoster()
    }
  }

  /** 本地生成海报：双色渐变 + 标题首字母 */
  @Builder
  LocalPoster() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 135,
          colors: MetadataService.posterColors(Formatters.displayTitle(this.item))
            .map((c: string, i: number): [ResourceColor, number] => [c, i === 0 ? 0 : 1])
        })
      Column({ space: 2 }) {
        Text(MetadataService.posterLabel(Formatters.displayTitle(this.item)))
          .fontSize(this.cardWidth * 0.42)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFFEE')
        Text(Formatters.sourceLabel(this.item))
          .fontSize(9)
          .fontColor('#FFFFFFAA')
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .backgroundColor('#00000055')
          .borderRadius(4)
      }
    }
    .width(this.cardWidth)
    .height(this.cardWidth * 1.5)
  }
}

@Component
export struct VideoRowCard {
  item: VideoItem = new VideoItem();

  build() {
    Row({ space: 12 }) {
      Stack() {
        if (Formatters.posterUrl(this.item) !== '') {
          Image(Formatters.posterUrl(this.item))
            .width(96).height(54).objectFit(ImageFit.Cover)
            .backgroundColor($r('app.color.bg_elevated'))
            .borderRadius(8)
        } else {
          Column()
            .width(96).height(54).borderRadius(8)
            .linearGradient({
              angle: 135,
              colors: MetadataService.posterColors(Formatters.displayTitle(this.item))
                .map((c: string, i: number): [ResourceColor, number] => [c, i === 0 ? 0 : 1])
            })
          Text(MetadataService.posterLabel(Formatters.displayTitle(this.item)))
            .fontSize(20).fontWeight(FontWeight.Bold).fontColor('#FFFFFFEE')
        }
        Text('▶').fontSize(16).fontColor('#FFFFFFAA')
      }
      Column({ space: 3 }) {
        Text(Formatters.displayTitle(this.item))
          .fontSize(14).fontColor($r('app.color.text_primary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          Text(Formatters.sourceLabel(this.item))
            .fontSize(10).fontColor($r('app.color.brand_primary'))
            .padding({ left: 6, right: 6, top: 1, bottom: 1 })
            .backgroundColor('#FF8C4222').borderRadius(4)
          if (Formatters.fmtSize(this.item.sizeBytes) !== '') {
            Text(Formatters.fmtSize(this.item.sizeBytes)).fontSize(11).fontColor($r('app.color.text_secondary'))
          }
          if (Formatters.fmtProgress(this.item) !== '') {
            Text('已看 ' + Formatters.fmtProgress(this.item)).fontSize(11).fontColor($r('app.color.text_secondary'))
          }
          if (Formatters.fmtDuration(this.item.durationMs) !== '') {
            Text(Formatters.fmtDuration(this.item.durationMs)).fontSize(11).fontColor($r('app.color.text_secondary'))
          }
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding(10)
    .borderRadius(12)
    .backgroundColor($r('app.color.bg_card'))
  }
}
