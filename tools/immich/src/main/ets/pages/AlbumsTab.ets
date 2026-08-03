/**
 * AlbumsTab.ets - 相册列表
 *
 * 2 列卡片网格：封面 + 标题 + 数量 + 共享图标。
 * 浮动 + 按钮创建相册（弹出命名对话框）。
 */
import { router, promptAction } from '@kit.ArkUI';
import { ImmichApi } from '../network/ImmichApi';
import { Theme } from '../common/Theme';
import { ThumbnailLoader } from '../common/ThumbnailLoader';
import { AlbumResponseDto, AlbumParams, ThumbnailSize } from '../model/Models';
import { Formatters } from './components/Formatters';

@Component
export struct AlbumsTab {
  @State private albums: AlbumResponseDto[] = [];
  @State private loading: boolean = true;
  @State private showCreate: boolean = false;
  @State private newName: string = '';

  async aboutToAppear(): Promise<void> {
    await this.loadAlbums();
  }

  onPageShow(): void {
    // 从相册详情返回后刷新（数量可能变化）
    this.loadAlbums();
  }

  private async loadAlbums(): Promise<void> {
    this.loading = true;
    const res = await ImmichApi.getInstance().listAlbums();
    this.loading = false;
    if (res.ok && res.data !== null) {
      // 排序：共享在前，按更新时间倒序
      this.albums = res.data.sort((a: AlbumResponseDto, b: AlbumResponseDto) => {
        if (a.isShared !== b.isShared) {
          return a.isShared ? -1 : 1;
        }
        return b.updatedAt.localeCompare(a.updatedAt);
      });
    } else {
      promptAction.showToast({ message: res.error });
    }
  }

  private openAlbum(album: AlbumResponseDto): void {
    const params = new AlbumParams();
    params.albumId = album.id;
    params.albumName = album.albumName;
    router.pushUrl({ url: 'pages/AlbumDetailPage', params: params });
  }

  private async createAlbum(): Promise<void> {
    const name = this.newName.trim();
    if (name === '') {
      promptAction.showToast({ message: '请输入相册名称' });
      return;
    }
    const res = await ImmichApi.getInstance().createAlbum(name);
    if (res.ok && res.data !== null) {
      this.showCreate = false;
      this.newName = '';
      promptAction.showToast({ message: '相册已创建' });
      this.openAlbum(res.data);
    } else {
      promptAction.showToast({ message: res.error });
    }
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        // 标题栏
        Row() {
          Text('相册')
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.TEXT)
          Blank()
          Text('＋')
            .fontSize(24)
            .fontColor(Theme.BRAND)
            .padding({ left: 8, right: 8 })
            .onClick(() => { this.showCreate = true; this.newName = ''; })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 14, bottom: 10 })

        if (this.loading) {
          Column({ space: 10 }) {
            LoadingProgress().width(36).height(36).color(Theme.BRAND)
            Text('加载相册...').fontSize(13).fontColor(Theme.TEXT_SECONDARY)
          }
          .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else if (this.albums.length === 0) {
          this.EmptyState()
        } else {
          this.AlbumGrid()
        }
      }
      .width('100%')
      .height('100%')

      // 创建相册对话框
      if (this.showCreate) {
        this.CreateDialog()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.BLACK)
  }

  @Builder
  AlbumGrid() {
    Scroll() {
      Grid() {
        ForEach(this.albums, (album: AlbumResponseDto) => {
          GridItem() {
            this.AlbumCard(album)
          }
        }, (album: AlbumResponseDto) => album.id + album.assetCount + album.updatedAt)
      }
      .columnsTemplate('repeat(2, 1fr)')
      .columnsGap(10)
      .rowsGap(14)
      .padding({ left: 12, right: 12, bottom: 24 })
      .layoutWeight(1)
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
  }

  @Builder
  AlbumCard(album: AlbumResponseDto) {
    Column({ space: 8 }) {
      AlbumCover({ thumbnailId: album.thumbnailAssetId, name: album.albumName })
      Row() {
        Column({ space: 2 }) {
          Text(album.albumName)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.TEXT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`${album.assetCount} 项`)
            .fontSize(11)
            .fontColor(Theme.TEXT_SECONDARY)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        if (album.isShared) {
          Text('👥').fontSize(14)
        }
      }
      .width('100%')
    }
    .width('100%')
    .onClick(() => this.openAlbum(album))
  }

  @Builder
  EmptyState() {
    Column({ space: 12 }) {
      Text('🗂️').fontSize(56)
      Text('暂无相册').fontSize(15).fontColor(Theme.TEXT_SECONDARY)
      Button('创建相册')
        .fontSize(13)
        .fontColor(Theme.BLACK)
        .backgroundColor(Theme.BRAND)
        .borderRadius(18)
        .height(36)
        .margin({ top: 4 })
        .onClick(() => { this.showCreate = true; this.newName = ''; })
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  CreateDialog() {
    Stack({ alignContent: Alignment.Center }) {
      // 遮罩
      Stack()
        .width('100%')
        .height('100%')
        .backgroundColor('#00000099')
        .onClick(() => { this.showCreate = false; })

      Column({ space: 16 }) {
        Text('新建相册').fontSize(17).fontWeight(FontWeight.Bold).fontColor(Theme.TEXT)
        TextInput({ placeholder: '相册名称', text: this.newName })
          .height(44)
          .fontSize(15)
          .fontColor(Theme.TEXT)
          .backgroundColor(Theme.ELEVATED)
          .borderRadius(8)
          .padding({ left: 12, right: 12 })
          .onChange((v: string) => { this.newName = v; })
        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(40)
            .fontSize(14)
            .fontColor(Theme.TEXT_SECONDARY)
            .backgroundColor(Theme.ELEVATED)
            .borderRadius(8)
            .onClick(() => { this.showCreate = false; })
          Button('创建')
            .layoutWeight(1)
            .height(40)
            .fontSize(14)
            .fontColor(Theme.BLACK)
            .backgroundColor(Theme.BRAND)
            .borderRadius(8)
            .onClick(() => this.createAlbum())
        }
        .width('100%')
      }
      .width('80%')
      .padding(20)
      .backgroundColor(Theme.CARD)
      .borderRadius(14)
    }
    .width('100%')
    .height('100%')
  }
}

/** 相册封面（鉴权缩略图） */
@Component
struct AlbumCover {
  @Prop thumbnailId: string;
  @Prop name: string;
  @State private url: string = '';

  aboutToAppear(): void {
    if (this.thumbnailId === '') {
      return;
    }
    const cached = ThumbnailLoader.get(this.thumbnailId, ThumbnailSize.PREVIEW);
    if (cached !== '') {
      this.url = cached;
    } else {
      ThumbnailLoader.loadImage(this.thumbnailId, ThumbnailSize.PREVIEW, (u: string) => { this.url = u; });
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.url !== '') {
        Image(this.url)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .borderRadius(10)
          .draggable(false)
      } else {
        Stack()
          .width('100%')
          .height('100%')
          .borderRadius(10)
          .backgroundColor(Theme.ELEVATED)
        if (this.thumbnailId === '') {
          Text('🗂️').fontSize(28).opacity(0.4)
        }
      }
    }
    .width('100%')
    .aspectRatio(1)
  }
}
