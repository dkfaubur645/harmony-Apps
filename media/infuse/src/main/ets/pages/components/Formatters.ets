/**
 * Formatters.ets - 显示格式化与标签工具
 */
import { VideoItem, SourceType, Collection } from '../../model/Models';
import { MetadataService } from '../../common/MetadataService';

export class Formatters {
  static nameOfUri(uri: string): string {
    const q = uri.indexOf('?');
    const clean = q >= 0 ? uri.substring(0, q) : uri;
    const i = clean.lastIndexOf('/');
    let name = i >= 0 ? clean.substring(i + 1) : clean;
    try {
      name = decodeURIComponent(name);
    } catch (e) { /* keep */ }
    return name;
  }

  static fmtSize(bytes: number): string {
    if (bytes <= 0) {
      return '';
    }
    if (bytes > 1024 * 1024 * 1024) {
      return (bytes / (1024 * 1024 * 1024)).toFixed(1) + ' GB';
    }
    return Math.round(bytes / (1024 * 1024)) + ' MB';
  }

  static fmtDuration(ms: number): string {
    if (ms <= 0) {
      return '';
    }
    const s = Math.floor(ms / 1000);
    const h = Math.floor(s / 3600);
    const m = Math.floor((s % 3600) / 60);
    if (h > 0) {
      return `${h}h ${m}m`;
    }
    if (m > 0) {
      return `${m}m`;
    }
    return `${s}s`;
  }

  static fmtClock(ms: number): string {
    const s = Math.max(0, Math.floor(ms / 1000));
    const h = Math.floor(s / 3600);
    const m = Math.floor((s % 3600) / 60);
    const ss = s % 60;
    const pad = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
    return h > 0 ? `${h}:${pad(m)}:${pad(ss)}` : `${m}:${pad(ss)}`;
  }

  static fmtProgress(v: VideoItem): string {
    if (v.durationMs <= 0 || v.resumeMs <= 0) {
      return '';
    }
    return Math.round((v.resumeMs / v.durationMs) * 100) + '%';
  }

  static progressRatio(v: VideoItem): number {
    if (v.durationMs <= 0) {
      return 0;
    }
    return Math.max(0, Math.min(1, v.resumeMs / v.durationMs));
  }

  static sourceLabel(v: VideoItem): string {
    return v.source === SourceType.LOCAL ? '本地'
      : v.source === SourceType.WEBDAV ? 'WebDAV'
        : '直链';
  }

  /** 显示标题：优先元数据标题，其次清洗标题 */
  static displayTitle(v: VideoItem): string {
    return v.metaTitle !== '' ? v.metaTitle : v.title;
  }

  static posterUrl(v: VideoItem): string {
    return MetadataService.posterUrl(v.metaPoster);
  }
}
