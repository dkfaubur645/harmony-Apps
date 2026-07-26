import { RecordingFile } from '../model/RecordingFile';
import { SnapshotGroup, CameraSnapshotGroup, groupSnapshotsByCameraThenDate } from './NvrStreamShared';
import { common } from '@kit.AbilityKit';

@Component
export struct SnapshotScreen {
  @Prop snapshots: RecordingFile[] = [];
  bgColor: string = '#F7F8FA';
  surfaceColor: string = '#FFFFFF';
  onSurfaceColor: string = '#1B1B1D';
  onSurfaceVariantColor: string = '#6B6F76';
  accentColor: string = '#20B486';
  onPrimaryColor: string = '#FFFFFF';
  onOpenSnapshot: (file: RecordingFile) => void = () => {};
  onDeleteSnapshot: (file: RecordingFile) => void = () => {};
  onShareSnapshot: (file: RecordingFile) => void = () => {};
  onViewMore: () => void = () => {};

  // Total snapshot count within a camera group (summed across its date sub-groups).
  // Used inline in the build() below because ArkUI ForEach item generators only allow
  // UI component syntax, so the count must come from a method call, not a local const.
  private cameraGroupCount(group: CameraSnapshotGroup): number {
    let n = 0;
    for (const dg of group.dateGroups) {
      n += dg.items.length;
    }
    return n;
  }

  build(): void {
    Scroll() {
      Column() {
        if (this.snapshots.length === 0) {
          Column() {
            Stack() {
              Circle({ width: 180, height: 180 })
                .fill('#1A3A3A')

              Column() {
                Row() {
                  Column()
                    .width(52)
                    .height(40)
                    .borderRadius(6)
                    .border({ width: 2, color: '#6B8A7A' })
                    .backgroundColor(Color.Transparent)
                    .position({ x: 0, y: 8 })

                  Column()
                    .width(52)
                    .height(40)
                    .borderRadius(6)
                    .border({ width: 2, color: this.accentColor })
                    .backgroundColor(Color.Transparent)
                    .position({ x: 16, y: 0 })
                }
                .width(68)
                .height(48)

                Row() {
                  Circle({ width: 8, height: 8 })
                    .fill(this.accentColor)
                    .margin({ right: 6 })

                  Column()
                    .width(16)
                    .height(10)
                    .backgroundColor(this.accentColor)
                    .borderRadius({ topLeft: 0, topRight: 0, bottomLeft: 5, bottomRight: 5 })
                }
                .margin({ top: -2 })
              }
            }
            .width(180)
            .height(180)

            Text($r('app.string.tab_snapshots'))
              .fontSize(24)
              .fontColor(this.onSurfaceColor)
              .fontWeight(FontWeight.Bold)
              .margin({ top: 28 })

            Text($r('app.string.no_snapshots_hint'))
              .fontSize(14)
              .fontColor(this.onSurfaceVariantColor)
              .textAlign(TextAlign.Center)
              .margin({ top: 10, left: 32, right: 32 })

            Text($r('app.string.no_snapshots_action'))
              .fontSize(16)
              .fontColor(this.onPrimaryColor)
              .fontWeight(FontWeight.Bold)
              .textAlign(TextAlign.Center)
              .padding({ left: 40, right: 40, top: 14, bottom: 14 })
              .backgroundColor(this.accentColor)
              .borderRadius(26)
              .margin({ top: 36 })
              .width('80%')
              .onClick(() => this.onViewMore())
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        } else {
        ForEach(groupSnapshotsByCameraThenDate(this.snapshots, this.getUIContext().getHostContext() as common.Context), (cameraGroup: CameraSnapshotGroup) => {
          // Level 1 header: camera name + count.
          Row() {
            Text(cameraGroup.cameraName)
              .fontSize(18)
              .fontColor(this.onSurfaceColor)
              .fontWeight(FontWeight.Bold)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(`${this.cameraGroupCount(cameraGroup)}`)
              .fontSize(13)
              .fontColor(this.onSurfaceVariantColor)
              .margin({ left: 8 })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ top: 18, bottom: 4 })

          ForEach(cameraGroup.dateGroups, (dateGroup: SnapshotGroup) => {
            // Level 2 header: date (smaller / muted to distinguish from the camera header).
            Text(dateGroup.label)
              .fontSize(13)
              .fontColor(this.onSurfaceVariantColor)
              .fontWeight(FontWeight.Medium)
              .width('100%')
              .margin({ top: 10, bottom: 8 })

            // Horizontal swipe list of snapshots for this camera+date. Each card has a fixed
            // vp size (and the List a matching fixed height): a horizontal List does NOT size
            // itself from its content, so without an explicit List height the whole row would
            // collapse to 0 and nothing would render.
            List({ space: 10 }) {
              ForEach(dateGroup.items, (snapshot: RecordingFile) => {
                ListItem() {
                  Stack({ alignContent: Alignment.Bottom }) {
                    Image(`file://${snapshot.filePath}`)
                      .width('100%')
                      .height('100%')
                      .borderRadius(14)
                      .objectFit(ImageFit.Cover)
                      .backgroundColor(this.surfaceColor)
                      .onError((err) => {
                        console.error(`SnapshotScreen Image onError: filePath='${snapshot.filePath}'`);
                      })
                      .onComplete(() => {
                        console.info(`SnapshotScreen Image onComplete: filePath='${snapshot.filePath}'`);
                      })

                    // Bottom bar: time label (left) + share/delete (right), over a gradient
                    // scrim so the text/icons stay legible on light-colored snapshots.
                    Column() {
                      Blank().layoutWeight(1)
                      Row() {
                        if (snapshot.startTime) {
                          Text(new Date(snapshot.startTime).toLocaleTimeString())
                            .fontSize(11)
                            .fontColor('#FFFFFF')
                            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                            .backgroundColor('#80000000')
                            .borderRadius(8)
                        }
                        Blank().layoutWeight(1)
                        SymbolGlyph($r('sys.symbol.share'))
                          .fontSize(18)
                          .fontColor(['#FFFFFF'])
                          .margin({ right: 12 })
                          .onClick(() => this.onShareSnapshot(snapshot))
                        SymbolGlyph($r('sys.symbol.trash_fill'))
                          .fontSize(18)
                          .fontColor(['#FFFFFF'])
                          .onClick(() => this.onDeleteSnapshot(snapshot))
                      }
                      .width('100%')
                      .padding({ left: 12, right: 12, bottom: 10 })
                    }
                    .width('100%')
                    .height('100%')
                    .linearGradient({
                      direction: GradientDirection.Bottom,
                      colors: [['#00000000', 0.55], ['#99000000', 1.0]]
                    })
                    .hitTestBehavior(HitTestMode.Transparent)
                  }
                  .width('100%')
                  .height('100%')
                  .borderRadius(14)
                  // clip so the rounded corners apply to ALL children (the Image AND the
                  // gradient overlay). Without clip, the square gradient Column sits on top
                  // and covers the bottom corners, so only the top two look rounded.
                  .clip(true)
                  .onClick(() => this.onOpenSnapshot(snapshot))
                  .gesture(
                    LongPressGesture()
                      .onAction(() => this.onDeleteSnapshot(snapshot))
                  )
                }
                // Fixed card width in vp; height comes from the List's fixed height below.
                .width(240)
              }, (snapshot: RecordingFile) => snapshot.filePath)
            }
            // Horizontal List needs an explicit height or it collapses to 0.
            // 240 * 9/16 = 135 matches the 16:9 card ratio.
            .height(135)
            .width('100%')
            .listDirection(Axis.Horizontal)
            .scrollBar(BarState.Off)
            .margin({ bottom: 4 })
          }, (dateGroup: SnapshotGroup) => `${dateGroup.label}_${dateGroup.items.map(i => i.filePath).join(',')}`)
        }, (cameraGroup: CameraSnapshotGroup) => `${cameraGroup.cameraName}_${cameraGroup.dateGroups.map(g => g.label + ':' + g.items.map(i => i.filePath).join(',')).join('|')}`)
        }
      }
      .width('100%')
      .padding({ left: 16, top: 12, right: 16, bottom: 100 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.bgColor)
  }
}
