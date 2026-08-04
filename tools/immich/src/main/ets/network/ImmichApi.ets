/**
 * ImmichApi.ets - Immich v3+ REST 客户端
 *
 * 复刻 infuse/WebDavClient 的 http.createHttp 模式：每次请求新建 req、
 * finally destroy。鉴权通过 Authorization: Bearer（会话 JWT）或
 * x-api-key（API 密钥）注入。
 *
 * 二进制（缩略图/原图/视频）走 header 鉴权，无法直接拼 URL 给 Image。
 * 因此提供 fetchBinary() 取 ArrayBuffer，由调用方转 base64 data URL；
 * ThumbnailLoader 封装此逻辑。
 */
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AlbumResponseDto,
  ApiResult,
  AssetResponseDto,
  ExploreCategory,
  LoginResponseDto,
  ServerVersionDto,
  ThumbnailSize,
  TimeBucket,
  TimeBucketSize,
  UserResponseDto
} from '../model/Models';

const TAG = 'ImmichApi';
const CONNECT_TIMEOUT = 10000;
const READ_TIMEOUT = 20000;

export class ImmichApi {
  private static instance: ImmichApi | null = null;

  static getInstance(): ImmichApi {
    if (ImmichApi.instance === null) {
      ImmichApi.instance = new ImmichApi();
    }
    return ImmichApi.instance;
  }

  /** 服务器 URL，形如 http(s)://host:2283，末尾不带斜杠 */
  private baseUrl: string = '';
  /** 会话 JWT（与 apiKey 互斥，优先用 token） */
  private accessToken: string = '';
  /** API 密钥 */
  private apiKey: string = '';

  // ---- 配置 ----

  configure(baseUrl: string, accessToken: string, apiKey: string = ''): void {
    this.baseUrl = baseUrl.replace(/\/+$/, '');
    this.accessToken = accessToken;
    this.apiKey = apiKey;
  }

  getBaseUrl(): string {
    return this.baseUrl;
  }

  isConfigured(): boolean {
    return this.baseUrl !== '' && (this.accessToken !== '' || this.apiKey !== '');
  }

  // ---- 二进制 URL（供 fetchBinary 用） ----

  /**
   * 构造缩略图 URL。
   * size: ThumbnailSize.THUMBNAIL / PREVIEW / FULL
   */
  thumbnailUrl(id: string, size: string = ThumbnailSize.PREVIEW): string {
    return `${this.baseUrl}/api/assets/${id}/thumbnail?size=${size}&format=JPEG`;
  }

  /** 原图 URL */
  originalUrl(id: string): string {
    return `${this.baseUrl}/api/assets/${id}/original`;
  }

  /** 视频播放 URL（同 original） */
  videoUrl(id: string): string {
    return `${this.baseUrl}/api/assets/${id}/original`;
  }

  // ---- 认证 ----

  /** ping 服务器（公开端点） */
  async ping(baseUrl: string): Promise<ApiResult<boolean>> {
    const url = baseUrl.replace(/\/+$/, '') + '/api/server/ping';
    try {
      const resp = await this.raw(url, http.RequestMethod.GET, '', {});
      if (resp.responseCode === 200) {
        return ApiResult.success(true);
      }
      return ApiResult.failure(`服务器返回 ${resp.responseCode}`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  /** 邮箱密码登录 */
  async login(baseUrl: string, email: string, password: string): Promise<ApiResult<LoginResponseDto>> {
    const url = baseUrl.replace(/\/+$/, '') + '/api/auth/login';
    const body = JSON.stringify({ email, password, remember: true });
    try {
      const resp = await this.raw(url, http.RequestMethod.POST, body, { 'Content-Type': 'application/json' });
      if (resp.responseCode === 201 || resp.responseCode === 200) {
        const data = LoginResponseDto.fromJson(JSON.parse(resp.result as string) as object);
        return ApiResult.success(data);
      }
      return ApiResult.failure(`登录失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  /** 校验 token 是否有效 */
  async validateToken(): Promise<boolean> {
    if (!this.isConfigured()) {
      return false;
    }
    try {
      const resp = await this.raw(this.url('/api/auth/validate-token'), http.RequestMethod.POST, '', this.authHeaders());
      return resp.responseCode === 200 || resp.responseCode === 201;
    } catch (e) {
      return false;
    }
  }

  // ---- 服务器信息 ----

  async getServerVersion(baseUrl: string = ''): Promise<ApiResult<ServerVersionDto>> {
    const b = baseUrl !== '' ? baseUrl.replace(/\/+$/, '') : this.baseUrl;
    try {
      const resp = await this.raw(b + '/api/server/version', http.RequestMethod.GET, '', {});
      if (resp.responseCode === 200) {
        return ApiResult.success(ServerVersionDto.fromJson(JSON.parse(resp.result as string) as object));
      }
      return ApiResult.failure(`版本查询失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  // ---- 用户 ----

  async getMyUser(): Promise<ApiResult<UserResponseDto>> {
    try {
      const resp = await this.raw(this.url('/api/users/me'), http.RequestMethod.GET, '', this.authHeaders());
      if (resp.responseCode === 200) {
        return ApiResult.success(UserResponseDto.fromJson(JSON.parse(resp.result as string) as object));
      }
      return ApiResult.failure(`获取用户失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  // ---- 时间线 ----

  /**
   * 时间桶列表（分组头）。
   * options: { isTrashed, isArchived, isFavorite, albumId, userId }
   */
  async getTimeBuckets(size: TimeBucketSize = TimeBucketSize.MONTH,
                       opts: Record<string, string> = {}): Promise<ApiResult<TimeBucket[]>> {
    const params: Record<string, string> = {};
    params['size'] = size;
    const optKeys = Object.keys(opts);
    for (const k of optKeys) {
      params[k] = opts[k];
    }
    const query = this.buildQuery(params);
    try {
      const resp = await this.raw(this.url('/api/timeline/buckets' + params),
        http.RequestMethod.GET, '', this.authHeaders());
      if (resp.responseCode === 200) {
        const arr = JSON.parse(resp.result as string) as Object[];
        const buckets = arr.map((o: Object) => TimeBucket.fromJson(o as object));
        return ApiResult.success(buckets);
      }
      return ApiResult.failure(`时间桶获取失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  /**
   * 取某个时间桶内的资产。
   * timeBucket: 如 "2025-08"（MONTH）或 "2025-08-01"（DAY）
   */
  async getBucket(timeBucket: string, size: TimeBucketSize = TimeBucketSize.MONTH,
                  opts: Record<string, string> = {}): Promise<ApiResult<AssetResponseDto[]>> {
    const params: Record<string, string> = {};
    params['size'] = size;
    params['timeBucket'] = timeBucket;
    const optKeys = Object.keys(opts);
    for (const k of optKeys) {
      params[k] = opts[k];
    }
    const query = this.buildQuery(params);
    try {
      const resp = await this.raw(this.url('/api/timeline/bucket' + params),
        http.RequestMethod.GET, '', this.authHeaders());
      if (resp.responseCode === 200) {
        const arr = JSON.parse(resp.result as string) as Object[];
        const assets = arr.map((o: Object) => AssetResponseDto.fromJson(o as object));
        return ApiResult.success(assets);
      }
      return ApiResult.failure(`桶内资产获取失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  // ---- 资产操作 ----

  async getAsset(id: string): Promise<ApiResult<AssetResponseDto>> {
    try {
      const resp = await this.raw(this.url(`/api/assets/${id}`),
        http.RequestMethod.GET, '', this.authHeaders());
      if (resp.responseCode === 200) {
        return ApiResult.success(AssetResponseDto.fromJson(JSON.parse(resp.result as string) as object));
      }
      return ApiResult.failure(`获取资产失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  /** 批量收藏 */
  async setFavorite(ids: string[], favorite: boolean): Promise<ApiResult<boolean>> {
    const patch: Record<string, Object> = {};
    patch['isFavorite'] = favorite;
    return this.bulkUpdate(ids, patch);
  }

  /** 批量归档 */
  async setArchived(ids: string[], archived: boolean): Promise<ApiResult<boolean>> {
    const patch: Record<string, Object> = {};
    patch['isArchived'] = archived;
    return this.bulkUpdate(ids, patch);
  }

  /** 批量移入回收站 */
  async trash(ids: string[]): Promise<ApiResult<boolean>> {
    try {
      const body = JSON.stringify({ ids });
      const resp = await this.raw(this.url('/api/trash/restore'), http.RequestMethod.DELETE,
        body, this.authHeaders());
      // DELETE /trash/restore 用于恢复；移入回收站用 DELETE /assets
      const resp2 = await this.raw(this.url('/api/assets'), http.RequestMethod.DELETE,
        body, this.authHeaders());
      if (resp2.responseCode === 204 || resp2.responseCode === 200) {
        return ApiResult.success(true);
      }
      return ApiResult.failure(`删除失败 (${resp2.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  /** 从回收站恢复 */
  async restore(ids: string[]): Promise<ApiResult<boolean>> {
    try {
      const body = JSON.stringify({ ids });
      const resp = await this.raw(this.url('/api/trash/restore'), http.RequestMethod.POST,
        body, this.authHeaders());
      if (resp.responseCode === 200 || resp.responseCode === 204) {
        return ApiResult.success(true);
      }
      return ApiResult.failure(`恢复失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  /** 彻底删除 */
  async deleteForever(ids: string[]): Promise<ApiResult<boolean>> {
    try {
      const body = JSON.stringify({ ids, force: true });
      const resp = await this.raw(this.url('/api/assets'), http.RequestMethod.DELETE,
        body, this.authHeaders());
      if (resp.responseCode === 204 || resp.responseCode === 200) {
        return ApiResult.success(true);
      }
      return ApiResult.failure(`彻底删除失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  // ---- 搜索 ----

  /** 智能（CLIP）搜索 */
  async searchSmart(query: string): Promise<ApiResult<AssetResponseDto[]>> {
    const body = JSON.stringify({ query });
    try {
      const resp = await this.raw(this.url('/api/search/smart'), http.RequestMethod.POST,
        body, this.authHeaders());
      if (resp.responseCode === 200) {
        const obj = JSON.parse(resp.result as string) as Record<string, Object>;
        const items = obj['assets'];
        let assets: AssetResponseDto[] = [];
        if (items instanceof Array) {
          assets = items.map((o: Object) => AssetResponseDto.fromJson(o as object));
        } else {
          // 部分版本返回 { assets: { items: [...] } }
          const inner = (items as Record<string, Object>)['items'];
          if (inner instanceof Array) {
            assets = inner.map((o: Object) => AssetResponseDto.fromJson(o as object));
          }
        }
        return ApiResult.success(assets);
      }
      return ApiResult.failure(`搜索失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  /**
   * 元数据搜索（结构化过滤）。
   * filters: { isFavorite, isArchived, isTrashed, type, ... }
   */
  async searchMetadata(filters: Record<string, Object>): Promise<ApiResult<AssetResponseDto[]>> {
    const bodyObj: Record<string, Object> = {};
    bodyObj['page'] = 1;
    bodyObj['size'] = 200;
    bodyObj['withExif'] = true;
    const fKeys = Object.keys(filters);
    for (const k of fKeys) {
      bodyObj[k] = filters[k];
    }
    const body = JSON.stringify(bodyObj);
    try {
      const resp = await this.raw(this.url('/api/search/metadata'), http.RequestMethod.POST,
        body, this.authHeaders());
      if (resp.responseCode === 200) {
        const obj = JSON.parse(resp.result as string) as Record<string, Object>;
        const items = obj['assets'];
        let assets: AssetResponseDto[] = [];
        if (items instanceof Array) {
          assets = items.map((o: Object) => AssetResponseDto.fromJson(o as object));
        } else {
          const inner = (items as Record<string, Object>)['items'];
          if (inner instanceof Array) {
            assets = inner.map((o: Object) => AssetResponseDto.fromJson(o as object));
          }
        }
        return ApiResult.success(assets);
      }
      return ApiResult.failure(`搜索失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  /** Explore 分类（Places / Videos / Favorites / Landscape 等） */
  async getExplore(): Promise<ApiResult<ExploreCategory[]>> {
    try {
      const resp = await this.raw(this.url('/api/search/explore'), http.RequestMethod.GET,
        '', this.authHeaders());
      if (resp.responseCode === 200) {
        const arr = JSON.parse(resp.result as string) as Object[];
        const cats = arr.map((o: Object) => ExploreCategory.fromJson(o as object));
        return ApiResult.success(cats);
      }
      return ApiResult.failure(`Explore 获取失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  // ---- 相册 ----

  async listAlbums(): Promise<ApiResult<AlbumResponseDto[]>> {
    try {
      const resp = await this.raw(this.url('/api/albums'), http.RequestMethod.GET,
        '', this.authHeaders());
      if (resp.responseCode === 200) {
        const arr = JSON.parse(resp.result as string) as Object[];
        const albums = arr.map((o: Object) => AlbumResponseDto.fromJson(o as object));
        return ApiResult.success(albums);
      }
      return ApiResult.failure(`相册列表获取失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  async getAlbum(id: string): Promise<ApiResult<AlbumResponseDto>> {
    try {
      const resp = await this.raw(this.url(`/api/albums/${id}?withoutAssets=false`),
        http.RequestMethod.GET, '', this.authHeaders());
      if (resp.responseCode === 200) {
        return ApiResult.success(AlbumResponseDto.fromJson(JSON.parse(resp.result as string) as object));
      }
      return ApiResult.failure(`相册获取失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  async createAlbum(name: string, description: string = '', assetIds: string[] = []): Promise<ApiResult<AlbumResponseDto>> {
    const body = JSON.stringify({ albumName: name, description, assetIds });
    try {
      const resp = await this.raw(this.url('/api/albums'), http.RequestMethod.POST,
        body, this.authHeaders());
      if (resp.responseCode === 201 || resp.responseCode === 200) {
        return ApiResult.success(AlbumResponseDto.fromJson(JSON.parse(resp.result as string) as object));
      }
      return ApiResult.failure(`创建相册失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  async updateAlbum(id: string, patch: Record<string, Object>): Promise<ApiResult<boolean>> {
    const body = JSON.stringify(patch);
    try {
      const resp = await this.raw(this.url(`/api/albums/${id}`), 'PATCH' as http.RequestMethod,
        body, this.authHeaders());
      if (resp.responseCode === 200) {
        return ApiResult.success(true);
      }
      return ApiResult.failure(`更新相册失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  async deleteAlbum(id: string): Promise<ApiResult<boolean>> {
    try {
      const resp = await this.raw(this.url(`/api/albums/${id}`), http.RequestMethod.DELETE,
        '', this.authHeaders());
      if (resp.responseCode === 200 || resp.responseCode === 204) {
        return ApiResult.success(true);
      }
      return ApiResult.failure(`删除相册失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  async addAssetsToAlbum(albumId: string, ids: string[]): Promise<ApiResult<boolean>> {
    const body = JSON.stringify({ ids });
    try {
      const resp = await this.raw(this.url(`/api/albums/${albumId}/assets`), http.RequestMethod.PUT,
        body, this.authHeaders());
      if (resp.responseCode === 200 || resp.responseCode === 201) {
        return ApiResult.success(true);
      }
      return ApiResult.failure(`添加到相册失败 (${resp.responseCode})`);
    } catch (e) {
      return ApiResult.failure(this.errMsg(e));
    }
  }

  // ---- 二进制下载 ----

  /**
   * 取缩略图/原图二进制为 ArrayBuffer（带鉴权）。
   * 调用方负责转 base64 data URL 喂给 Image。
   */
  async fetchBinary(url: string): Promise<ArrayBuffer | null> {
    const req = http.createHttp();
    try {
      const resp = await req.request(url, {
        method: http.RequestMethod.GET,
        header: this.authHeaders(),
        connectTimeout: CONNECT_TIMEOUT,
        readTimeout: READ_TIMEOUT,
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      });
      if (resp.responseCode !== 200) {
        hilog.warn(0x0001, TAG, 'fetchBinary %{public}s -> %{public}d', url, resp.responseCode);
        return null;
      }
      return resp.result as ArrayBuffer;
    } catch (e) {
      hilog.error(0x0001, TAG, 'fetchBinary err: %{public}s', JSON.stringify(e));
      return null;
    } finally {
      req.destroy();
    }
  }

  // ---------------- 内部 ----------------

  private url(path: string): string {
    return this.baseUrl + path;
  }

  private authHeaders(): Record<string, string> {
    const h: Record<string, string> = {};
    if (this.accessToken !== '') {
      h['Authorization'] = `Bearer ${this.accessToken}`;
    } else if (this.apiKey !== '') {
      h['x-api-key'] = this.apiKey;
    }
    return h;
  }

  /** 把查询键值对拼成 ?k=v&k=v，值做 encodeURIComponent */
  private buildQuery(params: Record<string, string>): string {
    const parts: string[] = [];
    const keys = Object.keys(params);
    for (const k of keys) {
      const v = params[k];
      if (v !== '' && v !== undefined && v !== null) {
        parts.push(`${encodeURIComponent(k)}=${encodeURIComponent(v)}`);
      }
    }
    return parts.length > 0 ? '?' + parts.join('&') : '';
  }

  /** 通用 JSON 请求（字符串结果） */
  private async raw(url: string, method: http.RequestMethod, body: string,
                    headers: Record<string, string>): Promise<http.HttpResponse> {
    const req = http.createHttp();
    try {
      const merged: Record<string, string> = {};
      const hKeys = Object.keys(headers);
      for (const k of hKeys) {
        merged[k] = headers[k];
      }
      if (body !== '' && merged['Content-Type'] === undefined) {
        merged['Content-Type'] = 'application/json';
      }
      return await req.request(url, {
        method,
        header: merged,
        extraData: body,
        connectTimeout: CONNECT_TIMEOUT,
        readTimeout: READ_TIMEOUT,
        expectDataType: http.HttpDataType.STRING
      });
    } finally {
      req.destroy();
    }
  }

  private bulkUpdate(ids: string[], patch: Record<string, Object>): Promise<ApiResult<boolean>> {
    return (async (): Promise<ApiResult<boolean>> => {
      try {
        const bodyObj: Record<string, Object> = {};
        bodyObj['ids'] = ids;
        const pKeys = Object.keys(patch);
        for (const k of pKeys) {
          bodyObj[k] = patch[k];
        }
        const body = JSON.stringify(bodyObj);
        const resp = await this.raw(this.url('/api/assets'), http.RequestMethod.PUT,
          body, this.authHeaders());
        if (resp.responseCode === 200 || resp.responseCode === 204) {
          return ApiResult.success(true);
        }
        return ApiResult.failure(`批量更新失败 (${resp.responseCode})`);
      } catch (e) {
        return ApiResult.failure(this.errMsg(e));
      }
    })();
  }

  private errMsg(e: Object): string {
    const msg = (e as Record<string, Object>)['message'];
    if (typeof msg === 'string') {
      return msg;
    }
    return JSON.stringify(e);
  }
}
