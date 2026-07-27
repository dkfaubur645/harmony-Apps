import { common } from '@kit.AbilityKit';
import { DetectedPerson } from './DetectionTypes';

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
