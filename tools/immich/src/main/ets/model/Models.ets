/**
 * Models.ets - Immich v3+ API 数据模型
 *
 * 对齐 Immich 主线 v3 DTO（精简版）。字段名与服务端保持一致，
 * 以便直接 JSON 反序列化。可空字段一律用 '' / 0 / false 兜底，
 * 避免运行时 undefined。
 */

/** 资产类型：图片 / 视频 / 音频 */
export enum AssetType {
  IMAGE = 'IMAGE',
  VIDEO = 'VIDEO',
  AUDIO = 'AUDIO'
}

/** 缩略图尺寸（query 参数 size） */
export enum ThumbnailSize {
  THUMBNAIL = 'thumbnail',
  PREVIEW = 'preview',
  FULL = 'full'
}

/** 时间桶粒度 */
export enum TimeBucketSize {
  DAY = 'DAY',
  MONTH = 'MONTH'
}

// ---------------------------------------------------------------------------
// 认证
// ---------------------------------------------------------------------------

export class LoginResponseDto {
  accessToken: string = '';
  userId: string = '';
  /** 会话 id */
  id: string = '';
  name: string = '';
  isAdmin: boolean = false;
  avatarColor: string = '';
  profileImagePath: string = '';

  static fromJson(o: object): LoginResponseDto {
    const r = new LoginResponseDto();
    const j = o as Record<string, Object>;
    r.accessToken = (j['accessToken'] ?? '') as string;
    r.userId = (j['userId'] ?? '') as string;
    r.id = (j['id'] ?? '') as string;
    r.name = (j['name'] ?? '') as string;
    r.isAdmin = Boolean(j['isAdmin']);
    r.avatarColor = (j['avatarColor'] ?? '') as string;
    r.profileImagePath = (j['profileImagePath'] ?? '') as string;
    return r;
  }
}

export class UserResponseDto {
  id: string = '';
  email: string = '';
  name: string = '';
  profileImagePath: string = '';
  avatarColor: string = '';
  oauthId: string = '';

  static fromJson(o: object): UserResponseDto {
    const u = new UserResponseDto();
    const j = o as Record<string, Object>;
    u.id = (j['id'] ?? '') as string;
    u.email = (j['email'] ?? '') as string;
    u.name = (j['name'] ?? '') as string;
    u.profileImagePath = (j['profileImagePath'] ?? '') as string;
    u.avatarColor = (j['avatarColor'] ?? '') as string;
    u.oauthId = (j['oauthId'] ?? '') as string;
    return u;
  }
}

/** 持久化在设备上的会话 */
export class Session {
  serverUrl: string = '';
  email: string = '';
  accessToken: string = '';
  userId: string = '';
  name: string = '';
  isAdmin: boolean = false;

  isLoggedIn(): boolean {
    return this.accessToken !== '' && this.serverUrl !== '';
  }
}

// ---------------------------------------------------------------------------
// 服务器信息
// ---------------------------------------------------------------------------

export class ServerVersionDto {
  major: number = 0;
  minor: number = 0;
  patch: number = 0;

  toString(): string {
    return `${this.major}.${this.minor}.${this.patch}`;
  }

  static fromJson(o: object): ServerVersionDto {
    const v = new ServerVersionDto();
    const j = o as Record<string, Object>;
    v.major = Number(j['major'] ?? 0);
    v.minor = Number(j['minor'] ?? 0);
    v.patch = Number(j['patch'] ?? 0);
    return v;
  }
}

// ---------------------------------------------------------------------------
// 资产
// ---------------------------------------------------------------------------

export class ExifInfo {
  make: string = '';
  model: string = '';
  lensModel: string = '';
  fNumber: number = 0;
  focalLength: number = 0;
  iso: number = 0;
  exposureTime: string = '';
  exifImageWidth: number = 0;
  exifImageHeight: number = 0;
  fileSizeByte: number = 0;
  dateTimeOriginal: string = '';
  city: string = '';
  state: string = '';
  country: string = '';
  description: string = '';
  latitude: number | null = null;
  longitude: number | null = null;

  static fromJson(o: object | null): ExifInfo {
    const e = new ExifInfo();
    if (o === null || o === undefined) {
      return e;
    }
    const j = o as Record<string, Object>;
    e.make = (j['make'] ?? '') as string;
    e.model = (j['model'] ?? '') as string;
    e.lensModel = (j['lensModel'] ?? '') as string;
    e.fNumber = Number(j['fNumber'] ?? 0);
    e.focalLength = Number(j['focalLength'] ?? 0);
    e.iso = Number(j['iso'] ?? 0);
    e.exposureTime = (j['exposureTime'] ?? '') as string;
    e.exifImageWidth = Number(j['exifImageWidth'] ?? 0);
    e.exifImageHeight = Number(j['exifImageHeight'] ?? 0);
    e.fileSizeByte = Number(j['fileSizeByte'] ?? 0);
    e.dateTimeOriginal = (j['dateTimeOriginal'] ?? '') as string;
    e.city = (j['city'] ?? '') as string;
    e.state = (j['state'] ?? '') as string;
    e.country = (j['country'] ?? '') as string;
    e.description = (j['description'] ?? '') as string;
    const lat = j['latitude'];
    const lon = j['longitude'];
    e.latitude = lat === null || lat === undefined ? null : Number(lat);
    e.longitude = lon === null || lon === undefined ? null : Number(lon);
    return e;
  }
}

export class AssetResponseDto {
  id: string = '';
  deviceAssetId: string = '';
  ownerId: string = '';
  libraryId: string = '';
  type: string = AssetType.IMAGE;
  originalPath: string = '';
  originalFileName: string = '';
  fileCreatedAt: string = '';
  fileModifiedAt: string = '';
  localDateTime: string = '';
  checksum: string = '';
  thumbhash: string = '';
  width: number = 0;
  height: number = 0;
  /** 视频时长（毫秒） */
  duration: number | null = null;
  isFavorite: boolean = false;
  isArchived: boolean = false;
  isTrashed: boolean = false;
  /** 关联的视频（Live Photo） */
  livePhotoVideoId: string = '';
  exifInfo: ExifInfo = new ExifInfo();

  /** 是否为视频 */
  isVideo(): boolean {
    return this.type === AssetType.VIDEO;
  }

  /** 拍摄日期（优先 localDateTime） */
  capturedAt(): number {
    const t = this.localDateTime !== '' ? this.localDateTime : this.fileCreatedAt;
    return new Date(t).getTime();
  }

  /** 所属分组键（YYYY-MM-DD） */
  bucketKey(): string {
    return this.localDateTime !== '' ? this.localDateTime.substring(0, 10) :
      (this.fileCreatedAt !== '' ? this.fileCreatedAt.substring(0, 10) : '未知');
  }

  static fromJson(o: object): AssetResponseDto {
    const a = new AssetResponseDto();
    const j = o as Record<string, Object>;
    a.id = (j['id'] ?? '') as string;
    a.deviceAssetId = (j['deviceAssetId'] ?? '') as string;
    a.ownerId = (j['ownerId'] ?? '') as string;
    a.libraryId = (j['libraryId'] ?? '') as string;
    a.type = (j['type'] ?? AssetType.IMAGE) as string;
    a.originalPath = (j['originalPath'] ?? '') as string;
    a.originalFileName = (j['originalFileName'] ?? '') as string;
    a.fileCreatedAt = (j['fileCreatedAt'] ?? '') as string;
    a.fileModifiedAt = (j['fileModifiedAt'] ?? '') as string;
    a.localDateTime = (j['localDateTime'] ?? '') as string;
    a.checksum = (j['checksum'] ?? '') as string;
    a.thumbhash = (j['thumbhash'] ?? '') as string;
    a.width = Number(j['width'] ?? 0);
    a.height = Number(j['height'] ?? 0);
    const d = j['duration'];
    a.duration = d === null || d === undefined ? null : Number(d);
    a.isFavorite = Boolean(j['isFavorite']);
    a.isArchived = Boolean(j['isArchived']);
    a.isTrashed = Boolean(j['isTrashed']);
    a.livePhotoVideoId = (j['livePhotoVideoId'] ?? '') as string;
    a.exifInfo = ExifInfo.fromJson(j['exifInfo'] as object | null);
    return a;
  }
}

// ---------------------------------------------------------------------------
// 时间桶
// ---------------------------------------------------------------------------

export class TimeBucket {
  /** 如 "2025-08-01"（DAY）或 "2025-08"（MONTH） */
  timeBucket: string = '';
  count: number = 0;

  static fromJson(o: object): TimeBucket {
    const b = new TimeBucket();
    const j = o as Record<string, Object>;
    b.timeBucket = (j['timeBucket'] ?? '') as string;
    b.count = Number(j['count'] ?? 0);
    return b;
  }
}

// ---------------------------------------------------------------------------
// 相册
// ---------------------------------------------------------------------------

export class AlbumResponseDto {
  id: string = '';
  albumName: string = '';
  description: string = '';
  ownerId: string = '';
  createdAt: string = '';
  updatedAt: string = '';
  thumbnailAssetId: string = '';
  isActivityEnabled: boolean = false;
  order: string = 'DESC';
  isShared: boolean = false;
  assetCount: number = 0;
  startDate: string = '';
  endDate: string = '';

  static fromJson(o: object): AlbumResponseDto {
    const a = new AlbumResponseDto();
    const j = o as Record<string, Object>;
    a.id = (j['id'] ?? '') as string;
    a.albumName = (j['albumName'] ?? '') as string;
    a.description = (j['description'] ?? '') as string;
    a.ownerId = (j['ownerId'] ?? '') as string;
    a.createdAt = (j['createdAt'] ?? '') as string;
    a.updatedAt = (j['updatedAt'] ?? '') as string;
    a.thumbnailAssetId = (j['thumbnailAssetId'] ?? '') as string;
    a.isActivityEnabled = Boolean(j['isActivityEnabled']);
    a.order = (j['order'] ?? 'DESC') as string;
    a.isShared = Boolean(j['isShared']);
    a.assetCount = Number(j['assetCount'] ?? 0);
    a.startDate = (j['startDate'] ?? '') as string;
    a.endDate = (j['endDate'] ?? '') as string;
    return a;
  }
}

// ---------------------------------------------------------------------------
// 搜索 / Explore
// ---------------------------------------------------------------------------

export class ExploreSet {
  /** 类型：如 'place' / 'smart' / 'time' */
  type: string = '';
  /** 显示名 */
  value: string = '';
  /** 代表资产 id 列表（用于封面） */
  assetIds: string[] = [];

  static fromJson(o: object): ExploreSet {
    const s = new ExploreSet();
    const j = o as Record<string, Object>;
    s.type = (j['type'] ?? '') as string;
    s.value = (j['value'] ?? '') as string;
    const grid = j['assetIds'];
    if (grid instanceof Array) {
      s.assetIds = grid.map((x: Object) => String(x));
    } else {
      // 部分 Explore 接口返回完整 asset 对象数组
      const items = j['assets'];
      if (items instanceof Array) {
        s.assetIds = items.map((x: Object) => {
          const rec = x as Record<string, Object>;
          return (rec['id'] ?? '') as string;
        });
      }
    }
    return s;
  }
}

export class ExploreCategory {
  /** 显示标题：如 Places / Videos / Favorites / Landscape */
  label: string = '';
  sets: ExploreSet[] = [];

  static fromJson(o: object): ExploreCategory {
    const c = new ExploreCategory();
    const j = o as Record<string, Object>;
    c.label = (j['label'] ?? '') as string;
    const items = j['items'];
    if (items instanceof Array) {
      c.sets = items.map((x: Object) => ExploreSet.fromJson(x as object));
    }
    return c;
  }
}

// ---------------------------------------------------------------------------
// 路由参数
// ---------------------------------------------------------------------------

/** AssetViewerPage 路由参数 */
export class AssetViewerParams {
  /** 起始资产 id */
  assetId: string = '';
  /** 同组资产 id 列表（用于横滑切换） */
  assetIds: string[] = [];
  /** 来源标识：timeline / album / favorites / archive / trash / search */
  source: string = 'timeline';
  /** 相册 id（source === album 时有效） */
  albumId: string = '';

  static fromJson(o: object): AssetViewerParams {
    const p = new AssetViewerParams();
    const j = o as Record<string, Object>;
    p.assetId = (j['assetId'] ?? '') as string;
    const ids = j['assetIds'];
    if (ids instanceof Array) {
      p.assetIds = ids.map((x: Object) => String(x));
    }
    p.source = (j['source'] ?? 'timeline') as string;
    p.albumId = (j['albumId'] ?? '') as string;
    return p;
  }
}

/** AlbumDetailPage 路由参数 */
export class AlbumParams {
  albumId: string = '';
  albumName: string = '';

  static fromJson(o: object): AlbumParams {
    const p = new AlbumParams();
    const j = o as Record<string, Object>;
    p.albumId = (j['albumId'] ?? '') as string;
    p.albumName = (j['albumName'] ?? '') as string;
    return p;
  }
}

/** 网络请求结果包装 */
export class ApiResult<T> {
  ok: boolean = false;
  data: T | null = null;
  error: string = '';

  static success<T>(data: T): ApiResult<T> {
    const r = new ApiResult<T>();
    r.ok = true;
    r.data = data;
    return r;
  }

  static failure<T>(error: string): ApiResult<T> {
    const r = new ApiResult<T>();
    r.ok = false;
    r.error = error;
    return r;
  }
}
