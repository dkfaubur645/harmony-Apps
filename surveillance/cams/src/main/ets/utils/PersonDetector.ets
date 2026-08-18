import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { objectDetection, visionBase } from '@kit.CoreVisionKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  DetectedPerson, DetectionEventType, DetectionSnapshot,
  PersonDetectorEvent, PersonEventLog, DetectionState,
  Rect, FrameSize,
} from './DetectionTypes';

const TAG = 'PersonDetector';

// ObjectDetector 在 obj.labels 里返回整数类别 ID。这些 ID 映射依据 CoreVisionKit
// 类型声明 @hms.ai.vision.objectDetection.d.ts 中的注释:
//   13:Person  8:PersonHead  5:PersonFace
// 三者合并以最大化召回(部分场景人只露出头部/面部,主体框由 PersonHead 给出)。
// 若未来 SDK 模型调整 ID 映射,此处为唯一调优点。
// 注:VisionObject 只暴露数字 ID,无 label 名称字段,故无法做运行时名称自适应;
// firstDetectionLogged 会打印首帧 (labelId, score) 对,便于真机校验。
export const PERSON_LABEL_IDS: ReadonlySet<number> = new Set([13, 8, 5]);

export const MIN_CONFIDENCE = 0.5;
export const MIN_BOX_AREA_RATIO = 0.002;

// NMS 的 IoU 阈值。通用 ObjectDetector 常对同一物理人输出多个高度重叠候选框
// (例如 label 13 + label 8,或同 label 多个抖动框),不经去重会出现"一个人
// 两个红框 / 文字显示 2 人"的 bug。IoU ≥ 该阈值视为同一人,保留最高分。
// 0.45 是目标检测中常用的"同实例"判定阈值。
export const NMS_IOU_THRESHOLD = 0.45;

// 检测器输出的对象类型(spec §5.4)。用结构类型避免直接 import visionBase 的内部类型。
interface DetectedRawObject {
  labels: number[];
  score: number;
  boundingBox: Rect;
}

/** buildSeiPayload 注入到 SEI NALU 的 JSON 结构(spec §8.3)。v2 起新增 rot/mir 坐标系元数据。 */
interface SeiPayloadJson {
  v: number;
  t: number;
  ev: string;
  n: number;
  best: number;
  box: number[][];
  rot: number;   // v2:传感器帧→竖屏显示的顺时针旋转(0/90/180/270),即 cameraOrientation
  mir: number;   // v2:1=前摄(发送端预览镜像显示),0=后摄
}

/** 两个检测框的交并比(IoU)。无交集返回 0。纯函数。 */
export function boxIoU(a: DetectedPerson, b: DetectedPerson): number {
  const aB = a.bounds;
  const bB = b.bounds;
  const ax2 = aB.left + aB.width;
  const ay2 = aB.top + aB.height;
  const bx2 = bB.left + bB.width;
  const by2 = bB.top + bB.height;
  const interLeft = Math.max(aB.left, bB.left);
  const interTop = Math.max(aB.top, bB.top);
  const interRight = Math.min(ax2, bx2);
  const interBottom = Math.min(ay2, by2);
  const interW = interRight - interLeft;
  const interH = interBottom - interTop;
  if (interW <= 0 || interH <= 0) return 0;
  const interArea = interW * interH;
  const unionArea = aB.width * aB.height + bB.width * bB.height - interArea;
  return unionArea > 0 ? interArea / unionArea : 0;
}

/**
 * 非极大值抑制(NMS):合并高度重叠的框,每个"物理人"只留最高分框。
 * 贪心算法:按分数降序,逐个确认最高分剩余框,删除与之 IoU ≥ 阈值的所有框。
 * 纯函数,稳定排序不依赖输入顺序。
 */
export function suppressOverlapping(
  persons: DetectedPerson[],
  iouThreshold: number = NMS_IOU_THRESHOLD
): DetectedPerson[] {
  if (persons.length <= 1) return persons.slice();

  // 按置信度降序(稳定:同分保留原顺序)
  const sorted = persons.slice().sort((a, b) => b.confidence - a.confidence);
  const suppressed = new Array<boolean>(sorted.length).fill(false);

  for (let i = 0; i < sorted.length; i++) {
    if (suppressed[i]) continue;
    for (let j = i + 1; j < sorted.length; j++) {
      if (suppressed[j]) continue;
      if (boxIoU(sorted[i], sorted[j]) >= iouThreshold) {
        suppressed[j] = true;
      }
    }
  }
  return sorted.filter((_, idx) => !suppressed[idx]);
}

/**
 * 从 detector 原始输出过滤出"可信的人"。
 * 纯函数,无副作用,可单元测试。
 *
 * 处理顺序:
 *  1. 三个过滤条件(label ∈ PERSON_LABEL_IDS / score ≥ MIN_CONFIDENCE /
 *     areaRatio ≥ MIN_BOX_AREA_RATIO)逐个判断。
 *  2. NMS 合并高度重叠框(同一物理人的多个候选),保留最高分。
 *
 * spec §5.3/§5.4。返回的 persons.length 即真实人数统计。
 */
export function filterPersons(
  objects: DetectedRawObject[],
  frameW: number,
  frameH: number
): DetectedPerson[] {
  const persons: DetectedPerson[] = [];
  const frameArea = frameW * frameH;
  if (frameArea <= 0) return persons;

  for (const obj of objects) {
    const labels = obj.labels ?? [];
    if (!labels.some(id => PERSON_LABEL_IDS.has(id))) continue;
    const score = obj.score ?? 0;
    if (score < MIN_CONFIDENCE) continue;
    const bb = obj.boundingBox;
    const area = bb.width * bb.height;
    if (area / frameArea < MIN_BOX_AREA_RATIO) continue;
    const person: DetectedPerson = {
      bounds: { left: bb.left, top: bb.top, width: bb.width, height: bb.height },
      confidence: score,
    };
    persons.push(person);
  }
  return suppressOverlapping(persons);
}

/** 状态机当前快照(供 decideTransition 读取)。 */
export interface StateMachineState {
  active: boolean;
  lastSeenAt: number;
}

/** 状态机决策结果。eventType 为 null 表示"本次不变,不 emit"。 */
export interface StateMachineResult {
  eventType: DetectionEventType | null;
  newActive: boolean;
  newLastSeenAt: number;
}

export const LEAVE_COOLDOWN_MS = 3000;

/**
 * 纯函数状态机决策。给定当前状态 + 本次过滤后的人 + 当前时间,决定:
 *  - 是否 emit 事件(enter/leave/update/null)
 *  - 新的 active 与 lastSeenAt
 *
 * spec §6.2 翻转规则:
 *  - 有人:之前无人 → enter;之前有人 → update。lastSeenAt 持续刷新。
 *  - 无人且 active 且 (now - lastSeenAt) ≥ 冷却 → leave。
 *  - 无人但未过冷却 / 本就无人 → 不变,无事件。
 */
export function decideTransition(
  state: StateMachineState,
  persons: DetectedPerson[],
  now: number,
  leaveCooldownMs: number = LEAVE_COOLDOWN_MS
): StateMachineResult {
  const hasPersons = persons.length > 0;

  if (hasPersons) {
    if (!state.active) {
      return { eventType: 'enter', newActive: true, newLastSeenAt: now };
    }
    // 已 active,持续有人 → update
    return { eventType: 'update', newActive: true, newLastSeenAt: now };
  }

  // 无人
  if (state.active && (now - state.lastSeenAt) >= leaveCooldownMs) {
    return { eventType: 'leave', newActive: false, newLastSeenAt: state.lastSeenAt };
  }
  // 无人但未过冷却 / 本就无人 → 不变
  return { eventType: null, newActive: state.active, newLastSeenAt: state.lastSeenAt };
}

/** cams 应用专属 SEI UUID(16 字节,spec §8.2 UUID 前 16 字符的 ASCII)。客户端靠它识别我们的 SEI。 */
export const SEI_UUID_BYTES: Uint8Array = new Uint8Array([
  0x43, 0x41, 0x4D, 0x53, 0x70, 0x31, 0x30, 0x30,
  0x30, 0x30, 0x30, 0x30, 0x30, 0x2D, 0x30, 0x30,
]);  // "CAMSp10000000-00" 的 ASCII(spec §8.2)

/**
 * 把检测帧像素坐标归一化为 [0,1]。
 * 返回 [left, top, width, height] 均除以对应维度。spec §8.3。
 * frameSize 任一维度 ≤0 时返回全 0,避免除零产生 NaN/Infinity(检测帧尺寸未就绪的安全兜底)。
 */
export function normalizeBox(
  bounds: Rect,
  frameSize: FrameSize
): number[] {
  if (frameSize.width <= 0 || frameSize.height <= 0) {
    return [0, 0, 0, 0];
  }
  return [
    bounds.left / frameSize.width,
    bounds.top / frameSize.height,
    bounds.width / frameSize.width,
    bounds.height / frameSize.height,
  ];
}

/**
 * 构造 user_data_unregistered SEI NALU。
 * 结构: [06][05][size...][UUID(16)][userData][80]
 *
 * 返回**原始 NALU**(无 Annex-B 起始码),与现有 parseAnnexBNalu 路径产出的其他
 * NALU 形态一致 —— CameraStreamManager.routeNalu 直接喂给 sendH264Data,后者按
 * nalu[0]&0x1F 识别类型,因此 NALU 第一字节必须是 nal_unit_type=6 的头字节 0x06。
 * 若带 00 00 00 01 前缀,nalu[0]=0x00 → 类型被误判为 0,SEI 会被丢弃/损坏。
 *
 * payloadSize 按 H.264 ff_data 多字节编码:每 255 用一个 0xFF 前缀,末尾跟余数
 * 字节。payloadSize < 255 时退化为单字节,与历史实现/已部署客户端完全兼容。
 * spec §8.6。
 */
export function buildSeiPayload(snapshot: DetectionSnapshot): Uint8Array {
  const box: number[][] = snapshot.persons.map((p: DetectedPerson): number[] => {
    const n = normalizeBox(p.bounds, snapshot.frameSize);
    return [n[0], n[1], n[2], n[3]];
  });
  const seiPayload: SeiPayloadJson = {
    v: 2,
    t: snapshot.timestamp,
    ev: snapshot.eventType,
    n: snapshot.persons.length,
    best: snapshot.bestConfidence,    // 复用快照已算好的值,单一来源
    box,
    // v2 坐标系元数据:box 归一化坐标基于检测帧(传感器朝向,与编码视频帧同朝向);
    // rot/mir 描述"传感器帧→发送端竖屏预览"的变换,供接收端画框/裁剪头像时换算。
    // 由 CameraStreamManager 注入 snapshot;缺省 0/0 保持 v1 语义兼容。
    rot: snapshot.rotation ?? 0,
    mir: snapshot.mirrored ? 1 : 0,
  };
  const json = JSON.stringify(seiPayload);
  // ★ verified API: encodeInto returns Uint8Array
  const userData: Uint8Array = new util.TextEncoder().encodeInto(json);

  const payloadSize = 16 + userData.length;   // UUID + userData(不含 nal_hdr/pt/size/trailing)

  // ff_data 多字节 size 编码:floor(size/255) 个 0xFF 前缀 + 余数字节
  const ffCount = Math.floor(payloadSize / 255);
  const remainder = payloadSize % 255;
  const sizeBytesLen = ffCount + 1;

  // [nal_hdr(1)] [pt(1)] [size(sizeBytesLen)] [uuid(16)] [userData] [trailing(1)]
  const nal = new Uint8Array(2 + sizeBytesLen + 16 + userData.length + 1);
  let off = 0;
  nal[off++] = 0x06;              // SEI nal_unit_type=6
  nal[off++] = 0x05;              // user_data_unregistered
  for (let i = 0; i < ffCount; i++) {
    nal[off++] = 0xFF;            // 255 前缀
  }
  nal[off++] = remainder;         // 余数
  nal.set(SEI_UUID_BYTES, off); off += 16;
  nal.set(userData, off); off += userData.length;
  nal[nal.length - 1] = 0x80;     // rbsp_trailing_bits
  return nal;
}

const IDLE_INTERVAL_MS = 2000;
const ACTIVE_INTERVAL_MS = 500;
const MAX_LOG_ENTRIES = 50;

export class PersonDetector {
  private ctx: common.Context;
  private detector: objectDetection.ObjectDetector | null = null;
  private enabled = false;

  // 状态机
  private active = false;
  private lastSeenAt = 0;
  private lastChangeAt = 0;

  // 节流
  private lastDetectAt = 0;

  // 当前可见的人(update 时刷新)
  private persons: DetectedPerson[] = [];
  private bestConfidence = 0;
  private currentFrameSize: FrameSize = { width: 0, height: 0 };
  private lastEventType: DetectionEventType = 'leave';

  // 日志
  private events: PersonEventLog[] = [];

  private eventCb: ((e: PersonDetectorEvent) => void) | null = null;

  // leave 事件的一次性 SEI 快照。leave 后 active=false,常规 peekSnapshot()
  // 永远返回 null → SEI 路径收不到 leave。这里在 leave 时缓存一帧空快照,
  // peekSnapshot() 会透出它,consumeLeaveSnapshot() 在确认注入时取走(清零),
  // 保证 leave SEI 恰好注入一次且不会被防抖窗口丢弃。
  private leaveSnapshot: DetectionSnapshot | null = null;

  // 首次检测标志(用于打印 label/score 对,校验 PERSON_LABEL_IDS)
  private firstDetectionLogged = false;

  // readNextImage 互斥。imageArrival 高频回调,被节流的帧会走 drain,
  // 主路径的 readNextImage 可能与 drain 的 readNextImage 并发 → 同一
  // ImageReceiver 上未定义行为。该标志保证任意时刻仅一个在途请求。
  private processing = false;

  constructor(ctx: common.Context) {
    this.ctx = ctx;
  }

  async setEnabled(enabled: boolean): Promise<void> {
    if (this.enabled === enabled) return;
    this.enabled = enabled;
    console.info(`${TAG} setEnabled: ${enabled}`);

    if (enabled) {
      // 丢弃上轮会话残留的一次性 leave 快照(否则重新开启后会注入一帧过期
      // leave SEI),并清零节流时间戳让检测节奏立即恢复。
      this.leaveSnapshot = null;
      this.lastDetectAt = 0;
      await this.initDetector();
    } else {
      // 关闭:若之前 active,emit leave 让 UI/SEI 干净归位
      if (this.active) {
        this.emitLeave(Date.now());
      }
      this.active = false;
      this.persons = [];
      this.bestConfidence = 0;
      await this.destroyDetector();
    }
  }

  isEnabled(): boolean {
    return this.enabled;
  }

  getState(): DetectionState {
    return {
      active: this.active,
      persons: this.persons.slice(),
      lastChangeAt: this.lastChangeAt,
      frameSize: { width: this.currentFrameSize.width, height: this.currentFrameSize.height },
    };
  }

  /**
   * SEI 注入用同步快照(窥视,不消费)。无人时返回 null。
   * leave 例外:leave 后 active=false,但 leaveSnapshot 缓存了一帧空快照,
   * 窥视会返回它。leave 快照是一次性的,只有 consumeLeaveSnapshot() 才真正取走 ——
   * 若 peek 后放弃注入(如防抖未到期),快照保留到下一帧重试,事件不会丢。
   */
  peekSnapshot(): DetectionSnapshot | null {
    if (this.leaveSnapshot) return this.leaveSnapshot;
    if (!this.active || this.persons.length === 0) return null;
    const personsCopy: DetectedPerson[] = this.persons.map((p: DetectedPerson): DetectedPerson => {
      const b = p.bounds;
      return {
        bounds: { left: b.left, top: b.top, width: b.width, height: b.height },
        confidence: p.confidence,
      };
    });
    return {
      eventType: this.lastEventType,
      persons: personsCopy,
      bestConfidence: this.bestConfidence,
      timestamp: this.lastSeenAt,
      frameSize: { width: this.currentFrameSize.width, height: this.currentFrameSize.height },
    };
  }

  /**
   * 消费一次性的 leave 快照。仅当调用方确认要注入 leave SEI 时才调用;
   * 返回 null 表示当前没有待消费的 leave(普通快照无需消费)。
   */
  consumeLeaveSnapshot(): DetectionSnapshot | null {
    if (!this.leaveSnapshot) return null;
    const s = this.leaveSnapshot;
    this.leaveSnapshot = null;
    return s;
  }

  onEvent(cb: (e: PersonDetectorEvent) => void): void {
    this.eventCb = cb;
  }

  getRecentEvents(): PersonEventLog[] {
    return this.events.slice();
  }

  private currentInterval(): number {
    return this.active ? ACTIVE_INTERVAL_MS : IDLE_INTERVAL_MS;
  }

  /**
   * 由 CameraStreamManager.imageArrival 调用。
   * 读取并释放帧,跑检测(尊重节流),更新状态机,emit 事件。
   *
   * 并发保护:imageArrival 高频回调(每帧),第一帧仍在 await readNextImage 时
   * 第二帧可能再触发一次调用,两者并发读同一 ImageReceiver 行为未定义。
   * 用 processing 自旋锁保证任意时刻仅一个 readNextImage 在途;被挡住的回调
   * 直接返回,ImageReceiver 缓冲满后自动丢帧形成背压,不影响功能。
   */
  async handleFrame(receiver: image.ImageReceiver): Promise<void> {
    if (this.processing) return;          // 已有在途请求,本帧由缓冲背压丢弃
    this.processing = true;
    try {
      await this.handleFrameOnce(receiver);
    } finally {
      this.processing = false;
    }
  }

  private async handleFrameOnce(receiver: image.ImageReceiver): Promise<void> {
    const now = Date.now();
    if (!this.enabled || !this.detector) {
      this.drain(receiver);
      return;
    }
    if (now - this.lastDetectAt < this.currentInterval()) {
      this.drain(receiver);
      return;
    }
    this.lastDetectAt = now;

    let imgObj: image.Image | null = null;
    let pixelMap: image.PixelMap | null = null;
    try {
      imgObj = await receiver.readNextImage();
      if (!imgObj) return;

      const component = await imgObj.getComponent(image.ComponentType.JPEG);
      if (!component || !component.byteBuffer) return;

      const frameW = imgObj.size.width;
      const frameH = imgObj.size.height;
      const rowStride = component.rowStride;
      this.currentFrameSize = { width: frameW, height: frameH };

      pixelMap = await this.yuvToPixelMap(component.byteBuffer, frameW, frameH, rowStride);
      if (!pixelMap) return;

      const request: visionBase.Request = { inputData: { pixelMap } };
      const response = await this.detector.process(request);
      // SDK 元素类型 VisionObject 与本地 DetectedRawObject 结构一致(均含
      // labels/score/boundingBox 且 box 用 left/top/width/height),可安全直转。
      const sdkObjects: objectDetection.VisionObject[] = response ? response.objects : [];
      const objects: DetectedRawObject[] = sdkObjects as DetectedRawObject[];

      // 首次检测:打印 label/score 对,校验 PERSON_LABEL_IDS
      if (!this.firstDetectionLogged && objects.length > 0) {
        const pairs = objects.map(o => `(${o.labels?.join('/')},${o.score?.toFixed(2)})`).join(' ');
        const idList = Array.from(PERSON_LABEL_IDS).join(',');
        console.info(`${TAG} first detection raw: ${pairs} | PERSON_LABEL_IDS=[${idList}]`);
        this.firstDetectionLogged = true;
      }

      const persons = filterPersons(objects, frameW, frameH);
      this.applyDetection(persons, now);
    } catch (e) {
      console.error(`${TAG} handleFrame error: ${(e as BusinessError).code ?? ''} ${(e as Error).message ?? ''}`);
    } finally {
      if (imgObj) { try { imgObj.release(); } catch (e) { /* ignore */ } }
      if (pixelMap) { try { pixelMap.release(); } catch (e) { /* ignore */ } }
    }
  }

  /** 把检测结果交给状态机决策并 emit。 */
  private applyDetection(persons: DetectedPerson[], now: number): void {
    const result = decideTransition(
      { active: this.active, lastSeenAt: this.lastSeenAt },
      persons, now
    );

    // 更新内部状态
    this.active = result.newActive;
    this.lastSeenAt = result.newLastSeenAt;
    this.persons = persons;

    if (persons.length > 0) {
      this.bestConfidence = persons.reduce((m, p) => Math.max(m, p.confidence), 0);
    } else {
      this.bestConfidence = 0;
    }

    if (result.eventType === null) return;

    this.lastEventType = result.eventType;
    this.lastChangeAt = now;

    const eventPersons: DetectedPerson[] = persons.map((p: DetectedPerson): DetectedPerson => {
      const b = p.bounds;
      return {
        bounds: { left: b.left, top: b.top, width: b.width, height: b.height },
        confidence: p.confidence,
      };
    });
    const event: PersonDetectorEvent = {
      type: result.eventType,
      timestamp: now,
      persons: eventPersons,
      bestConfidence: this.bestConfidence,
      frameSize: { width: this.currentFrameSize.width, height: this.currentFrameSize.height },
    };
    this.eventCb?.(event);

    // 仅 enter/leave 入日志(update 不入,去重)
    if (result.eventType === 'enter' || result.eventType === 'leave') {
      this.pushLog(result.eventType, persons, now);
    }

    // leave:缓存一帧空快照,供 peekSnapshot/consumeLeaveSnapshot 注入一次 leave SEI(spec §8.4)
    if (result.eventType === 'leave') {
      this.leaveSnapshot = {
        eventType: 'leave',
        persons: [],
        bestConfidence: 0,
        timestamp: now,
        frameSize: { width: this.currentFrameSize.width, height: this.currentFrameSize.height },
      };
    }
  }

  private emitLeave(now: number): void {
    this.lastEventType = 'leave';
    this.lastChangeAt = now;
    const event: PersonDetectorEvent = {
      type: 'leave', timestamp: now, persons: [],
      bestConfidence: 0,
      frameSize: { width: this.currentFrameSize.width, height: this.currentFrameSize.height },
    };
    this.eventCb?.(event);
    this.pushLog('leave', [], now);
    // 与 applyDetection 的 leave 分支一致:缓存一次 leave 快照供 SEI 注入
    this.leaveSnapshot = {
      eventType: 'leave',
      persons: [],
      bestConfidence: 0,
      timestamp: now,
      frameSize: { width: this.currentFrameSize.width, height: this.currentFrameSize.height },
    };
  }

  private pushLog(type: DetectionEventType, persons: DetectedPerson[], now: number): void {
    // 记录所有人框坐标(紧凑格式),用于回溯分析;leave 时为空。
    const bounds = type === 'enter'
      ? persons.map((p: DetectedPerson): string =>
          `(${p.bounds.left},${p.bounds.top}),${p.bounds.width}x${p.bounds.height}`).join(';')
      : '';
    const log: PersonEventLog = {
      timestamp: now,
      type,
      personCount: persons.length,
      bestConfidence: type === 'enter' ? this.bestConfidence : 0,
      bounds,
    };
    this.events.unshift(log);
    if (this.events.length > MAX_LOG_ENTRIES) {
      this.events = this.events.slice(0, MAX_LOG_ENTRIES);
    }
  }

  /** YUV_420_SP → PixelMap,修双平面剥离(spec §5.5)。 */
  private async yuvToPixelMap(
    yuvBuf: ArrayBuffer, frameW: number, frameH: number, rowStride: number
  ): Promise<image.PixelMap | null> {
    const yRows = frameH;
    const uvRows = frameH >> 1;
    // Math.ceil 防御奇数分辨率(实际相机分辨率均为偶数,影响极小,但避免末字节截断)。
    const dst = new Uint8Array(Math.ceil(frameW * frameH * 3 / 2));

    for (let r = 0; r < yRows; r++) {
      dst.set(new Uint8Array(yuvBuf, r * rowStride, frameW), r * frameW);
    }
    const uvBase = yRows * rowStride;
    for (let r = 0; r < uvRows; r++) {
      dst.set(new Uint8Array(yuvBuf, uvBase + r * rowStride, frameW),
              yRows * frameW + r * frameW);
    }

    try {
      return await image.createPixelMap(dst.buffer, {
        size: { width: frameW, height: frameH },
        srcPixelFormat: 8,  // YUV_420_SP(spec §5.5:NV12/NV21 对检测框精度无显著影响)
      });
    } catch (e) {
      console.error(`${TAG} yuvToPixelMap failed: ${(e as Error).message}`);
      return null;
    }
  }

  /** 排水:保持 ImageReceiver 缓冲队列活着,即便跳过检测。 */
  private async drain(receiver: image.ImageReceiver): Promise<void> {
    try {
      const img = await receiver.readNextImage();
      if (img) img.release();
    } catch (e) { /* ignore */ }
  }

  private async initDetector(): Promise<void> {
    if (this.detector) return;
    try {
      this.detector = await objectDetection.ObjectDetector.create();
    } catch (e) {
      console.error(`${TAG} initDetector failed: ${(e as Error).message}`);
      this.detector = null;
    }
  }

  private async destroyDetector(): Promise<void> {
    if (!this.detector) return;
    try {
      await this.detector.destroy();
      console.info(`${TAG} detector destroyed`);
    } catch (e) {
      console.error(`${TAG} destroyDetector failed: ${(e as Error).message}`);
    }
    this.detector = null;
  }

  async release(): Promise<void> {
    await this.setEnabled(false);
  }
}
