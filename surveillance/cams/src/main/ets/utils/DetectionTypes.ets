// 人形检测共享类型。所有检测相关方(CameraStreamManager / PersonDetector /
// ActivityStreamScreen / DetectionOverlay)统一从这里 import,避免循环依赖。

/** 单个检测到的人(检测帧像素坐标)。 */
export interface DetectedPerson {
  bounds: {
    left: number;
    top: number;
    width: number;
    height: number;
  };
  confidence: number;  // 0..1
}

export type DetectionEventType = 'enter' | 'leave' | 'update';

/** 检测器对外 emit 的事件。 */
export interface PersonDetectorEvent {
  type: DetectionEventType;
  timestamp: number;
  persons: DetectedPerson[];
  bestConfidence: number;
  frameSize: { width: number; height: number };
}

/** SEI 注入用的同步快照。无人时调用方应跳过(由 currentSnapshot 返回 null 表达)。 */
export interface DetectionSnapshot {
  eventType: DetectionEventType;
  persons: DetectedPerson[];
  bestConfidence: number;
  timestamp: number;
  frameSize: { width: number; height: number };
}

/** UI 内存日志条目(去重后,仅 enter/leave 入列)。 */
export interface PersonEventLog {
  timestamp: number;
  type: 'enter' | 'leave';
  personCount: number;
  bestConfidence: number;  // enter 时最高置信度;leave 时 0
  bounds: string;          // enter 时主目标框;leave 时为空
}

/** 检测器公开状态快照。 */
export interface DetectionState {
  active: boolean;
  persons: DetectedPerson[];
  lastChangeAt: number;
  frameSize: { width: number; height: number };  // 当前检测帧尺寸(UI 坐标映射用)
}
