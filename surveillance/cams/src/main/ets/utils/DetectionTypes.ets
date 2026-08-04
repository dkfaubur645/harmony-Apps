// 人形检测共享类型。所有检测相关方(CameraStreamManager / PersonDetector /
// ActivityStreamScreen / DetectionOverlay)统一从这里 import,避免循环依赖。
//
// 注意:ArkTS 禁止把"对象字面量"当作类型声明(arkts-no-obj-literals-as-types),
// 所以这里所有结构都是命名的 interface,而不使用 { left: number; ... } 这种内联形态。

/** 像素矩形(检测框、检测帧尺寸等通用)。 */
export interface Rect {
  left: number;
  top: number;
  width: number;
  height: number;
}

/** 仅含宽高的尺寸(检测帧 / 预览 Surface)。 */
export interface FrameSize {
  width: number;
  height: number;
}

/** 预览 Surface 上计算出的绝对像素矩形(含 contain 对齐偏移)。供 DetectionOverlay 使用。 */
export interface BoxRect {
  x: number;
  y: number;
  w: number;
  h: number;
}

/** 单个检测到的人(检测帧像素坐标)。 */
export interface DetectedPerson {
  bounds: Rect;
  confidence: number;  // 0..1
}

export type DetectionEventType = 'enter' | 'leave' | 'update';

/** 检测器对外 emit 的事件。 */
export interface PersonDetectorEvent {
  type: DetectionEventType;
  timestamp: number;
  persons: DetectedPerson[];
  bestConfidence: number;
  frameSize: FrameSize;
}

/** SEI 注入用的同步快照。无人时调用方应跳过(由 currentSnapshot 返回 null 表达)。 */
export interface DetectionSnapshot {
  eventType: DetectionEventType;
  persons: DetectedPerson[];
  bestConfidence: number;
  timestamp: number;
  frameSize: FrameSize;
  /**
   * SEI v2:传感器帧 → 竖屏显示的顺时针旋转(0/90/180/270),即 cameraOrientation。
   * 由 CameraStreamManager 在构建 SEI 时注入;PersonDetector 自身不知道相机朝向。
   * 未注入时缺省 0,与 v1 行为一致。
   */
  rotation?: number;
  /**
   * SEI v2:1 = 前摄(发送端本地预览为镜像显示)。由 CameraStreamManager 注入。
   * 未注入时缺省 false,与 v1 行为一致。
   */
  mirrored?: boolean;
}

/** UI 内存日志条目(去重后,仅 enter/leave 入列)。 */
export interface PersonEventLog {
  timestamp: number;
  type: DetectionEventType;
  personCount: number;
  bestConfidence: number;  // enter 时最高置信度;leave 时 0
  bounds: string;          // enter 时主目标框;leave 时为空
}

/** 检测器公开状态快照。 */
export interface DetectionState {
  active: boolean;
  persons: DetectedPerson[];
  lastChangeAt: number;
  frameSize: FrameSize;  // 当前检测帧尺寸(UI 坐标映射用)
}
