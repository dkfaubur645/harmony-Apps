/**
 * ThumbnailLoader.ets - 鉴权缩略图加载器
 *
 * Immich 缩略图走 Authorization/x-api-key 头鉴权，无法直接拼 URL 给 Image。
 * 此处预取二进制 → 转 base64 data URL，并做内存 LRU 缓存。
 *
 * 用法：组件 aboutToAppear / ForEach 中调用 getImageSrc(id, size)，
 * 返回 data URL 后赋给 @State 触发重渲染。
 */
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ImmichApi } from '../network/ImmichApi';
import { ThumbnailSize } from '../model/Models';

const TAG = 'ThumbnailLoader';
const CACHE_MAX = 300; // 内存最多缓存 300 张

interface CacheEntry {
  url: string; // data URL 或错误占位标记
}

export class ThumbnailLoader {
  private static cache: Map<string, CacheEntry> = new Map();
  private static pending: Set<string> = new Set();
  private static base64Helper = new util.Base64Helper();

  /**
   * 同步获取缓存中的 data URL，未命中返回 ''。
   * 组件渲染时先调用此方法，命中则直接用；未命中需调 loadImage 触发异步加载。
   */
  static get(id: string, size: string = ThumbnailSize.PREVIEW): string {
    const key = ThumbnailLoader.key(id, size);
    const e = ThumbnailLoader.cache.get(key);
    return e ? e.url : '';
  }

  /**
   * 异步加载缩略图，完成后调用 onLoaded(dataUrl)。
   * 命中缓存立即回调；重复请求合并（pending 去重）。
   */
  static loadImage(id: string, size: string, onLoaded: (dataUrl: string) => void): void {
    if (id === '') {
      return;
    }
    const key = ThumbnailLoader.key(id, size);
    const cached = ThumbnailLoader.cache.get(key);
    if (cached) {
      onLoaded(cached.url);
      return;
    }
    if (ThumbnailLoader.pending.has(key)) {
      return;
    }
    ThumbnailLoader.pending.add(key);
    const api = ImmichApi.getInstance();
    const url = api.thumbnailUrl(id, size);
    api.fetchBinary(url).then((buf: ArrayBuffer | null) => {
      ThumbnailLoader.pending.delete(key);
      if (buf === null) {
        return;
      }
      const dataUrl = ThumbnailLoader.toDataUrl(buf);
      ThumbnailLoader.put(key, dataUrl);
      onLoaded(dataUrl);
    }).catch((e: Object) => {
      ThumbnailLoader.pending.delete(key);
      hilog.warn(0x0001, TAG, 'loadImage err: %{public}s', JSON.stringify(e));
    });
  }

  /** 清空缓存（登出时调用） */
  static clear(): void {
    ThumbnailLoader.cache.clear();
    ThumbnailLoader.pending.clear();
  }

  private static key(id: string, size: string): string {
    return `${id}@${size}`;
  }

  private static put(key: string, url: string): void {
    if (ThumbnailLoader.cache.size >= CACHE_MAX) {
      // 删除最早一条（Map 保持插入序）
      const firstKey: string | undefined = ThumbnailLoader.cache.keys().next().value as string | undefined;
      if (firstKey !== undefined) {
        ThumbnailLoader.cache.delete(firstKey);
      }
    }
    ThumbnailLoader.cache.set(key, { url });
  }

  private static toDataUrl(buf: ArrayBuffer): string {
    const bytes = new Uint8Array(buf);
    const b64 = ThumbnailLoader.base64Helper.encodeToStringSync(bytes);
    return `data:image/jpeg;base64,${b64}`;
  }
}
