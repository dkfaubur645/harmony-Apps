import { rstrOf } from '../utils/I18nUtils';

export interface RtmpSettingItem {
  id: string;
  name: string;
  url: string;
  secret?: string;
}

@Component
export struct RtmpSettingsManagerScreen {
  @Prop items: RtmpSettingItem[] = [];
  @Prop selectedId: string = '';
  @Prop bgColor: string = '#F7F8FA';
  @Prop surfaceColor: string = '#FFFFFF';
  @Prop surfaceVariantColor: string = '#F0F1F5';
  @Prop onSurfaceColor: string = '#1B1B1D';
  @Prop onSurfaceVariantColor: string = '#6B6F76';
  @Prop accentColor: string = '#20B486';
  @Prop onPrimaryColor: string = '#FFFFFF';
  @Prop outlineVariantColor: string = '#E8E9ED';
  onBack: () => void = () => {};
  onSelect: (item: RtmpSettingItem) => void = () => {};
  onAdd: () => void = () => {};
  onEdit: (item: RtmpSettingItem) => void = () => {};
  onDelete: (item: RtmpSettingItem) => void = () => {};

  @State searchText: string = '';
  @State showSearch: boolean = false;

  private getFilteredItems(): RtmpSettingItem[] {
    if (this.searchText.trim().length === 0) {
      return this.items;
    }
    const query = this.searchText.trim().toLowerCase();
    return this.items.filter((item: RtmpSettingItem) =>
      item.name.toLowerCase().includes(query) || item.url.toLowerCase().includes(query)
    );
  }

  build() {
    Stack() {
      Column() {
        // Top bar
        Row() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(24)
            .fontColor([this.onSurfaceColor])
            .onClick(() => this.onBack())
            .padding(8)

          if (this.showSearch) {
            TextInput({ text: this.searchText, placeholder: rstrOf(this, 'rtmp_search_hint') })
              .fontSize(16)
              .fontColor(this.onSurfaceColor)
              .placeholderColor(this.onSurfaceVariantColor)
              .backgroundColor(Color.Transparent)
              .layoutWeight(1)
              .height(40)
              .onChange((v: string) => { this.searchText = v; })
          } else {
            Text($r('app.string.rtmp_select_title'))
              .fontSize(20)
              .fontColor(this.onSurfaceColor)
              .fontWeight(FontWeight.Bold)
              .layoutWeight(1)
              .margin({ left: 8 })
          }

          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(22)
            .fontColor([this.onSurfaceColor])
            .onClick(() => {
              this.showSearch = !this.showSearch;
              if (!this.showSearch) {
                this.searchText = '';
              }
            })
            .padding(8)
        }
        .width('100%')
        .height(56)
        .padding({ left: 8, right: 8 })
        .alignItems(VerticalAlign.Center)

        // Divider
        Divider().color(this.outlineVariantColor)

        // List
        List() {
          ForEach(this.getFilteredItems(), (item: RtmpSettingItem) => {
            ListItem() {
              Row() {
                // Radio indicator
                Column() {
                  Stack({ alignContent: Alignment.Center }) {
                    if (this.selectedId === item.id) {
                      Circle()
                        .width(20)
                        .height(20)
                        .fill(Color.Transparent)
                        .stroke(this.accentColor)
                        .strokeWidth(2)
                      Circle()
                        .width(10)
                        .height(10)
                        .fill(this.accentColor)
                    } else {
                      Circle()
                        .width(20)
                        .height(20)
                        .fill(Color.Transparent)
                        .stroke(this.onSurfaceVariantColor)
                        .strokeWidth(2)
                    }
                  }
                  .width(20)
                  .height(20)
                }
                .width(36)
                .height(36)
                .justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.Center)

                // Text content
                Column() {
                  Text(item.name)
                    .fontSize(16)
                    .fontColor(this.onSurfaceColor)
                    .fontWeight(FontWeight.Medium)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                  Text(item.url)
                    .fontSize(13)
                    .fontColor(this.onSurfaceVariantColor)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                    .margin({ top: 2 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                .margin({ left: 12 })
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 14, bottom: 14 })
              .alignItems(VerticalAlign.Center)
              .onClick(() => this.onSelect(item))
              .gesture(
                LongPressGesture({ duration: 500 })
                  .onAction(() => this.onEdit(item))
              )
            }
          })
        }
        .width('100%')
        .layoutWeight(1)
        .divider({ strokeWidth: 0.5, color: this.outlineVariantColor, startMargin: 64, endMargin: 16 })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.bgColor)

      // FAB
      Column() {
        SymbolGlyph($r('sys.symbol.plus'))
          .fontSize(28)
          .fontColor([this.onPrimaryColor])
      }
      .width(56)
      .height(56)
      .borderRadius(28)
      .backgroundColor(this.accentColor)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .shadow({ radius: 8, color: '#40000000', offsetX: 0, offsetY: 4 })
      .position({ right: 24, bottom: 24 })
      .onClick(() => this.onAdd())
    }
    .width('100%')
    .height('100%')
  }
}
