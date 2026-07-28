import { describe, it, expect } from '@ohos/hypium';
import { filterPersons, PERSON_LABEL_IDS, MIN_CONFIDENCE, MIN_BOX_AREA_RATIO, NMS_IOU_THRESHOLD } from '../../../main/ets/utils/PersonDetector';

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
      expect(NMS_IOU_THRESHOLD).assertEqual(0.45);
    });

    // ---- 重叠框去重(NMS):同一物理人被 detector 输出多个高度重叠候选框时,
    //      必须合并为一个,否则会出现"一个人两个红框 + 文字显示 2 人"的 bug。----
    it('高重叠框(同物理人)合并为单个最高分框', 0, () => {
      // 同一个人,两个框 IoU > NMS_IOU_THRESHOLD(0.45),应合并
      const objs = makeRawObjects([
        { labels: [13], score: 0.7, left: 100, top: 100, width: 80, height: 160 },
        { labels: [8],  score: 0.9, left: 110, top: 105, width: 80, height: 160 },  // 高度重叠,分数更高
      ]);
      const r = filterPersons(objs, FW, FH);
      expect(r.length).assertEqual(1);
      // 保留最高分 0.9 的那个
      expect(r[0].confidence).assertEqual(0.9);
    });

    it('低重叠框(两个不同人)各自保留', 0, () => {
      const objs = makeRawObjects([
        { labels: [13], score: 0.7, left: 10,  top: 10, width: 80, height: 160 },
        { labels: [13], score: 0.8, left: 400, top: 10, width: 80, height: 160 },  // 几乎不重叠
      ]);
      const r = filterPersons(objs, FW, FH);
      expect(r.length).assertEqual(2);
    });

    it('链式重叠仍合并为单个最高分', 0, () => {
      // A-B 高重叠,B-C 高重叠,但 A-C 较远;实际场景中可能都属同一人抖动,
      // 经 NMS 应收敛为 1 个最高分框(贪心 NMS 会保留最高分 B,C 与 B 高重叠被删,
      // A 与 B 高重叠被删 → 1)。
      const objs = makeRawObjects([
        { labels: [13], score: 0.6, left: 100, top: 100, width: 80, height: 160 },
        { labels: [13], score: 0.9, left: 110, top: 105, width: 80, height: 160 },
        { labels: [13], score: 0.7, left: 120, top: 108, width: 80, height: 160 },
      ]);
      const r = filterPersons(objs, FW, FH);
      expect(r.length).assertEqual(1);
      expect(r[0].confidence).assertEqual(0.9);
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
