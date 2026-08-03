/**
 * MetadataService.ets - 元数据服务
 *
 * 优先调用 TMDB API 抓取海报/标题；未配置 API Key 或抓取失败时，
 * 由本地基于标题哈希的"海报配色"兜底（双层渐变 + 首字母）。
 * 海报相对路径存入 VideoItem.metaPoster，UI 用 posterUrl() 拼完整图床地址。
 */
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppSettings, VideoItem } from '../model/Models';
import { SettingsStore } from './SettingsStore';

const TAG = 'MetadataService';
const TMDB_IMG = 'https://image.tmdb.org/t/p/w342';

/** 本地海报兜底配色对（[起始色, 结束色]） */
const PALETTE: string[][] = [
  ['#FF6B6B', '#C44569'],
  ['#F8B500', '#FF6B35'],
  ['#3A6073', '#16222A'],
  ['#42275A', '#734B6D'],
  ['#0083B0', '#00B4DB'],
  ['#0F2027', '#2C5364'],
  ['#642B73', '#C6426E'],
  ['#1A2980', '#26D0CE'],
  ['#C33764', '#F76B1C'],
  ['#2C3E50', '#4CA1AF'],
  ['#7F00FF', '#E100FF'],
  ['#11998E', '#38EF7D']
];

export class MetadataService {
  /** 拼出 TMDB 图床 URL；空路径返回空串（UI 用本地海报） */
  static posterUrl(metaPoster: string): string {
    if (metaPoster === '') {
      return '';
    }
    if (metaPoster.startsWith('http')) {
      return metaPoster;
    }
    return TMDB_IMG + metaPoster;
  }

  /**
   * 抓取元数据并回写媒体库。无 Key/失败时仅返回 false，不抛错。
   */
  static async fetch(item: VideoItem): Promise<boolean> {
    const s: AppSettings = SettingsStore.getInstance().get();
    if (s.tmdbKey.trim() === '') {
      return false;
    }
    const query = item.metaTitle.trim() !== '' ? item.metaTitle : item.title;
    if (query === '') {
      return false;
    }
    const url = `https://api.themoviedb.org/3/search/multi?api_key=${encodeURIComponent(s.tmdbKey)}` +
      `&query=${encodeURIComponent(query)}&language=zh-CN&page=1`;
    const req = http.createHttp();
    try {
      const resp = await req.request(url, {
        method: http.RequestMethod.GET,
        connectTimeout: 8000,
        readTimeout: 10000,
        expectDataType: http.HttpDataType.STRING
      });
      if (resp.responseCode !== 200) {
        hilog.warn(0x0001, TAG, 'tmdb %{public}d', resp.responseCode);
        return false;
      }
      const data = JSON.parse(resp.result as string) as Record<string, Object>;
      const results = (data['results'] as object[]) ?? [];
      for (const r of results) {
        const rec = r as Record<string, Object>;
        const poster = (rec['poster_path'] as string) ?? '';
        const name = (rec['title'] as string) ?? (rec['name'] as string) ?? '';
        if (poster !== '') {
          item.metaPoster = poster;
          if (name !== '') {
            item.metaTitle = name;
          }
          return true;
        }
      }
      return false;
    } catch (e) {
      hilog.warn(0x0001, TAG, 'tmdb err: %{public}s', JSON.stringify(e));
      return false;
    } finally {
      req.destroy();
    }
  }

  /** 本地海报：根据标题哈希选配色对与首字母（用于 UI 兜底渲染） */
  static posterColors(title: string): string[] {
    const h = MetadataService.hash(title);
    return PALETTE[h % PALETTE.length];
  }

  /** 海报主文字：标题首个有效字符（中文取首字，英文取首字母大写） */
  static posterLabel(title: string): string {
    const t = title.trim();
    if (t === '') {
      return '🎬';
    }
    const ch = t.charAt(0).toUpperCase();
    return ch;
  }

  private static hash(s: string): number {
    let h = 0;
    for (let i = 0; i < s.length; i++) {
      h = (h * 31 + s.charCodeAt(i)) >>> 0;
    }
    return h;
  }
}
