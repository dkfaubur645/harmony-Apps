import { describe, it, expect } from '@ohos/hypium';
import { mapBoxToSurface, rotateAndMirrorBox, rotatedFrameSize } from '../../../main/ets/utils/BoxMapping';
import { Rect, FrameSize } from '../../../main/ets/utils/DetectionTypes';

export default function boxMappingTest(): void {
  describe('mapBoxToSurface', () => {
    const bounds: Rect = { left: 160, top: 120, width: 320, height: 240 };

    it('尺寸未就绪(预览为 0)返回 null', 0, () => {
      const r = mapBoxToSurface(bounds, { width: 640, height: 480 }, { width: 0, height: 0 });
      expect(r).assertNull();
    });

    it('尺寸未就绪(检测帧为 0)返回 null', 0, () => {
      const r = mapBoxToSurface(bounds, { width: 0, height: 0 }, { width: 1080, height: 1920 });
      expect(r).assertNull();
    });

    it('宽负数也视为未就绪返回 null', 0, () => {
      const r = mapBoxToSurface(bounds, { width: -1, height: 480 }, { width: 1080, height: 1920 });
      expect(r).assertNull();
    });

    it('contain:video 比 Surface 更宽 → 上下留黑,横向铺满', 0, () => {
      // videoAspect = 640/480 = 1.333;surfaceAspect = 1080/1920 = 0.5625
      // videoAspect > surfaceAspect → dispW=1080, dispH=1080/1.333=810
      // offsetX=0, offsetY=(1920-810)/2=555
      // bounds 归一化:left=160/640=0.25, top=120/480=0.25, w=0.5, h=0.5
      const r = mapBoxToSurface(bounds, { width: 640, height: 480 }, { width: 1080, height: 1920 });
      expect(r === null).assertFalse();
      const rect = r as any;
      expect(rect.x).assertEqual(0 + 0.25 * 1080);      // 270
      expect(rect.y).assertEqual(555 + 0.25 * 810);     // 555 + 202.5 = 757.5
      expect(rect.w).assertEqual(0.5 * 1080);           // 540
      expect(rect.h).assertEqual(0.5 * 810);            // 405
    });

    it('contain:video 比 Surface 更窄 → 左右留黑,纵向铺满', 0, () => {
      // videoAspect = 640/480 = 1.333;surfaceAspect = 1920/1080 = 1.778
      // videoAspect ≤ surfaceAspect → dispW=1080*1.333=1440, dispH=1080
      // offsetX=(1920-1440)/2=240, offsetY=0
      const r = mapBoxToSurface(bounds, { width: 640, height: 480 }, { width: 1920, height: 1080 });
      expect(r === null).assertFalse();
      const rect = r as any;
      expect(rect.x).assertEqual(240 + 0.25 * 1440);    // 240 + 360 = 600
      expect(rect.y).assertEqual(0 + 0.25 * 1080);      // 270
      expect(rect.w).assertEqual(0.5 * 1440);           // 720
      expect(rect.h).assertEqual(0.5 * 1080);           // 540
    });

    it('完全相同的宽高比 → 无偏移,铺满 Surface', 0, () => {
      // videoAspect = surfaceAspect = 640/480 → else 分支:dispW=480*1.333=640, dispH=480
      // offsetX=(640-640)/2=0, offsetY=0
      const r = mapBoxToSurface(bounds, { width: 640, height: 480 }, { width: 640, height: 480 });
      expect(r === null).assertFalse();
      const rect = r as any;
      expect(rect.x).assertEqual(160);   // 像素坐标直接 1:1
      expect(rect.y).assertEqual(120);
      expect(rect.w).assertEqual(320);
      expect(rect.h).assertEqual(240);
    });
  });

  describe('rotateAndMirrorBox', () => {
    // 传感器朝向 640×480(横向),左上角框(0,0,160,240),验证各方向旋转/镜像的像素结果
    const frame: FrameSize = { width: 640, height: 480 };
    const topLeft: Rect = { left: 0, top: 0, width: 160, height: 240 };

    it('rotation=0 不旋转,原样返回', 0, () => {
      const r = rotateAndMirrorBox(topLeft, frame, 0, false);
      expect(r.left).assertEqual(0);
      expect(r.top).assertEqual(0);
      expect(r.width).assertEqual(160);
      expect(r.height).assertEqual(240);
    });

    it('rotation=90:顺时针旋转,帧变 480×640,原左上角框落到右上', 0, () => {
      // 90°CW:l' = H-t-h = 480-0-240 = 240, t' = l = 0, w' = h = 240, h' = w = 160
      const r = rotateAndMirrorBox(topLeft, frame, 90, false);
      expect(r.left).assertEqual(240);
      expect(r.top).assertEqual(0);
      expect(r.width).assertEqual(240);
      expect(r.height).assertEqual(160);
      expect(rotatedFrameSize(frame, 90).width).assertEqual(480);
      expect(rotatedFrameSize(frame, 90).height).assertEqual(640);
    });

    it('rotation=270:顺时针 270°,原左上角框落到左下', 0, () => {
      // 270°CW:l' = t = 0, t' = W-l-w = 640-0-160 = 480, w' = h = 240, h' = w = 160
      const r = rotateAndMirrorBox(topLeft, frame, 270, false);
      expect(r.left).assertEqual(0);
      expect(r.top).assertEqual(480);
      expect(r.width).assertEqual(240);
      expect(r.height).assertEqual(160);
    });

    it('rotation=180:中心对称翻转', 0, () => {
      // 180°:l' = W-l-w = 480, t' = H-t-h = 240, 宽高不变
      const r = rotateAndMirrorBox(topLeft, frame, 180, false);
      expect(r.left).assertEqual(480);
      expect(r.top).assertEqual(240);
      expect(r.width).assertEqual(160);
      expect(r.height).assertEqual(240);
    });

    it('mirrored=true:水平镜像(仅左↔右互换)', 0, () => {
      // l' = 640-0-160 = 480,其余不变
      const r = rotateAndMirrorBox(topLeft, frame, 0, true);
      expect(r.left).assertEqual(480);
      expect(r.top).assertEqual(0);
      expect(r.width).assertEqual(160);
      expect(r.height).assertEqual(240);
    });

    it('rotation=90 + mirrored:先旋转再镜像,原左上角框回到左上', 0, () => {
      // 90° 后为 (240,0,240,160)@480×640;镜像 l' = 480-240-240 = 0
      const r = rotateAndMirrorBox(topLeft, frame, 90, true);
      expect(r.left).assertEqual(0);
      expect(r.top).assertEqual(0);
      expect(r.width).assertEqual(240);
      expect(r.height).assertEqual(160);
    });

    it('负角度归一化:rotation=-90 等价于 270', 0, () => {
      const r = rotateAndMirrorBox(topLeft, frame, -90, false);
      expect(r.left).assertEqual(0);
      expect(r.top).assertEqual(480);
    });
  });

  describe('mapBoxToSurface(旋转/镜像 → 显示 Surface)', () => {
    // 竖屏场景:相机 cameraOrientation=90,检测帧 640×480(传感器横向),
    // 显示 Surface 480×640(旋转后同比例,无 contain 偏移)
    const frame: FrameSize = { width: 640, height: 480 };
    const topLeft: Rect = { left: 0, top: 0, width: 160, height: 240 };

    it('rotation=90 + 同比例竖屏 Surface:框落在显示区右上(人物在传感器顶部→画面右侧)', 0, () => {
      // 旋转后 (240,0,240,160)@480×640;nx=0.5, ny=0, nw=0.5, nh=0.25
      const r = mapBoxToSurface(topLeft, frame, { width: 480, height: 640 }, 90, false);
      expect(r === null).assertFalse();
      const rect = r as any;
      expect(rect.x).assertEqual(240);
      expect(rect.y).assertEqual(0);
      expect(rect.w).assertEqual(240);
      expect(rect.h).assertEqual(160);
    });

    it('rotation=90 + 前摄镜像:框回到显示区左上', 0, () => {
      // 旋转+镜像后 (0,0,240,160)@480×640
      const r = mapBoxToSurface(topLeft, frame, { width: 480, height: 640 }, 90, true);
      expect(r === null).assertFalse();
      const rect = r as any;
      expect(rect.x).assertEqual(0);
      expect(rect.y).assertEqual(0);
      expect(rect.w).assertEqual(240);
      expect(rect.h).assertEqual(160);
    });

    it('rotation=90 + 竖屏 1080×1920 Surface:contain 上下留黑后再映射', 0, () => {
      // 旋转后帧 480×640(videoAspect=0.75) > surfaceAspect 1080/1920=0.5625
      // → dispW=1080, dispH=1440, offsetY=(1920-1440)/2=240
      // nx=240/480=0.5, ny=0, nw=0.5, nh=160/640=0.25
      const r = mapBoxToSurface(topLeft, frame, { width: 1080, height: 1920 }, 90, false);
      expect(r === null).assertFalse();
      const rect = r as any;
      expect(rect.x).assertEqual(540);    // 0 + 0.5*1080
      expect(rect.y).assertEqual(240);    // 240 + 0*1440
      expect(rect.w).assertEqual(540);    // 0.5*1080
      expect(rect.h).assertEqual(360);    // 0.25*1440
    });

    it('rotation=180 + 横屏 Surface(全屏场景 cameraOrientation=270)', 0, () => {
      // 旋转后 (480,240,160,240)@640×480,与 Surface 640×480 同比例
      const r = mapBoxToSurface(topLeft, frame, { width: 640, height: 480 }, 180, false);
      expect(r === null).assertFalse();
      const rect = r as any;
      expect(rect.x).assertEqual(480);
      expect(rect.y).assertEqual(240);
      expect(rect.w).assertEqual(160);
      expect(rect.h).assertEqual(240);
    });

    it('不传旋转/镜像参数时行为与旧版一致(默认 0/false)', 0, () => {
      const r = mapBoxToSurface(topLeft, frame, { width: 640, height: 480 });
      expect(r === null).assertFalse();
      const rect = r as any;
      expect(rect.x).assertEqual(0);
      expect(rect.y).assertEqual(0);
      expect(rect.w).assertEqual(160);
      expect(rect.h).assertEqual(240);
    });
  });
}
