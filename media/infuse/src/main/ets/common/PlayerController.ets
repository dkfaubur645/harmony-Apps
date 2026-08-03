/**
 * PlayerController.ets - AVPlayer 封装
 *
 * 管理 AVPlayer 状态机（idle→initialized→prepared→playing…），
 * 对 UI 暴露：prepare/play/pause/seek/speed/音量/音轨切换/循环/进度回调。
 * 网络源（WebDAV Basic Auth）通过带 header 的 MediaSource 流式播放。
 */
import { media } from '@kit.MediaKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { VideoItem } from '../model/Models';

const TAG = 'PlayerController';

/** 音/视频轨道描述（来自 getTrackDescription） */
export class TrackInfo {
  index: number = 0;
  /** AUDIO / VIDEO / SUBTITLE / TIMED */
  type: string = '';
  language: string = '';
  /** 显示名 */
  label: string = '';
}

export interface PlayerCallbacks {
  onStateChanged: (state: string) => void;
  onProgress: (currentMs: number, durationMs: number) => void;
  onVideoSize: (width: number, height: number) => void;
  onError: (message: string) => void;
}

/** 缩放模式 */
export enum ZoomMode {
  FIT = 0,    // 自适应（保留比例，留黑边）
  FILL = 1,   // 铺满（裁剪）
  Z100 = 2,   // 100%
  Z125 = 3,   // 125%
  Z150 = 4,   // 150%
  Z200 = 5    // 200%
}

export class PlayerController {
  private player: media.AVPlayer | null = null;
  private callbacks: PlayerCallbacks | null = null;
  private surfaceId: string = '';
  private tracks: TrackInfo[] = [];
  durationMs: number = 0;
  currentMs: number = 0;

  setCallbacks(cb: PlayerCallbacks): void {
    this.callbacks = cb;
  }

  getTracks(): TrackInfo[] {
    return this.tracks.slice();
  }

  /**
   * 创建播放器并加载媒体。
   * item.authHeader 非空时用 MediaSource 携带请求头（WebDAV 鉴权）。
   */
  async open(item: VideoItem, surfaceId: string, startAtMs: number): Promise<void> {
    this.surfaceId = surfaceId;
    const player = await media.createAVPlayer();
    this.player = player;
    this.bindEvents(player, startAtMs);

    if (item.authHeader !== '' && item.uri.startsWith('http')) {
      const headers: Record<string, string> = { 'Authorization': item.authHeader };
      const source = media.createMediaSourceWithUrl(item.uri, headers);
      const strategy: media.PlaybackStrategy = {
        preferredBufferDuration: 4
      };
      player.setMediaSource(source, strategy);
    } else {
      player.url = item.uri;
    }
  }

  private bindEvents(player: media.AVPlayer, startAtMs: number): void {
    player.on('stateChange', async (state: string) => {
      hilog.info(0x0001, TAG, 'state: %{public}s', state);
      if (this.callbacks) {
        this.callbacks.onStateChanged(state);
      }
      switch (state) {
        case 'initialized':
          player.surfaceId = this.surfaceId;
          player.prepare();
          break;
        case 'prepared':
          this.durationMs = player.duration;
          await this.loadTracks(player);
          if (startAtMs > 3000 && (this.durationMs === 0 || startAtMs < this.durationMs - 5000)) {
            player.seek(startAtMs, media.SeekMode.SEEK_CLOSEST);
          }
          player.play();
          break;
        case 'completed':
          this.currentMs = this.durationMs;
          break;
        default:
          break;
      }
    });
    player.on('timeUpdate', (timeMs: number) => {
      this.currentMs = timeMs;
      if (this.callbacks) {
        this.callbacks.onProgress(timeMs, this.durationMs);
      }
    });
    player.on('videoSizeChange', (w: number, h: number) => {
      if (this.callbacks) {
        this.callbacks.onVideoSize(w, h);
      }
    });
    player.on('error', (err: BusinessError) => {
      hilog.error(0x0001, TAG, 'player error: %{public}s', JSON.stringify(err));
      if (this.callbacks) {
        this.callbacks.onError(`播放失败 (${err.code})`);
      }
    });
  }

  private async loadTracks(player: media.AVPlayer): Promise<void> {
    try {
      const descs = await player.getTrackDescription();
      const out: TrackInfo[] = [];
      for (const d of descs) {
        const rec = d as Record<string, Object>;
        const info = new TrackInfo();
        info.index = (rec['track_index'] as number) ?? -1;
        // MediaType: AUD=0 / VID=1 / SUBTITLE=2
        const tt = (rec['track_type'] as number) ?? -1;
        info.type = tt === 0 ? 'AUDIO' : tt === 1 ? 'VIDEO' : tt === 2 ? 'SUBTITLE' : 'OTHER';
        info.language = (rec['language'] as string) ?? '';
        info.label = info.language !== '' ? info.language : info.type;
        out.push(info);
      }
      this.tracks = out;
    } catch (e) {
      hilog.warn(0x0001, TAG, 'getTrackDescription failed: %{public}s', JSON.stringify(e));
      this.tracks = [];
    }
  }

  /** 取所有音频轨 */
  audioTracks(): TrackInfo[] {
    return this.tracks.filter((t: TrackInfo) => t.type === 'AUDIO');
  }

  /** 切换音频轨；index<=0 还原默认 */
  async selectAudio(index: number): Promise<void> {
    if (!this.player) {
      return;
    }
    try {
      if (index <= 0) {
        await this.player.deselectTrack(this.currentAudioIndex());
      } else {
        await this.player.selectTrack(index);
      }
    } catch (e) {
      hilog.warn(0x0001, TAG, 'selectTrack failed: %{public}s', JSON.stringify(e));
    }
  }

  private currentAudioIndex(): number {
    const a = this.tracks.filter((t: TrackInfo) => t.type === 'AUDIO');
    return a.length > 0 ? a[0].index : -1;
  }

  isPlaying(): boolean {
    return this.player !== null && this.player.state === 'playing';
  }

  async play(): Promise<void> {
    if (this.player && (this.player.state === 'paused' || this.player.state === 'prepared'
      || this.player.state === 'completed')) {
      await this.player.play();
    }
  }

  async pause(): Promise<void> {
    if (this.player && this.player.state === 'playing') {
      await this.player.pause();
    }
  }

  /** 软音量 0~1 */
  setVolume(vol: number): void {
    if (this.player) {
      const v = Math.max(0, Math.min(1, vol));
      this.player.setVolume(v);
    }
  }

  seek(ms: number): void {
    if (this.player) {
      const target = Math.max(0, Math.min(ms, this.durationMs));
      this.player.seek(target, media.SeekMode.SEEK_CLOSEST);
    }
  }

  setSpeed(speed: number): void {
    if (!this.player) {
      return;
    }
    let mode = media.PlaybackSpeed.SPEED_FORWARD_1_00_X;
    if (speed === 0.5) {
      mode = media.PlaybackSpeed.SPEED_FORWARD_0_50_X;
    } else if (speed === 0.75) {
      mode = media.PlaybackSpeed.SPEED_FORWARD_0_75_X;
    } else if (speed === 1.25) {
      mode = media.PlaybackSpeed.SPEED_FORWARD_1_25_X;
    } else if (speed === 1.5) {
      mode = media.PlaybackSpeed.SPEED_FORWARD_1_50_X;
    } else if (speed === 1.75) {
      mode = media.PlaybackSpeed.SPEED_FORWARD_1_75_X;
    } else if (speed === 2) {
      mode = media.PlaybackSpeed.SPEED_FORWARD_2_00_X;
    }
    this.player.setSpeed(mode);
  }

  setLoop(loop: boolean): void {
    if (this.player) {
      this.player.loop = loop;
    }
  }

  /** 设置视频缩放（自适应=FIT，铺满=FIT_CROP 裁剪；数字缩放由 UI 用 transform 实现） */
  setZoom(mode: ZoomMode): void {
    if (!this.player) {
      return;
    }
    if (mode === ZoomMode.FIT) {
      this.player.videoScaleType = media.VideoScaleType.VIDEO_SCALE_TYPE_FIT;
    } else {
      this.player.videoScaleType = media.VideoScaleType.VIDEO_SCALE_TYPE_FIT_CROP;
    }
  }

  async release(): Promise<void> {
    if (this.player) {
      try {
        this.player.off('stateChange');
        this.player.off('timeUpdate');
        this.player.off('videoSizeChange');
        this.player.off('error');
        await this.player.release();
      } catch (e) {
        // ignore
      }
      this.player = null;
    }
  }
}
