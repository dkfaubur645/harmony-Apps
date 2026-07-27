import { common } from '@kit.AbilityKit';
import { DetectedPerson, DetectionEventType } from './DetectionTypes';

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
