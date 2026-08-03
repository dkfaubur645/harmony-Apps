/**
 * Formatters.ets - 日期 / 时长 / 文件大小 / 坐标格式化
 */

export class Formatters {
  /** "2025-08-01" → "2025年8月1日"（中文友好） */
  static dateLabel(bucket: string): string {
    if (bucket.length >= 10) {
      const d = new Date(bucket.substring(0, 10) + 'T00:00:00');
      if (isNaN(d.getTime())) {
        return bucket;
      }
      return `${d.getFullYear()}年${d.getMonth() + 1}月${d.getDate()}日`;
    }
    if (bucket.length >= 7) {
      const m = new Date(bucket.substring(0, 7) + '-01T00:00:00');
      if (isNaN(m.getTime())) {
        return bucket;
      }
      return `${m.getFullYear()}年${m.getMonth() + 1}月`;
    }
    return bucket;
  }

  /** ISO 时间戳 → "2025/08/01 14:30" */
  static dateTimeLabel(iso: string): string {
    if (iso === '') {
      return '—';
    }
    const d = new Date(iso);
    if (isNaN(d.getTime())) {
      return iso;
    }
    const p = (n: number): string => n < 10 ? '0' + n : '' + n;
    return `${d.getFullYear()}/${p(d.getMonth() + 1)}/${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}`;
  }

  /** 月份简称："2025-08" → "8月" */
  static monthShort(bucket: string): string {
    const m = new Date(bucket.substring(0, 7) + '-01T00:00:00');
    if (isNaN(m.getTime())) {
      return bucket;
    }
    const monthNames = ['1月', '2月', '3月', '4月', '5月', '6月', '7月', '8月', '9月', '10月', '11月', '12月'];
    return monthNames[m.getMonth()];
  }

  /** 毫秒 → "mm:ss" 或 "h:mm:ss" */
  static durationLabel(ms: number | null): string {
    if (ms === null || ms <= 0) {
      return '';
    }
    const totalSec = Math.floor(ms / 1000);
    const h = Math.floor(totalSec / 3600);
    const m = Math.floor((totalSec % 3600) / 60);
    const s = totalSec % 60;
    const p = (n: number): string => n < 10 ? '0' + n : '' + n;
    return h > 0 ? `${h}:${p(m)}:${p(s)}` : `${m}:${p(s)}`;
  }

  /** 字节 → "1.2 MB" */
  static fileSizeLabel(bytes: number): string {
    if (bytes <= 0) {
      return '—';
    }
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    let v = bytes;
    let i = 0;
    while (v >= 1024 && i < units.length - 1) {
      v /= 1024;
      i++;
    }
    return `${v.toFixed(i === 0 ? 0 : 1)} ${units[i]}`;
  }

  /** 曝光时间规范化（如 "0.0025" → "1/400"） */
  static exposureLabel(exposure: string): string {
    if (exposure === '') {
      return '—';
    }
    const v = Number(exposure);
    if (!isNaN(v) && v > 0 && v < 1) {
      const denom = Math.round(1 / v);
      return `1/${denom}`;
    }
    return exposure;
  }

  /** 光圈 f-number 显示 */
  static fNumberLabel(f: number): string {
    if (f <= 0) {
      return '—';
    }
    return `f/${f % 1 === 0 ? f : f.toFixed(1)}`;
  }

  /** ISO 标签 */
  static isoLabel(iso: number): string {
    return iso > 0 ? `ISO ${iso}` : '—';
  }

  /** 分辨率："4032 × 3024" */
  static resolutionLabel(w: number, h: number): string {
    if (w <= 0 || h <= 0) {
      return '—';
    }
    return `${w} × ${h}`;
  }

  /** 坐标 → "12.3456°N, 65.4321°E" */
  static coordLabel(lat: number | null, lon: number | null): string {
    if (lat === null || lon === null) {
      return '';
    }
    const ns = lat >= 0 ? 'N' : 'S';
    const ew = lon >= 0 ? 'E' : 'W';
    return `${Math.abs(lat).toFixed(4)}°${ns}, ${Math.abs(lon).toFixed(4)}°${ew}`;
  }

  /** 拼接相机型号："Apple iPhone 15 Pro" */
  static cameraLabel(make: string, model: string): string {
    const parts: string[] = [];
    if (make !== '') {
      parts.push(make);
    }
    if (model !== '') {
      // 去重（"Apple Apple iPhone"）
      if (!model.toLowerCase().startsWith(make.toLowerCase())) {
        parts.push(model);
      }
    }
    return parts.length > 0 ? parts.join(' ') : '—';
  }

  /** 地点拼串："北京, 中国" */
  static locationLabel(city: string, state: string, country: string): string {
    const parts: string[] = [];
    if (city !== '') {
      parts.push(city);
    } else if (state !== '') {
      parts.push(state);
    }
    if (country !== '') {
      parts.push(country);
    }
    return parts.length > 0 ? parts.join(', ') : '';
  }
}
