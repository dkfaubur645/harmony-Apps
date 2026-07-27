import { Rect, FrameSize, BoxRect } from './DetectionTypes';

/**
 * 把单个检测框(检测帧像素坐标)映射到预览 Surface 上的绝对像素矩形(含 contain 对齐)。
 *
 * 两步映射(spec §9.4):
 *  1. 检测帧像素 → 归一化 [0,1]
 *  2. 归一化 → 预览 Surface(检测帧按 contain 对齐居中缩放到 Surface,保留长宽比)
 *
 * 任一尺寸未就绪(≤0)返回 null,调用方据此跳过渲染。
 *
 * 纯函数,无 ArkUI 依赖,可单元测试。DetectionOverlay.computeBoxRect 委托给它。
 */
export function mapBoxToSurface(
  bounds: Rect,
  detectionFrameSize: FrameSize,
  previewSize: FrameSize
): BoxRect | null {
  const dW = detectionFrameSize.width;
  const dH = detectionFrameSize.height;
  const W = previewSize.width;
  const H = previewSize.height;
  if (W <= 0 || H <= 0 || dW <= 0 || dH <= 0) return null;

  // 步骤1:检测帧 → 归一化
  const nx = bounds.left / dW;
  const ny = bounds.top / dH;
  const nw = bounds.width / dW;
  const nh = bounds.height / dH;

  // 步骤2:归一化 → 预览 Surface(contain 对齐)
  const videoAspect = dW / dH;
  const surfaceAspect = W / H;
  let dispW: number, dispH: number, offsetX: number, offsetY: number;
  if (videoAspect > surfaceAspect) {
    dispW = W;        dispH = W / videoAspect;
    offsetX = 0;      offsetY = (H - dispH) / 2;
  } else {
    dispW = H * videoAspect;  dispH = H;
    offsetX = (W - dispW) / 2; offsetY = 0;
  }
  const rect: BoxRect = {
    x: offsetX + nx * dispW,
    y: offsetY + ny * dispH,
    w: nw * dispW,
    h: nh * dispH,
  };
  return rect;
}
