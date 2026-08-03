/**
 * SubtitleParser.ets - 字幕解析（SRT / SSA / ASS / VTT）
 *
 * 输入文本，输出按时间排序的字幕块 SubCue[]，
 * 供 PlayerPage 按当前播放时间匹配渲染。
 * ASS/SSA 仅解析 [Events] 中的 Dialogue 行，剥离 {\...} 覆盖标签。
 * 字幕文本中的 HTML 样式标签（<i></i><b></b>）被剥离为纯文本。
 */
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG = 'SubtitleParser';

export class SubCue {
  /** 开始毫秒 */
  startMs: number = 0;
  /** 结束毫秒 */
  endMs: number = 0;
  /** 多行文本 */
  text: string = '';
}

export class SubtitleParser {
  /**
   * 自动识别格式并解析。返回 null 表示无法解析。
   */
  static parse(content: string): SubCue[] | null {
    if (content === '') {
      return null;
    }
    const head = content.slice(0, 64).toUpperCase();
    if (head.includes('[SCRIPT INFO]') || head.includes('V4+ STYLES') || head.includes('[EVENTS]')) {
      return SubtitleParser.parseAss(content);
    }
    if (head.includes('WEBVTT')) {
      return SubtitleParser.parseVtt(content);
    }
    // 默认按 SRT
    return SubtitleParser.parseSrt(content);
  }

  /** 字节数据按 BOM 探测编码后转字符串 */
  static decode(bytes: Uint8Array): string {
    try {
      if (bytes.length >= 2 && bytes[0] === 0xFF && bytes[1] === 0xFE) {
        const u16 = new Uint16Array(bytes.buffer, bytes.byteOffset, Math.floor(bytes.length / 2));
        return String.fromCharCode(...Array.from(u16));
      }
      if (bytes.length >= 2 && bytes[0] === 0xFE && bytes[1] === 0xFF) {
        let s = '';
        for (let i = 0; i + 1 < bytes.length; i += 2) {
          s += String.fromCharCode((bytes[i] << 8) | bytes[i + 1]);
        }
        return s;
      }
      return new util.TextDecoder('utf-8').decodeToString(bytes);
    } catch (e) {
      hilog.warn(0x0001, TAG, 'decode failed: %{public}s', JSON.stringify(e));
      return '';
    }
  }

  private static parseSrt(content: string): SubCue[] {
    const cues: SubCue[] = [];
    // 以空行分块
    const blocks = content.replace(/\r\n/g, '\n').split(/\n\s*\n/);
    for (const block of blocks) {
      const lines = block.split('\n');
      let idx = 0;
      // 跳过序号行（纯数字）
      if (lines.length > idx && /^\s*\d+\s*$/.test(lines[idx])) {
        idx++;
      }
      if (lines.length <= idx) {
        continue;
      }
      const timeLine = lines[idx];
      const m = timeLine.match(/(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->\s*(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})/);
      if (!m) {
        continue;
      }
      idx++;
      const startMs = SubtitleParser.toMs(m[1], m[2], m[3], m[4]);
      const endMs = SubtitleParser.toMs(m[5], m[6], m[7], m[8]);
      const text = lines.slice(idx).join('\n').trim();
      if (text === '') {
        continue;
      }
      const cue = new SubCue();
      cue.startMs = startMs;
      cue.endMs = endMs;
      cue.text = SubtitleParser.stripTags(text);
      cues.push(cue);
    }
    cues.sort((a: SubCue, b: SubCue) => a.startMs - b.startMs);
    return cues;
  }

  private static parseVtt(content: string): SubCue[] {
    // VTT 与 SRT 结构类似，去掉 WEBVTT 头，时间轴用 . 分隔毫秒
    const body = content.replace(/\r\n/g, '\n').replace(/^WEBVTT.*\n/, '');
    return SubtitleParser.parseSrt(body);
  }

  private static parseAss(content: string): SubCue[] {
    const cues: SubCue[] = [];
    const lines = content.replace(/\r\n/g, '\n').split('\n');
    let format: string[] = [];
    let inEvents = false;
    for (const raw of lines) {
      const line = raw.trim();
      if (line.toUpperCase() === '[EVENTS]') {
        inEvents = true;
        continue;
      }
      if (line.startsWith('[')) {
        inEvents = false;
        continue;
      }
      if (!inEvents) {
        continue;
      }
      if (line.toUpperCase().startsWith('FORMAT:')) {
        format = line.substring('FORMAT:'.length).split(',').map((s: string) => s.trim().toLowerCase());
        continue;
      }
      if (!line.toUpperCase().startsWith('DIALOGUE:')) {
        continue;
      }
      const payload = line.substring('DIALOGUE:'.length);
      // ASS 用逗号分隔，但最后一个字段 Text 可能含逗号，故按 format 数量切分
      const parts = format.length > 0
        ? SubtitleParser.splitKeepText(payload, format.length)
        : payload.split(',', 9);
      const startIdx = format.length > 0 ? format.indexOf('start') : 1;
      const endIdx = format.length > 0 ? format.indexOf('end') : 2;
      const textIdx = format.length > 0 ? format.indexOf('text') : 9;
      if (startIdx < 0 || endIdx < 0 || textIdx < 0 || parts.length <= textIdx) {
        continue;
      }
      const startMs = SubtitleParser.parseAssTime(parts[startIdx]);
      const endMs = SubtitleParser.parseAssTime(parts[endIdx]);
      const text = SubtitleParser.stripAssOverrides(parts[textIdx]);
      if (text === '' || endMs <= startMs) {
        continue;
      }
      const cue = new SubCue();
      cue.startMs = startMs;
      cue.endMs = endMs;
      cue.text = text;
      cues.push(cue);
    }
    cues.sort((a: SubCue, b: SubCue) => a.startMs - b.startMs);
    return cues;
  }

  /** ASS 时间 h:mm:ss.cc（百分秒）→ 毫秒 */
  private static parseAssTime(t: string): number {
    const m = t.trim().match(/(\d{1,2}):(\d{1,2}):(\d{1,2})[.:](\d{1,3})/);
    if (!m) {
      return 0;
    }
    const cs = Number(m[4]);
    const csMs = m[4].length === 2 ? cs * 10 : cs; // 百分秒 → 毫秒
    return SubtitleParser.toMs(m[1], m[2], m[3], csMs.toString().padStart(3, '0'));
  }

  /** 按 format 字段数切分，最后一个 Text 保留剩余逗号 */
  private static splitKeepText(payload: string, fieldCount: number): string[] {
    const parts: string[] = [];
    let cur = '';
    let i = 0;
    while (i < payload.length && parts.length < fieldCount - 1) {
      const ch = payload.charAt(i);
      if (ch === ',') {
        parts.push(cur);
        cur = '';
      } else {
        cur += ch;
      }
      i++;
    }
    parts.push(payload.substring(i));
    return parts;
  }

  /** 剥离 HTML 标签与 \N 转换 */
  private static stripTags(text: string): string {
    return text
      .replace(/<[^>]+>/g, '')
      .replace(/\{[^}]*\}/g, '')
      .replace(/\\N/gi, '\n')
      .trim();
  }

  /** 剥离 ASS 覆盖标签 {\...}，\N/\n 转换 */
  private static stripAssOverrides(text: string): string {
    return text
      .replace(/\{[^}]*\}/g, '')
      .replace(/\\N/gi, '\n')
      .replace(/\\h/gi, ' ')
      .trim();
  }

  private static toMs(h: string, m: string, s: string, ms: string): number {
    const millis = ms.length === 1 ? Number(ms) * 100
      : ms.length === 2 ? Number(ms) * 10
        : Number(ms);
    return (Number(h) * 3600 + Number(m) * 60 + Number(s)) * 1000 + millis;
  }

  /** 二分查找当前时间应显示的字幕块，无则返回 null */
  static cueAt(cues: SubCue[], ms: number): SubCue | null {
    if (cues.length === 0) {
      return null;
    }
    let lo = 0;
    let hi = cues.length - 1;
    let result: SubCue | null = null;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      const c = cues[mid];
      if (ms < c.startMs) {
        hi = mid - 1;
      } else if (ms > c.endMs) {
        lo = mid + 1;
      } else {
        result = c;
        break;
      }
    }
    return result;
  }
}
