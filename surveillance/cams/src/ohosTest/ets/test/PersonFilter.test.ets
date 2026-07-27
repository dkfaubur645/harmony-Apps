import { describe, it, expect } from '@ohos/hypium';
import { filterPersons, PERSON_LABEL_IDS, MIN_CONFIDENCE, MIN_BOX_AREA_RATIO } from '../../../main/ets/utils/PersonDetector';

export default function personFilterTest(): void {
  describe('filterPersons', () => {
    const FW = 640, FH = 480;

    it('过滤掉低于置信度阈值的', 0, () => {
      const objs = makeRawObjects([
        { labels: [13], score: 0.49, left: 0, top: 0, width: 100, height: 200 },  // 被滤
        { labels: [13], score: 0.50, left: 0, top: 0, width: 100, height: 200 },  // 保留
      ]);
      const r = filterPersons(objs, FW, FH);
      expect(r.length).assertEqual(1);
      expect(r[0].confidence).assertEqual(0.50);
    });

    it('过滤掉面积比过小的', 0, () => {
      // 0.2% of 640*480 = 614.4 px²;10x10=100 被滤,30x30=900 保留
      const objs = makeRawObjects([
        { labels: [13], score: 0.9, left: 0, top: 0, width: 10, height: 10 },   // 被滤
        { labels: [13], score: 0.9, left: 0, top: 0, width: 30, height: 30 },   // 保留
      ]);
      const r = filterPersons(objs, FW, FH);
      expect(r.length).assertEqual(1);
      expect(r[0].bounds.width).assertEqual(30);
    });

    it('只保留标签在 PERSON_LABEL_IDS 的对象', 0, () => {
      const objs = makeRawObjects([
        { labels: [99], score: 0.9, left: 0, top: 0, width: 100, height: 200 },  // 非人,滤
        { labels: [5],  score: 0.9, left: 0, top: 0, width: 100, height: 200 },  // 人,保留
        { labels: [8, 7], score: 0.9, left: 0, top: 0, width: 100, height: 200 },// 含人,保留
      ]);
      const r = filterPersons(objs, FW, FH);
      expect(r.length).assertEqual(2);
    });

    it('收集所有命中,不只第一个', 0, () => {
      const objs = makeRawObjects([
        { labels: [13], score: 0.7, left: 10, top: 10, width: 80, height: 160 },
        { labels: [13], score: 0.8, left: 200, top: 10, width: 80, height: 160 },
        { labels: [13], score: 0.9, left: 400, top: 10, width: 80, height: 160 },
      ]);
      const r = filterPersons(objs, FW, FH);
      expect(r.length).assertEqual(3);
    });

    it('空输入返回空数组', 0, () => {
      expect(filterPersons([], FW, FH).length).assertEqual(0);
    });

    it('常量值符合 spec', 0, () => {
      expect(MIN_CONFIDENCE).assertEqual(0.5);
      expect(MIN_BOX_AREA_RATIO).assertEqual(0.002);
      expect(PERSON_LABEL_IDS.has(13)).assertTrue();
      expect(PERSON_LABEL_IDS.has(8)).assertTrue();
      expect(PERSON_LABEL_IDS.has(5)).assertTrue();
      expect(PERSON_LABEL_IDS.has(99)).assertFalse();
    });
  });
}

// 构造模拟 detector 输出。visionBase.Object 的最小形态——只用过滤需要的字段。
interface RawObj {
  labels: number[];
  score: number;
  left: number; top: number; width: number; height: number;
}
function makeRawObjects(arr: RawObj[]): any[] {
  return arr.map(o => ({
    labels: o.labels,
    score: o.score,
    boundingBox: { left: o.left, top: o.top, width: o.width, height: o.height },
  }));
}
