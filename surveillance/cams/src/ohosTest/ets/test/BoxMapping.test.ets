import { describe, it, expect } from '@ohos/hypium';
import { mapBoxToSurface } from '../../../main/ets/utils/BoxMapping';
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
}
