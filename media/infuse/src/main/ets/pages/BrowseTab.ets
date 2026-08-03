/**
 * BrowseTab.ets - 浏览页（Tab 2）
 *
 * WebDAV 源列表 + 目录浏览（面包屑导航），点视频串流播放。
 * 顶部"导入 / ＋直链 / ＋添加源"由 Index 提供。
 */
import { picker } from '@kit.CoreFileKit';
import { promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import {
  VideoItem, WebDavSource, DavEntry, SourceType, cleanTitle, isVideoFile
} from '../model/Models';
import { MediaLibrary } from '../common/MediaLibrary';
import { WebDavClient } from '../network/WebDavClient';
import { Formatters } from './components/Formatters';

@Component
export struct BrowseTab {
  private lib: MediaLibrary = MediaLibrary.getInstance();

  @Prop sources: WebDavSource[];
  // 由父组件 Index 驱动的触发器
  @Link showAddSource: boolean;
  @Link showAddUrl: boolean;
  @Link @Watch('onImportTickChange') importTick: number;

  // WebDAV 浏览态
  @State browsingSource: WebDavSource | null = null;
  @State davPath: string = '/';
  @State davEntries: DavEntry[] = [];
  @State davLoading: boolean = false;

  // 表单
  @State formName: string = '';
  @State formUrl: string = '';
  @State formUser: string = '';
  @State formPass: string = '';

  onPlay: (item: VideoItem, queue: VideoItem[], index: number) => void =
    (item: VideoItem, q: VideoItem[], i: number) => {};
  onChange: () => void = () => {};

  /** importTick 自增时由 @Watch 触发导入 */
  onImportTickChange(): void {
    this.importLocal();
  }

  build() {
    Column({ space: 10 }) {
      if (this.browsingSource === null) {
        this.SourceList()
      } else {
        this.DirBrowser()
      }
    }
    .width('100%').height('100%')
    .padding({ left: 16, right: 16, bottom: 16 })
    .bindSheet($$this.showAddSource, this.AddSourceSheet(), {
      height: 480, dragBar: true, backgroundColor: $r('app.color.bg_card')
    })
    .bindSheet($$this.showAddUrl, this.AddUrlSheet(), {
      height: 320, dragBar: true, backgroundColor: $r('app.color.bg_card')
    })
  }

  // ---------- 源列表 ----------
  @Builder
  SourceList() {
    Column({ space: 12 }) {
      Text('网络源').fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
      if (this.sources.length === 0) {
        Column({ space: 10 }) {
          Text('🗄️').fontSize(46)
          Text('还没有网络源').fontSize(15).fontColor($r('app.color.text_primary'))
          Text('添加 NAS / WebDAV 共享，直接串流播放，无需下载')
            .fontSize(12).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        List({ space: 10 }) {
          ForEach(this.sources, (s: WebDavSource) => {
            ListItem() {
              Row({ space: 12 }) {
                Text('🗄️').fontSize(22)
                Column({ space: 2 }) {
                  Text(s.name).fontSize(15).fontColor($r('app.color.text_primary'))
                  Text(s.baseUrl).fontSize(11).fontColor($r('app.color.text_secondary'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Text('删').fontSize(13).fontColor($r('app.color.text_secondary')).padding(8)
                  .onClick(() => {
                    this.lib.removeSource(s.id).then(() => this.onChange());
                  })
              }
              .width('100%').padding(14)
              .borderRadius(12).backgroundColor($r('app.color.bg_card'))
              .onClick(() => this.browse(s, '/'))
            }
          }, (s: WebDavSource) => s.id)
        }
        .layoutWeight(1).width('100%')
      }
    }
    .width('100%').layoutWeight(1)
  }

  // ---------- 目录浏览 ----------
  @Builder
  DirBrowser() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Button('↑ 上级').fontSize(12).height(30).backgroundColor($r('app.color.bg_elevated'))
          .onClick(() => this.davUp())
        Text(this.browsingSource !== null ? this.browsingSource.name + this.davPath : '')
          .fontSize(12).fontColor($r('app.color.text_secondary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      }.width('100%')

      if (this.davLoading) {
        Column() {
          LoadingProgress().width(36).height(36).color($r('app.color.brand_primary'))
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else if (this.davEntries.length === 0) {
        Column({ space: 8 }) {
          Text('📂').fontSize(40)
          Text('空目录').fontSize(13).fontColor($r('app.color.text_secondary'))
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        List({ space: 8 }) {
          ForEach(this.davEntries, (e: DavEntry) => {
            ListItem() {
              Row({ space: 12 }) {
                Text(e.isDir ? '📁' : '🎬').fontSize(20)
                Column({ space: 2 }) {
                  Text(e.name).fontSize(14).fontColor($r('app.color.text_primary'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (!e.isDir && Formatters.fmtSize(e.sizeBytes) !== '') {
                    Text(Formatters.fmtSize(e.sizeBytes)).fontSize(11)
                      .fontColor($r('app.color.text_secondary'))
                  }
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Text('›').fontSize(16).fontColor($r('app.color.text_secondary'))
              }
              .width('100%').padding(12)
              .borderRadius(10).backgroundColor($r('app.color.bg_card'))
              .onClick(() => {
                const src = this.browsingSource;
                if (src === null) {
                  return;
                }
                if (e.isDir) {
                  this.browse(src, e.path);
                } else {
                  this.playDavFile(e);
                }
              })
            }
          }, (e: DavEntry) => e.path)
        }
        .layoutWeight(1).width('100%')
      }
    }
    .width('100%').layoutWeight(1)
  }

  // ---------- 弹层 ----------
  @Builder
  AddUrlSheet() {
    Column({ space: 14 }) {
      Text('添加视频直链').fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).margin({ top: 8 })
      TextInput({ placeholder: '标题（可选）', text: $$this.formName })
        .height(42).backgroundColor($r('app.color.bg_dark')).fontColor($r('app.color.text_primary'))
      TextInput({ placeholder: 'https://.../movie.mp4 或 .m3u8', text: $$this.formUrl })
        .height(42).backgroundColor($r('app.color.bg_dark')).fontColor($r('app.color.text_primary'))
      Button('保存到媒体库').width('100%').height(44)
        .backgroundColor($r('app.color.brand_primary')).fontColor('#2A1205')
        .onClick(() => this.addUrlVideo())
    }
    .width('100%').padding(16)
  }

  @Builder
  AddSourceSheet() {
    Column({ space: 12 }) {
      Text('添加 WebDAV 源').fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).margin({ top: 8 })
      TextInput({ placeholder: '名称，如：家里的 NAS', text: $$this.formName })
        .height(42).backgroundColor($r('app.color.bg_dark')).fontColor($r('app.color.text_primary'))
      TextInput({ placeholder: '地址 https://host:port/dav', text: $$this.formUrl })
        .height(42).backgroundColor($r('app.color.bg_dark')).fontColor($r('app.color.text_primary'))
      TextInput({ placeholder: '用户名（可选）', text: $$this.formUser })
        .height(42).backgroundColor($r('app.color.bg_dark')).fontColor($r('app.color.text_primary'))
      TextInput({ placeholder: '密码（可选）', text: $$this.formPass })
        .type(InputType.Password)
        .height(42).backgroundColor($r('app.color.bg_dark')).fontColor($r('app.color.text_primary'))
      Button('保存').width('100%').height(44)
        .backgroundColor($r('app.color.brand_primary')).fontColor('#2A1205')
        .onClick(() => this.saveSource())
      Text('提示：账号密码仅保存在本机，用于访问你的私有共享。SMB/NFS 协议暂未支持。')
        .fontSize(11).fontColor($r('app.color.text_secondary'))
    }
    .width('100%').padding(16)
  }

  // ---------- 行为 ----------
  async importLocal(): Promise<void> {
    try {
      const docPicker = new picker.DocumentViewPicker(getContext(this));
      const uris = await docPicker.select({
        maxSelectNumber: 20,
        fileSuffixFilters: ['视频|.mp4,.mkv,.mov,.webm,.avi,.ts,.m4v,.flv,.rmvb']
      });
      let added = 0;
      for (const uri of uris) {
        const fileName = Formatters.nameOfUri(uri);
        if (!isVideoFile(fileName)) {
          continue;
        }
        const item = new VideoItem();
        item.id = uri;
        item.uri = uri;
        item.fileName = fileName;
        item.title = cleanTitle(fileName);
        item.source = SourceType.LOCAL;
        await this.lib.addVideo(item);
        added++;
      }
      if (added > 0) {
        promptAction.showToast({ message: `已导入 ${added} 个视频` });
        this.onChange();
      }
    } catch (e) {
      promptAction.showToast({ message: '导入已取消或失败' });
    }
  }

  async addUrlVideo(): Promise<void> {
    const url = this.formUrl.trim();
    if (!url.startsWith('http')) {
      promptAction.showToast({ message: '请输入 http(s) 直链' });
      return;
    }
    const item = new VideoItem();
    item.id = url;
    item.uri = url;
    item.fileName = Formatters.nameOfUri(url);
    item.title = this.formName.trim() !== '' ? this.formName.trim() : cleanTitle(item.fileName);
    item.source = SourceType.URL;
    await this.lib.addVideo(item);
    this.showAddUrl = false;
    this.formName = '';
    this.formUrl = '';
    this.onChange();
  }

  async saveSource(): Promise<void> {
    const base = this.formUrl.trim();
    if (!base.startsWith('http')) {
      promptAction.showToast({ message: '地址需以 http(s):// 开头' });
      return;
    }
    const src = new WebDavSource();
    src.id = util.generateRandomUUID();
    src.name = this.formName.trim() !== '' ? this.formName.trim() : base;
    src.baseUrl = base;
    src.username = this.formUser.trim();
    src.password = this.formPass;
    await this.lib.addSource(src);
    this.showAddSource = false;
    this.formName = '';
    this.formUrl = '';
    this.formUser = '';
    this.formPass = '';
    this.onChange();
    promptAction.showToast({ message: '网络源已保存' });
  }

  async browse(src: WebDavSource, path: string): Promise<void> {
    this.browsingSource = src;
    this.davPath = path;
    this.davLoading = true;
    const entries = await WebDavClient.list(src, path);
    this.davLoading = false;
    if (entries === null) {
      promptAction.showToast({ message: '连接失败，请检查地址与账号' });
      return;
    }
    this.davEntries = entries;
  }

  davUp(): void {
    if (this.browsingSource === null) {
      return;
    }
    if (this.davPath === '/' || this.davPath === '') {
      this.browsingSource = null;
      this.davEntries = [];
      return;
    }
    const trimmed = this.davPath.replace(/\/$/, '');
    const i = trimmed.lastIndexOf('/');
    const parent = i <= 0 ? '/' : trimmed.substring(0, i + 1);
    this.browse(this.browsingSource, parent);
  }

  async playDavFile(entry: DavEntry): Promise<void> {
    const src = this.browsingSource;
    if (src === null) {
      return;
    }
    const item = new VideoItem();
    item.id = src.id + '|' + entry.path;
    item.uri = WebDavClient.fileUrl(src, entry.path);
    item.fileName = entry.name;
    item.title = cleanTitle(entry.name);
    item.source = SourceType.WEBDAV;
    item.sizeBytes = entry.sizeBytes;
    item.authHeader = WebDavClient.authHeader(src);
    item.sourceBase = src.baseUrl;
    item.sourcePath = entry.path;
    await this.lib.addVideo(item);
    // 队列 = 当前目录下所有视频
    const queue: VideoItem[] = [];
    let idx = 0;
    for (const e of this.davEntries) {
      if (!e.isDir && isVideoFile(e.name)) {
        const q = new VideoItem();
        q.id = src.id + '|' + e.path;
        q.uri = WebDavClient.fileUrl(src, e.path);
        q.fileName = e.name;
        q.title = cleanTitle(e.name);
        q.source = SourceType.WEBDAV;
        q.sizeBytes = e.sizeBytes;
        q.authHeader = WebDavClient.authHeader(src);
        q.sourceBase = src.baseUrl;
        q.sourcePath = e.path;
        if (e.path === entry.path) {
          idx = queue.length;
        }
        queue.push(q);
      }
    }
    this.onPlay(item, queue, idx);
  }

  /** 供 Index 调用：退出浏览回到源列表 */
  exitBrowse(): void {
    this.browsingSource = null;
    this.davEntries = [];
  }
}
