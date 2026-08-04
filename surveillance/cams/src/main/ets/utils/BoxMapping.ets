import { Rect, FrameSize, BoxRect } from './DetectionTypes';

/**
 * 把单个检测框(检测帧像素坐标)映射到预览 Surface 上的绝对像素矩形(含 contain 对齐)。
 *
 * 三步映射(spec §9.4 + v2 坐标系修复):
 *  1. 检测帧(传感器朝向)→ 显示朝向:按 rotationCW 顺时针旋转 + 前摄水平镜像
 *  2. 显示朝向像素 → 归一化 [0,1]
 *  3. 归一化 → 预览 Surface(按 contain 对齐居中缩放到 Surface,保留长宽比)
 *
 * rotationCW 语义:传感器帧需顺时针旋转该角度才能在屏幕上直立显示。
 * 竖屏 = cameraOrientation(0/90/180/270);横屏全屏 = cameraOrientation - 90。
 * 方向约定与 HarmonyOS CameraKit cameraOrientation 一致(顺时针)。
 * ★ 真机校验:若竖屏下框沿对角线镜像(即旋转方向反了),把 ROTATE_CW 改为
 *   ROTATE_CCW 方向即可,其余逻辑不变。
 *
 * 任一尺寸未就绪(≤0)返回 null,调用方据此跳过渲染。
 *
 * 纯函数,无 ArkUI 依赖,可单元测试。DetectionOverlay.computeBoxRect 委托给它。
 */
export function mapBoxToSurface(
  bounds: Rect,
  detectionFrameSize: FrameSize,
  previewSize: FrameSize,
  rotationCW: number = 0,
  mirrored: boolean = false
): BoxRect | null {
  const dW = detectionFrameSize.width;
  const dH = detectionFrameSize.height;
  const W = previewSize.width;
  const H = previewSize.height;
  if (W <= 0 || H <= 0 || dW <= 0 || dH <= 0) return null;

  // 步骤1:检测帧(传感器朝向)→ 显示朝向(旋转 + 前摄镜像),像素矩形
  const disp = rotateAndMirrorBox(bounds, detectionFrameSize, rotationCW, mirrored);
  const dispFrame = rotatedFrameSize(detectionFrameSize, rotationCW);

  // 步骤2:显示朝向 → 归一化
  const nx = disp.left / dispFrame.width;
  const ny = disp.top / dispFrame.height;
  const nw = disp.width / dispFrame.width;
  const nh = disp.height / dispFrame.height;

  // 步骤3:归一化 → 预览 Surface(contain 对齐)
  const videoAspect = dispFrame.width / dispFrame.height;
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

/** 旋转后帧尺寸(rotationCW 为 90/270 时交换宽高)。归一化除数的唯一来源。 */
export function rotatedFrameSize(frameSize: FrameSize, rotationCW: number): FrameSize {
  const r = normalizeRotation(rotationCW);
  if (r === 90 || r === 270) {
    return { width: frameSize.height, height: frameSize.width };
  }
  return { width: frameSize.width, height: frameSize.height };
}

/**
 * 把检测框从检测帧(传感器朝向)变换到显示朝向的像素坐标:
 *  1. 按 rotationCW 顺时针旋转(0/90/180/270,框在旋转后帧空间内);
 *  2. 再水平镜像(前摄预览镜像显示;镜像轴为旋转后帧的垂直中线)。
 *
 * 返回坐标位于 rotatedFrameSize(frameSize, rotationCW) 描述的帧空间。
 * 纯函数,无副作用。真机校验入口见 mapBoxToSurface 注释。
 */
export function rotateAndMirrorBox(
  bounds: Rect,
  frameSize: FrameSize,
  rotationCW: number,
  mirrored: boolean
): Rect {
  const r = normalizeRotation(rotationCW);
  const W = frameSize.width;
  const H = frameSize.height;
  let l = bounds.left;
  let t = bounds.top;
  let w = bounds.width;
  let h = bounds.height;

  // 顺时针旋转 90°:新 x = H - (旧 y + 旧 h),新 y = 旧 x,宽高互换。
  // (角点验证:旧左上(0,0)→新右上;旧左下(0,H)→新左上,见 mapBoxToSurface 注释)
  if (r === 90) {
    const nl = H - t - h;
    const nt = l;
    const nw = h;
    const nh = w;
    l = nl; t = nt; w = nw; h = nh;
  } else if (r === 180) {
    l = W - l - w;
    t = H - t - h;
  } else if (r === 270) {
    // 顺时针 270° = 逆时针 90°:新 x = 旧 y,新 y = W - (旧 x + 旧 w),宽高互换。
    const nl = t;
    const nt = W - l - w;
    const nw = h;
    const nh = w;
    l = nl; t = nt; w = nw; h = nh;
  }
  // r === 0:原样。

  if (mirrored) {
    // 水平镜像:以旋转后帧垂直中线为轴,左↔右互换。
    l = rotatedFrameSize(frameSize, r).width - l - w;
  }
  return { left: l, top: t, width: w, height: h };
}

/** 归一化到 [0, 360) 并规整为 0/90/180/270(非 90 倍数按最近档位取整)。 */
function normalizeRotation(rotationCW: number): number {
  let r = ((rotationCW % 360) + 360) % 360;
  const steps = [0, 90, 180, 270];
  let best = 0;
  let bestDiff = Math.abs(r - steps[0]);
  for (let i = 1; i < steps.length; i++) {
    const diff = Math.abs(r - steps[i]);
    if (diff < bestDiff) {
      bestDiff = diff;
      best = steps[i];
    }
  }
  return best;
}
