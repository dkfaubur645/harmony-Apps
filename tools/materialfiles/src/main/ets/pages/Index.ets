import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { ClipboardItem, FileItem, SortMode } from '../model/FileItem';
import { FileRepository } from '../service/FileRepository';
import { FormatUtils } from '../service/FormatUtils';

enum NameDialogMode {
  NONE = 0,
  NEW_FOLDER = 1,
  NEW_FILE = 2,
  RENAME = 3
}

@Entry
@Component
struct Index {
  @State items: Array<FileItem> = [];
  @State currentPath: string = '';
  @State query: string = '';
  @State searching: boolean = false;
  @State gridMode: boolean = false;
  @State sortMode: SortMode = SortMode.NAME_ASC;
  @State selected: FileItem | undefined = undefined;
  @State clipboard: ClipboardItem | undefined = undefined;
  @State busy: boolean = false;
  @State showSortPanel: boolean = false;
  @State nameDialogMode: NameDialogMode = NameDialogMode.NONE;
  @State nameInput: string = '';
  @State showAbout: boolean = false;
  private repository: FileRepository | undefined = undefined;

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.repository = new FileRepository(context);
    this.currentPath = this.repository.rootPath;
    this.refresh();
  }

  onBackPress(): boolean {
    if (this.selected !== undefined) {
      this.selected = undefined;
      return true;
    }
    if (this.searching) {
      this.searching = false;
      this.query = '';
      this.refresh();
      return true;
    }
    if (this.repository !== undefined && !this.repository.isRoot(this.currentPath)) {
      this.currentPath = this.repository.parent(this.currentPath);
      this.refresh();
      return true;
    }
    return false;
  }

  private refresh(): void {
    if (this.repository === undefined || this.currentPath.length === 0) {
      return;
    }
    try {
      this.items = this.repository.list(this.currentPath, this.sortMode, this.query);
    } catch (error) {
      this.toast(this.errorMessage(error));
    }
  }

  private relativePath(): string {
    if (this.repository === undefined || this.repository.isRoot(this.currentPath)) {
      return '工作区';
    }
    return `工作区${this.currentPath.substring(this.repository.rootPath.length)}`;
  }

  private open(item: FileItem): void {
    if (item.isDirectory) {
      this.currentPath = item.path;
      this.query = '';
      this.refresh();
      return;
    }
    this.selected = item;
  }

  private openNameDialog(mode: NameDialogMode): void {
    this.nameDialogMode = mode;
    this.nameInput = mode === NameDialogMode.RENAME && this.selected !== undefined ?
      this.selected.name : '';
  }

  private confirmNameDialog(): void {
    if (this.repository === undefined) {
      return;
    }
    try {
      if (this.nameDialogMode === NameDialogMode.NEW_FOLDER) {
        this.repository.createFolder(this.currentPath, this.nameInput);
      } else if (this.nameDialogMode === NameDialogMode.NEW_FILE) {
        this.repository.createTextFile(this.currentPath, this.nameInput);
      } else if (this.nameDialogMode === NameDialogMode.RENAME && this.selected !== undefined) {
        this.repository.rename(this.selected.path, this.nameInput);
        this.selected = undefined;
      }
      this.nameDialogMode = NameDialogMode.NONE;
      this.refresh();
    } catch (error) {
      this.toast(this.errorMessage(error));
    }
  }

  private async importFiles(): Promise<void> {
    if (this.repository === undefined || this.busy) {
      return;
    }
    this.busy = true;
    try {
      const count = await this.repository.pickAndImport(this.currentPath);
      this.toast(`已导入 ${count} 个文件`);
      this.refresh();
    } catch (error) {
      const businessError = error as BusinessError;
      if (businessError.code !== 13900012) {
        this.toast(this.errorMessage(error));
      }
    } finally {
      this.busy = false;
    }
  }

  private async exportSelected(): Promise<void> {
    if (this.repository === undefined || this.selected === undefined || this.selected.isDirectory) {
      return;
    }
    this.busy = true;
    try {
      await this.repository.exportFile(this.selected.path);
      this.toast('文件已导出到所选位置');
    } catch (error) {
      this.toast(this.errorMessage(error));
    } finally {
      this.busy = false;
    }
  }

  private confirmDelete(): void {
    if (this.repository === undefined || this.selected === undefined) {
      return;
    }
    promptAction.showDialog({
      title: '删除项目',
      message: `确定永久删除“${this.selected.name}”吗？此操作无法撤销。`,
      buttons: [
        { text: '取消', color: '#6750A4' },
        { text: '删除', color: '#BA1A1A' }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 1 && this.repository !== undefined && this.selected !== undefined) {
        try {
          this.repository.remove(this.selected.path);
          this.selected = undefined;
          this.refresh();
        } catch (error) {
          this.toast(this.errorMessage(error));
        }
      }
    });
  }

  private setClipboard(cut: boolean): void {
    if (this.selected === undefined) {
      return;
    }
    this.clipboard = new ClipboardItem(this.selected.path, cut);
    this.selected = undefined;
    this.toast(cut ? '已剪切，可进入目标文件夹后粘贴' : '已复制，可进入目标文件夹后粘贴');
  }

  private paste(): void {
    if (this.repository === undefined || this.clipboard === undefined) {
      return;
    }
    try {
      this.repository.copy(this.clipboard.sourcePath, this.currentPath, this.clipboard.cut);
      if (this.clipboard.cut) {
        this.clipboard = undefined;
      }
      this.refresh();
    } catch (error) {
      this.toast(this.errorMessage(error));
    }
  }

  private toast(message: string): void {
    promptAction.showToast({ message: message, duration: 2200 });
  }

  private errorMessage(error: Object): string {
    const businessError = error as BusinessError;
    if (businessError.message !== undefined && businessError.message.length > 0) {
      return businessError.message;
    }
    return '操作失败，请稍后重试';
  }

  @Builder
  private TopBar() {
    Column() {
      Row() {
        if (this.repository !== undefined && !this.repository.isRoot(this.currentPath)) {
          Button('‹')
            .fontSize(34)
            .fontColor('#1D1B20')
            .backgroundColor(Color.Transparent)
            .width(48)
            .height(48)
            .onClick(() => {
              if (this.repository !== undefined) {
                this.currentPath = this.repository.parent(this.currentPath);
                this.refresh();
              }
            })
        }
        Text('Material Files')
          .fontSize(22)
          .fontWeight(FontWeight.Medium)
          .fontColor('#1D1B20')
          .layoutWeight(1)
        Button(this.searching ? '关闭' : '搜索')
          .fontSize(14)
          .fontColor('#6750A4')
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.searching = !this.searching;
            if (!this.searching) {
              this.query = '';
              this.refresh();
            }
          })
        Button(this.gridMode ? '列表' : '网格')
          .fontSize(14)
          .fontColor('#6750A4')
          .backgroundColor(Color.Transparent)
          .onClick(() => this.gridMode = !this.gridMode)
        Button('排序')
          .fontSize(14)
          .fontColor('#6750A4')
          .backgroundColor(Color.Transparent)
          .onClick(() => this.showSortPanel = !this.showSortPanel)
      }
      .height(64)
      .padding({ left: 10, right: 8 })
      .width('100%')

      if (this.searching) {
        TextInput({ placeholder: '在当前文件夹中搜索', text: this.query })
          .height(48)
          .margin({ left: 16, right: 16, bottom: 10 })
          .backgroundColor('#F3EDF7')
          .borderRadius(24)
          .onChange((value: string) => {
            this.query = value;
            this.refresh();
          })
      }

      Scroll() {
        Text(this.relativePath())
          .fontSize(14)
          .fontColor('#49454F')
          .padding({ left: 18, right: 18, top: 8, bottom: 12 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .width('100%')
    }
    .backgroundColor('#FFFBFE')
    .width('100%')
  }

  @Builder
  private SortPanel() {
    Column() {
      this.SortChoice('名称 A–Z', SortMode.NAME_ASC)
      this.SortChoice('名称 Z–A', SortMode.NAME_DESC)
      this.SortChoice('最近修改', SortMode.TIME_DESC)
      this.SortChoice('文件大小', SortMode.SIZE_DESC)
    }
    .padding(8)
    .backgroundColor('#F7F2FA')
    .borderRadius(18)
    .margin({ left: 16, right: 16, bottom: 8 })
    .width('92%')
  }

  @Builder
  private SortChoice(label: string, mode: SortMode) {
    Button(`${this.sortMode === mode ? '✓ ' : ''}${label}`)
      .type(ButtonType.Normal)
      .fontSize(15)
      .fontColor('#1D1B20')
      .backgroundColor(Color.Transparent)
      .height(42)
      .width('100%')
      .onClick(() => {
        this.sortMode = mode;
        this.showSortPanel = false;
        this.refresh();
      })
  }

  @Builder
  private ListRow(item: FileItem) {
    Row() {
      Text(FormatUtils.icon(item.name, item.isDirectory))
        .fontSize(28)
        .width(52)
      Column() {
        Text(item.name)
          .fontSize(16)
          .fontColor('#1D1B20')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(item.isDirectory ? '文件夹' :
          `${FormatUtils.size(item.size)}  ·  ${FormatUtils.time(item.modifiedTime)}`)
          .fontSize(12)
          .fontColor('#79747E')
          .margin({ top: 4 })
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text('⋮')
        .fontSize(24)
        .fontColor('#49454F')
        .width(42)
        .textAlign(TextAlign.Center)
        .onClick(() => this.selected = item)
    }
    .height(68)
    .padding({ left: 12, right: 8 })
    .width('100%')
    .onClick(() => this.open(item))
    .gesture(LongPressGesture().onAction(() => this.selected = item))
  }

  @Builder
  private GridTile(item: FileItem) {
    Column() {
      Text(FormatUtils.icon(item.name, item.isDirectory))
        .fontSize(42)
        .height(58)
      Text(item.name)
        .fontSize(14)
        .fontColor('#1D1B20')
        .maxLines(2)
        .textAlign(TextAlign.Center)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .justifyContent(FlexAlign.Center)
    .padding(8)
    .height(112)
    .backgroundColor('#F7F2FA')
    .borderRadius(16)
    .onClick(() => this.open(item))
    .gesture(LongPressGesture().onAction(() => this.selected = item))
  }

  @Builder
  private EmptyState() {
    Column({ space: 14 }) {
      Text(this.query.length > 0 ? '🔎' : '📂').fontSize(56)
      Text(this.query.length > 0 ? '没有匹配项' : '工作区还是空的')
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor('#1D1B20')
      Text(this.query.length > 0 ? '换个关键词试试' : '从系统文件选择器导入，或新建文件夹')
        .fontSize(14)
        .fontColor('#79747E')
      if (this.query.length === 0) {
        Button('导入文件')
          .backgroundColor('#6750A4')
          .fontColor(Color.White)
          .onClick(() => this.importFiles())
      }
    }
    .justifyContent(FlexAlign.Center)
    .width('100%')
    .height('100%')
  }

  @Builder
  private BottomActions() {
    Column() {
      Divider().color('#CAC4D0')
      Row() {
        Button('导入')
          .backgroundColor('#6750A4')
          .fontColor(Color.White)
          .onClick(() => this.importFiles())
        Button('新建')
          .fontColor('#6750A4')
          .backgroundColor('#EADDFF')
          .bindMenu([
            {
              value: '新建文件夹',
              action: () => this.openNameDialog(NameDialogMode.NEW_FOLDER)
            },
            {
              value: '新建文本文件',
              action: () => this.openNameDialog(NameDialogMode.NEW_FILE)
            }
          ])
        if (this.clipboard !== undefined) {
          Button('粘贴')
            .fontColor('#6750A4')
            .backgroundColor('#EADDFF')
            .onClick(() => this.paste())
        }
        Button('关于')
          .fontColor('#49454F')
          .backgroundColor(Color.Transparent)
          .onClick(() => this.showAbout = true)
      }
      .justifyContent(FlexAlign.SpaceEvenly)
      .height(72)
      .width('100%')
    }
    .backgroundColor('#FFFBFE')
  }

  @Builder
  private SelectionSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
        .onClick(() => this.selected = undefined)
      Column() {
        Row() {
          Text(this.selected !== undefined ? FormatUtils.icon(
            this.selected.name, this.selected.isDirectory) : '')
            .fontSize(32)
          Column() {
            Text(this.selected?.name ?? '')
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .maxLines(2)
            Text(this.selected?.isDirectory ? '文件夹' :
              `${FormatUtils.size(this.selected?.size ?? 0)} · ${FormatUtils.time(
                this.selected?.modifiedTime ?? 0)}`)
              .fontSize(13)
              .fontColor('#79747E')
              .margin({ top: 4 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .padding({ bottom: 16 })
        Row() {
          Button('复制').onClick(() => this.setClipboard(false))
          Button('剪切').onClick(() => this.setClipboard(true))
          Button('重命名').onClick(() => this.openNameDialog(NameDialogMode.RENAME))
        }
        .width('100%')
        .justifyContent(FlexAlign.SpaceEvenly)
        Row() {
          if (this.selected !== undefined && !this.selected.isDirectory) {
            Button('导出')
              .backgroundColor('#6750A4')
              .fontColor(Color.White)
              .onClick(() => this.exportSelected())
          }
          Button('删除')
            .fontColor('#BA1A1A')
            .backgroundColor('#FFDAD6')
            .onClick(() => this.confirmDelete())
          Button('关闭')
            .fontColor('#49454F')
            .backgroundColor(Color.Transparent)
            .onClick(() => this.selected = undefined)
        }
        .margin({ top: 12 })
        .width('100%')
        .justifyContent(FlexAlign.SpaceEvenly)
      }
      .padding(22)
      .backgroundColor('#FFFBFE')
      .borderRadius({ topLeft: 28, topRight: 28 })
      .width('100%')
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private NameDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#66000000')
      Column() {
        Text(this.nameDialogMode === NameDialogMode.NEW_FOLDER ? '新建文件夹' :
          this.nameDialogMode === NameDialogMode.NEW_FILE ? '新建文本文件' : '重命名')
          .fontSize(22)
          .fontWeight(FontWeight.Medium)
          .width('100%')
        TextInput({
          placeholder: this.nameDialogMode === NameDialogMode.NEW_FILE ? '例如：笔记.txt' : '输入名称',
          text: this.nameInput
        })
          .margin({ top: 20 })
          .onChange((value: string) => this.nameInput = value)
        Row() {
          Button('取消')
            .fontColor('#6750A4')
            .backgroundColor(Color.Transparent)
            .onClick(() => this.nameDialogMode = NameDialogMode.NONE)
          Button('确定')
            .backgroundColor('#6750A4')
            .fontColor(Color.White)
            .enabled(this.nameInput.trim().length > 0)
            .onClick(() => this.confirmNameDialog())
        }
        .margin({ top: 22 })
        .justifyContent(FlexAlign.End)
        .width('100%')
      }
      .padding(24)
      .backgroundColor('#FFFBFE')
      .borderRadius(28)
      .width('86%')
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private AboutDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#66000000')
      Column({ space: 12 }) {
        Text('Material Files').fontSize(24).fontWeight(FontWeight.Medium)
        Text('HarmonyOS 6.1 清洁室实现')
          .fontSize(15)
          .fontColor('#6750A4')
        Text('本应用只管理自己的沙箱工作区。导入和导出必须经过系统文件选择器，由你明确授权；不会申请系统级全盘文件管理权限。')
          .fontSize(14)
          .fontColor('#49454F')
          .lineHeight(22)
        Text('module: materialfiles @ com.razor.app')
          .fontSize(12)
          .fontColor('#79747E')
        Button('知道了')
          .margin({ top: 10 })
          .backgroundColor('#6750A4')
          .fontColor(Color.White)
          .onClick(() => this.showAbout = false)
      }
      .alignItems(HorizontalAlign.Start)
      .padding(24)
      .backgroundColor('#FFFBFE')
      .borderRadius(28)
      .width('86%')
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack() {
      Column() {
        this.TopBar()
        if (this.showSortPanel) {
          this.SortPanel()
        }
        if (this.items.length === 0) {
          this.EmptyState()
        } else if (this.gridMode) {
          Grid() {
            ForEach(this.items, (item: FileItem) => {
              GridItem() {
                this.GridTile(item)
              }
            }, (item: FileItem) => item.path)
          }
          .columnsTemplate('1fr 1fr 1fr')
          .columnsGap(10)
          .rowsGap(10)
          .padding({ left: 12, right: 12, bottom: 12 })
          .layoutWeight(1)
          .width('100%')
        } else {
          List() {
            ForEach(this.items, (item: FileItem) => {
              ListItem() {
                this.ListRow(item)
              }
            }, (item: FileItem) => item.path)
          }
          .divider({ strokeWidth: 0.5, color: '#E7E0EC', startMargin: 64 })
          .layoutWeight(1)
          .width('100%')
        }
        this.BottomActions()
      }
      .backgroundColor('#FFFBFE')
      .width('100%')
      .height('100%')

      if (this.selected !== undefined) {
        this.SelectionSheet()
      }
      if (this.nameDialogMode !== NameDialogMode.NONE) {
        this.NameDialog()
      }
      if (this.showAbout) {
        this.AboutDialog()
      }
      if (this.busy) {
        Column({ space: 12 }) {
          LoadingProgress().width(42).height(42).color('#6750A4')
          Text('正在处理…').fontSize(14).fontColor('#49454F')
        }
        .justifyContent(FlexAlign.Center)
        .width('100%')
        .height('100%')
        .backgroundColor('#99FFFBFE')
      }
    }
    .width('100%')
    .height('100%')
  }
}
