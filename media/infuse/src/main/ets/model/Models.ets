/**
 * Models.ets - 全局数据模型
 */

/** 媒体来源类型 */
export enum SourceType {
  LOCAL = 'LOCAL',       // 通过文件选择器导入的本地文件
  WEBDAV = 'WEBDAV',     // WebDAV 网络共享
  URL = 'URL'            // 直接输入的 http(s) 直链
}

/** 视频条目（媒体库最小单元） */
export class VideoItem {
  /** 唯一 id：LOCAL/URL 用 uri 本身；WEBDAV 用 server+path */
  id: string = '';
  /** 播放 uri：file:// 或 http(s):// */
  uri: string = '';
  /** 展示标题（经过文件名清洗） */
  title: string = '';
  /** 原始文件名 */
  fileName: string = '';
  source: SourceType = SourceType.LOCAL;
  /** 文件大小（字节），未知为 0 */
  sizeBytes: number = 0;
  /** 时长（毫秒），首次播放后回填 */
  durationMs: number = 0;
  /** 上次播放位置（毫秒） */
  resumeMs: number = 0;
  /** 最近播放时间戳，0 表示从未播放 */
  lastPlayedAt: number = 0;
  /** 加入媒体库时间戳 */
  addedAt: number = 0;
  /** 星标收藏 */
  favorite: boolean = false;
  /** 是否已看完（>= 95%） */
  watched: boolean = false;
  /** TMDB 海报相对路径（如 /abc.jpg），空则用本地生成海报 */
  metaPoster: string = '';
  /** 元数据标题（TMDB 抓取，区别于文件名清洗） */
  metaTitle: string = '';
  /** WebDAV 播放所需的 Authorization 头（Basic xxx），本地/直链为空 */
  authHeader: string = '';
  /** WebDAV 源的 baseUrl，用于定位同名字幕 */
  sourceBase: string = '';
  /** WebDAV 中该文件的相对路径 */
  sourcePath: string = '';

  static fromJson(o: object): VideoItem {
    const v = new VideoItem();
    const r = o as Record<string, Object>;
    v.id = (r['id'] as string) ?? '';
    v.uri = (r['uri'] as string) ?? '';
    v.title = (r['title'] as string) ?? '';
    v.fileName = (r['fileName'] as string) ?? '';
    v.source = (r['source'] as SourceType) ?? SourceType.LOCAL;
    v.sizeBytes = (r['sizeBytes'] as number) ?? 0;
    v.durationMs = (r['durationMs'] as number) ?? 0;
    v.resumeMs = (r['resumeMs'] as number) ?? 0;
    v.lastPlayedAt = (r['lastPlayedAt'] as number) ?? 0;
    v.addedAt = (r['addedAt'] as number) ?? 0;
    v.favorite = (r['favorite'] as boolean) ?? false;
    v.watched = (r['watched'] as boolean) ?? false;
    v.metaPoster = (r['metaPoster'] as string) ?? '';
    v.metaTitle = (r['metaTitle'] as string) ?? '';
    v.authHeader = (r['authHeader'] as string) ?? '';
    v.sourceBase = (r['sourceBase'] as string) ?? '';
    v.sourcePath = (r['sourcePath'] as string) ?? '';
    return v;
  }
}

/** 用户自定义合集（播放列表） */
export class Collection {
  id: string = '';
  name: string = '';
  /** 视频 id 列表 */
  videoIds: string[] = [];

  static fromJson(o: object): Collection {
    const c = new Collection();
    const r = o as Record<string, Object>;
    c.id = (r['id'] as string) ?? '';
    c.name = (r['name'] as string) ?? '';
    c.videoIds = (r['videoIds'] as string[]) ?? [];
    return c;
  }
}

/** WebDAV 网络源配置 */
export class WebDavSource {
  /** 唯一 id */
  id: string = '';
  /** 显示名，如 "家里的 NAS" */
  name: string = '';
  /** 根地址，如 https://nas.local:5006/dav */
  baseUrl: string = '';
  username: string = '';
  password: string = '';

  static fromJson(o: object): WebDavSource {
    const s = new WebDavSource();
    const r = o as Record<string, Object>;
    s.id = (r['id'] as string) ?? '';
    s.name = (r['name'] as string) ?? '';
    s.baseUrl = (r['baseUrl'] as string) ?? '';
    s.username = (r['username'] as string) ?? '';
    s.password = (r['password'] as string) ?? '';
    return s;
  }
}

/** WebDAV 目录浏览条目 */
export class DavEntry {
  name: string = '';
  /** 相对 baseUrl 的路径，目录以 / 结尾 */
  path: string = '';
  isDir: boolean = false;
  sizeBytes: number = 0;
}

/** 播放器传参（router params） */
export class PlayParams {
  /** 要播放的条目 */
  item: VideoItem = new VideoItem();
  /** 连续播放队列（可空数组 = 单集） */
  queue: VideoItem[] = [];
  /** 当前条目在队列中的下标 */
  queueIndex: number = 0;
}

/** 播放器应用设置（SettingsStore 持久化） */
export class AppSettings {
  // 手势
  gestureSeek: boolean = true;       // 左右滑动快进/快退
  gestureVolume: boolean = true;     // 右半屏上下滑调音量
  gestureBrightness: boolean = true; // 左半屏上下滑调亮度
  // 播放行为
  autoHideControls: boolean = true;  // 控制层自动隐藏
  autoHideMs: number = 3000;         // 自动隐藏延迟
  rememberPosition: boolean = true;  // 断点续播
  continuousPlay: boolean = true;    // 自动播放下一集
  defaultSpeed: number = 1.0;        // 默认倍速
  loopCurrent: boolean = false;      // 循环播放当前
  keepScreenOn: boolean = true;      // 播放时保持屏幕常亮
  seekStepSec: number = 30;          // 快进快退步长（秒）
  // 字幕
  subtitleSize: number = 18;         // 字幕字号
  subtitleColor: number = 0;         // 0 白 / 1 黄 / 2 青 / 3 绿
  subtitleBg: boolean = true;        // 字幕背景
  // 元数据
  tmdbKey: string = '';              // TMDB API Key（可选）

  static fromJson(o: object): AppSettings {
    const s = new AppSettings();
    const r = o as Record<string, Object>;
    s.gestureSeek = (r['gestureSeek'] as boolean) ?? true;
    s.gestureVolume = (r['gestureVolume'] as boolean) ?? true;
    s.gestureBrightness = (r['gestureBrightness'] as boolean) ?? true;
    s.autoHideControls = (r['autoHideControls'] as boolean) ?? true;
    s.autoHideMs = (r['autoHideMs'] as number) ?? 3000;
    s.rememberPosition = (r['rememberPosition'] as boolean) ?? true;
    s.continuousPlay = (r['continuousPlay'] as boolean) ?? true;
    s.defaultSpeed = (r['defaultSpeed'] as number) ?? 1.0;
    s.loopCurrent = (r['loopCurrent'] as boolean) ?? false;
    s.keepScreenOn = (r['keepScreenOn'] as boolean) ?? true;
    s.seekStepSec = (r['seekStepSec'] as number) ?? 30;
    s.subtitleSize = (r['subtitleSize'] as number) ?? 18;
    s.subtitleColor = (r['subtitleColor'] as number) ?? 0;
    s.subtitleBg = (r['subtitleBg'] as boolean) ?? true;
    s.tmdbKey = (r['tmdbKey'] as string) ?? '';
    return s;
  }
}

/** 播放器筛选条件 */
export enum LibraryFilter {
  ALL = 0,       // 全部
  UNWATCHED = 1, // 未看完
  WATCHED = 2,   // 已看完
  FAVORITES = 3, // 收藏
  LOCAL = 4,
  URL = 5,
  WEBDAV = 6
}

/** 播放器排序方式 */
export enum LibrarySort {
  RECENT_ADDED = 0,   // 最近添加
  RECENT_PLAYED = 1,  // 最近播放
  TITLE = 2,          // 标题
  DURATION = 3        // 时长
}

/** 支持的视频扩展名 */
export const VIDEO_EXTS: string[] =
  ['.mp4', '.mkv', '.mov', '.webm', '.avi', '.flv', '.ts', '.m4v', '.3gp', '.wmv', '.m3u8', '.rmvb', '.mpeg', '.mpg', '.vob'];

/** 字幕文件扩展名 */
export const SUBTITLE_EXTS: string[] = ['.srt', '.ass', '.ssa', '.vtt'];

export function isVideoFile(name: string): boolean {
  const n = name.toLowerCase();
  for (const e of VIDEO_EXTS) {
    if (n.endsWith(e)) {
      return true;
    }
  }
  return false;
}

export function isSubtitleFile(name: string): boolean {
  const n = name.toLowerCase();
  for (const e of SUBTITLE_EXTS) {
    if (n.endsWith(e)) {
      return true;
    }
  }
  return false;
}

/**
 * 文件名清洗为展示标题：
 * "The.Movie.2023.1080p.BluRay.x264.mkv" → "The Movie 2023"
 */
export function cleanTitle(fileName: string): string {
  let t = fileName;
  const dot = t.lastIndexOf('.');
  if (dot > 0) {
    t = t.substring(0, dot);
  }
  t = t.replace(/[._]+/g, ' ');
  // 截断常见发布组/规格标记
  const markers = ['1080p', '2160p', '720p', '4k', 'bluray', 'blu-ray', 'webrip', 'web-dl', 'webdl',
    'hdtv', 'x264', 'x265', 'h264', 'h265', 'hevc', 'aac', 'remux', 'hdr', 'sdr', '10bit', 'dts', 'ac3',
    'truehd', 'dd5.1', '5.1', '7.1', 'hdr10', 'dv', 'dovi', 'imax', 'yts', 'rarbg', 'xvid', 'divx', 'mkv'];
  const lower = t.toLowerCase();
  let cut = t.length;
  for (const m of markers) {
    const i = lower.indexOf(m);
    if (i > 0 && i < cut) {
      cut = i;
    }
  }
  t = t.substring(0, cut).trim();
  return t === '' ? fileName : t;
}
