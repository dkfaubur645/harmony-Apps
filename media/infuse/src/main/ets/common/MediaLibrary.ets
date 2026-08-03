/**
 * MediaLibrary.ets - 媒体库（单例）
 *
 * 用 @ohos.data.preferences 持久化三类数据：
 *   videos   本地导入 / 直链 / WebDAV 添加的视频条目
 *   sources  WebDAV 网络源
 *   collections 用户合集
 * 提供播放进度回写（断点续播）、"继续观看"排序、收藏、筛选与搜索。
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { VideoItem, WebDavSource, Collection, LibraryFilter, LibrarySort, SourceType } from '../model/Models';

const TAG = 'MediaLibrary';
const STORE = 'infuse_library';
const KEY_VIDEOS = 'videos';
const KEY_SOURCES = 'sources';
const KEY_COLLECTIONS = 'collections';

export class MediaLibrary {
  private static instance: MediaLibrary | null = null;

  static getInstance(): MediaLibrary {
    if (MediaLibrary.instance === null) {
      MediaLibrary.instance = new MediaLibrary();
    }
    return MediaLibrary.instance;
  }

  private store: preferences.Preferences | null = null;
  private videos: VideoItem[] = [];
  private sources: WebDavSource[] = [];
  private collections: Collection[] = [];

  async init(context: common.UIAbilityContext): Promise<void> {
    if (this.store !== null) {
      return;
    }
    this.store = await preferences.getPreferences(context, STORE);
    this.videos = MediaLibrary.parseVideos(await this.store.get(KEY_VIDEOS, '[]') as string);
    this.sources = MediaLibrary.parseSources(await this.store.get(KEY_SOURCES, '[]') as string);
    this.collections = MediaLibrary.parseCollections(await this.store.get(KEY_COLLECTIONS, '[]') as string);
    hilog.info(0x0001, TAG, 'library loaded: %{public}d videos, %{public}d sources, %{public}d collections',
      this.videos.length, this.sources.length, this.collections.length);
  }

  // ---------------- 视频 ----------------

  getVideos(): VideoItem[] {
    return this.videos.slice();
  }

  /** 最近播放（有 lastPlayedAt 且未播完 95% 的排前面） */
  getContinueWatching(): VideoItem[] {
    return this.videos
      .filter((v: VideoItem) => v.lastPlayedAt > 0 &&
        (v.durationMs === 0 || v.resumeMs < v.durationMs * 0.95))
      .sort((a: VideoItem, b: VideoItem) => b.lastPlayedAt - a.lastPlayedAt)
      .slice(0, 10);
  }

  /** 最近添加 */
  getRecentlyAdded(limit: number): VideoItem[] {
    return this.videos
      .slice()
      .sort((a: VideoItem, b: VideoItem) => b.addedAt - a.addedAt)
      .slice(0, limit);
  }

  getFavorites(): VideoItem[] {
    return this.videos.filter((v: VideoItem) => v.favorite);
  }

  /** 按筛选 + 排序返回媒体库 */
  query(filter: LibraryFilter, sort: LibrarySort): VideoItem[] {
    let list = this.videos.slice();
    switch (filter) {
      case LibraryFilter.UNWATCHED:
        list = list.filter((v: VideoItem) => !v.watched && (v.durationMs === 0 || v.resumeMs < v.durationMs * 0.95));
        break;
      case LibraryFilter.WATCHED:
        list = list.filter((v: VideoItem) => v.watched || (v.durationMs > 0 && v.resumeMs >= v.durationMs * 0.95));
        break;
      case LibraryFilter.FAVORITES:
        list = list.filter((v: VideoItem) => v.favorite);
        break;
      case LibraryFilter.LOCAL:
        list = list.filter((v: VideoItem) => v.source === SourceType.LOCAL);
        break;
      case LibraryFilter.URL:
        list = list.filter((v: VideoItem) => v.source === SourceType.URL);
        break;
      case LibraryFilter.WEBDAV:
        list = list.filter((v: VideoItem) => v.source === SourceType.WEBDAV);
        break;
      default:
        break;
    }
    switch (sort) {
      case LibrarySort.RECENT_ADDED:
        list.sort((a: VideoItem, b: VideoItem) => b.addedAt - a.addedAt);
        break;
      case LibrarySort.RECENT_PLAYED:
        list.sort((a: VideoItem, b: VideoItem) => b.lastPlayedAt - a.lastPlayedAt);
        break;
      case LibrarySort.TITLE:
        list.sort((a: VideoItem, b: VideoItem) => a.title.localeCompare(b.title));
        break;
      case LibrarySort.DURATION:
        list.sort((a: VideoItem, b: VideoItem) => b.durationMs - a.durationMs);
        break;
      default:
        break;
    }
    return list;
  }

  /** 标题/文件名搜索 */
  search(keyword: string): VideoItem[] {
    const k = keyword.trim().toLowerCase();
    if (k === '') {
      return [];
    }
    return this.videos.filter((v: VideoItem) =>
      v.title.toLowerCase().includes(k) || v.fileName.toLowerCase().includes(k));
  }

  async addVideo(item: VideoItem): Promise<void> {
    const idx = this.videos.findIndex((v: VideoItem) => v.id === item.id);
    if (idx >= 0) {
      const prev = this.videos[idx];
      item.favorite = prev.favorite;
      item.addedAt = prev.addedAt;
      item.metaPoster = prev.metaPoster !== '' ? prev.metaPoster : item.metaPoster;
      this.videos[idx] = item;
    } else {
      if (item.addedAt === 0) {
        item.addedAt = Date.now();
      }
      this.videos.unshift(item);
    }
    await this.persistVideos();
  }

  async removeVideo(id: string): Promise<void> {
    this.videos = this.videos.filter((v: VideoItem) => v.id !== id);
    // 从所有合集中移除
    for (const c of this.collections) {
      c.videoIds = c.videoIds.filter((x: string) => x !== id);
    }
    await this.persistVideos();
    await this.persistCollections();
  }

  async clearVideos(): Promise<void> {
    this.videos = [];
    await this.persistVideos();
  }

  /** 播放器退出时回写进度 */
  async updateProgress(id: string, resumeMs: number, durationMs: number): Promise<void> {
    const v = this.videos.find((x: VideoItem) => x.id === id);
    if (!v) {
      return;
    }
    v.resumeMs = resumeMs;
    if (durationMs > 0) {
      v.durationMs = durationMs;
    }
    v.watched = durationMs > 0 && resumeMs >= durationMs * 0.95;
    v.lastPlayedAt = Date.now();
    await this.persistVideos();
  }

  async toggleFavorite(id: string): Promise<boolean> {
    const v = this.videos.find((x: VideoItem) => x.id === id);
    if (!v) {
      return false;
    }
    v.favorite = !v.favorite;
    await this.persistVideos();
    return v.favorite;
  }

  /** 回填元数据（海报/标题），不覆盖用户已有信息之外字段 */
  async applyMeta(id: string, poster: string, metaTitle: string): Promise<void> {
    const v = this.videos.find((x: VideoItem) => x.id === id);
    if (!v) {
      return;
    }
    if (poster !== '') {
      v.metaPoster = poster;
    }
    if (metaTitle !== '') {
      v.metaTitle = metaTitle;
    }
    await this.persistVideos();
  }

  // ---------------- 合集 ----------------

  getCollections(): Collection[] {
    return this.collections.slice();
  }

  async addCollection(name: string): Promise<Collection | null> {
    const n = name.trim();
    if (n === '') {
      return null;
    }
    const c = new Collection();
    c.id = Date.now().toString() + Math.floor(Math.random() * 10000).toString();
    c.name = n;
    this.collections.push(c);
    await this.persistCollections();
    return c;
  }

  async renameCollection(id: string, name: string): Promise<void> {
    const c = this.collections.find((x: Collection) => x.id === id);
    if (c && name.trim() !== '') {
      c.name = name.trim();
      await this.persistCollections();
    }
  }

  async removeCollection(id: string): Promise<void> {
    this.collections = this.collections.filter((c: Collection) => c.id !== id);
    await this.persistCollections();
  }

  /** 往合集添加/移除视频，返回是否已加入 */
  async toggleInCollection(collId: string, videoId: string): Promise<boolean> {
    const c = this.collections.find((x: Collection) => x.id === collId);
    if (!c) {
      return false;
    }
    const idx = c.videoIds.indexOf(videoId);
    if (idx >= 0) {
      c.videoIds.splice(idx, 1);
    } else {
      c.videoIds.unshift(videoId);
    }
    await this.persistCollections();
    return idx < 0;
  }

  /** 合集成员（按加入顺序） */
  collectionVideos(collId: string): VideoItem[] {
    const c = this.collections.find((x: Collection) => x.id === collId);
    if (!c) {
      return [];
    }
    const out: VideoItem[] = [];
    for (const id of c.videoIds) {
      const v = this.videos.find((x: VideoItem) => x.id === id);
      if (v) {
        out.push(v);
      }
    }
    return out;
  }

  // ---------------- 网络源 ----------------

  getSources(): WebDavSource[] {
    return this.sources.slice();
  }

  async addSource(src: WebDavSource): Promise<void> {
    const idx = this.sources.findIndex((s: WebDavSource) => s.id === src.id);
    if (idx >= 0) {
      this.sources[idx] = src;
    } else {
      this.sources.push(src);
    }
    await this.persistSources();
  }

  async removeSource(id: string): Promise<void> {
    this.sources = this.sources.filter((s: WebDavSource) => s.id !== id);
    await this.persistSources();
  }

  // ---------------- 内部 ----------------

  private async persistVideos(): Promise<void> {
    if (!this.store) {
      return;
    }
    await this.store.put(KEY_VIDEOS, JSON.stringify(this.videos));
    await this.store.flush();
  }

  private async persistSources(): Promise<void> {
    if (!this.store) {
      return;
    }
    await this.store.put(KEY_SOURCES, JSON.stringify(this.sources));
    await this.store.flush();
  }

  private async persistCollections(): Promise<void> {
    if (!this.store) {
      return;
    }
    await this.store.put(KEY_COLLECTIONS, JSON.stringify(this.collections));
    await this.store.flush();
  }

  private static parseVideos(json: string): VideoItem[] {
    try {
      const arr = JSON.parse(json) as object[];
      return arr.map((o: object) => VideoItem.fromJson(o));
    } catch (e) {
      return [];
    }
  }

  private static parseSources(json: string): WebDavSource[] {
    try {
      const arr = JSON.parse(json) as object[];
      return arr.map((o: object) => WebDavSource.fromJson(o));
    } catch (e) {
      return [];
    }
  }

  private static parseCollections(json: string): Collection[] {
    try {
      const arr = JSON.parse(json) as object[];
      return arr.map((o: object) => Collection.fromJson(o));
    } catch (e) {
      return [];
    }
  }
}
