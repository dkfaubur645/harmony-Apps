import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { DetectedPerson, DetectionEventType, DetectionSnapshot } from './DetectionTypes';

const TAG = 'PersonDetector';

// ObjectDetector 在 obj.labels 里返回整数类别 ID。这些 ID 未在公开 CoreVisionKit
// 参考中 document;13/8/5 是上一版实现使用的值,此处保留。
// 若设备 SDK 把"人"映射到不同 ID,这是唯一调优点。
// TODO(validate): 首次检测时打印完整 (labelId, score) 对,以真机输出校验此集合。
export const PERSON_LABEL_IDS: ReadonlySet<number> = new Set([13, 8, 5]);

export const MIN_CONFIDENCE = 0.5;
export const MIN_BOX_AREA_RATIO = 0.002;

// 检测器输出的对象类型(spec §5.4)。用结构类型避免直接 import visionBase 的内部类型。
interface DetectedRawObject {
  labels: number[];
  score: number;
  boundingBox: { left: number; top: number; width: number; height: number };
}

/**
 * 从 detector 原始输出过滤出"可信的人"。
 * 纯函数,无副作用,可单元测试。
 *
 * 三个过滤条件全部满足才保留:
 *  - label ∈ PERSON_LABEL_IDS
 *  - score ≥ MIN_CONFIDENCE
 *  - boxArea / frameArea ≥ MIN_BOX_AREA_RATIO
 *
 * spec §5.3/§5.4。收集所有命中(不 break),persons.length 即人数统计。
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
    persons.push({
      bounds: { left: bb.left, top: bb.top, width: bb.width, height: bb.height },
      confidence: score,
    });
  }
  return persons;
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

/** cams 应用专属 SEI UUID(16 字节)。客户端靠它识别我们的 SEI。 */
export const SEI_UUID_BYTES: Uint8Array = new Uint8Array([
  0x43, 0x41, 0x4D, 0x53, 0x70, 0x31, 0x30, 0x30,
  0x30, 0x30, 0x30, 0x30, 0x2D, 0x30, 0x30, 0x30,
]);  // "CAMSp10000000-000" 的 ASCII(spec §8.2)

/**
 * 把检测帧像素坐标归一化为 [0,1]。
 * 返回 [left, top, width, height] 均除以对应维度。spec §8.3。
 */
export function normalizeBox(
  bounds: { left: number; top: number; width: number; height: number },
  frameSize: { width: number; height: number }
): [number, number, number, number] {
  return [
    bounds.left / frameSize.width,
    bounds.top / frameSize.height,
    bounds.width / frameSize.width,
    bounds.height / frameSize.height,
  ];
}

/**
 * 构造 user_data_unregistered SEI NALU(Annex-B 格式)。
 * 结构: [00 00 00 01][06][05][len][UUID(16)][userData][80]
 * payloadSize 单字节处理(假设 JSON+UUID < 256B;检测场景通常 <100B)。
 * spec §8.6。
 */
export function buildSeiPayload(snapshot: DetectionSnapshot): Uint8Array {
  const box: number[][] = snapshot.persons.map(p => {
    const n = normalizeBox(p.bounds, snapshot.frameSize);
    return [n[0], n[1], n[2], n[3]];
  });
  const json = JSON.stringify({
    v: 1,
    t: snapshot.timestamp,
    ev: snapshot.eventType,
    n: snapshot.persons.length,
    best: snapshot.bestConfidence,    // 复用快照已算好的值,单一来源
    box,
  });
  // ★ verified API: encodeInto returns Uint8Array
  const userData: Uint8Array = new util.TextEncoder().encodeInto(json);

  const payloadSize = 16 + userData.length;
  if (payloadSize > 254) {
    console.warn(`${TAG} buildSeiPayload: payload ${payloadSize} >254,需多字节 size 编码(检测场景不应发生)`);
  }

  // [start(4)] [nal_hdr(1)] [pt(1)] [size(1)] [uuid(16)] [userData] [trailing(1)]
  const seiBody = new Uint8Array(3 + 16 + userData.length + 1);
  seiBody[0] = 0x06;                  // SEI
  seiBody[1] = 0x05;                  // user_data_unregistered
  seiBody[2] = payloadSize;           // 单字节 size
  seiBody.set(SEI_UUID_BYTES, 3);
  seiBody.set(userData, 3 + 16);
  seiBody[seiBody.length - 1] = 0x80; // rbsp_trailing_bits

  const nal = new Uint8Array(4 + seiBody.length);
  nal.set([0, 0, 0, 1], 0);           // Annex-B start code
  nal.set(seiBody, 4);
  return nal;
}
