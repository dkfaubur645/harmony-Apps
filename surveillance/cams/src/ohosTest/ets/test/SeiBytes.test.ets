import { describe, it, expect } from '@ohos/hypium';
import { normalizeBox, buildSeiPayload, SEI_UUID_BYTES } from '../../../main/ets/utils/PersonDetector';
import { util } from '@kit.ArkTS';

export default function seiBytesTest(): void {
  describe('normalizeBox', () => {
    it('把检测帧坐标归一化到 0..1', 0, () => {
      const n = normalizeBox(
        { left: 320, top: 240, width: 160, height: 120 },
        { width: 640, height: 480 }
      );
      expect(n[0]).assertEqual(0.5);     // left/640
      expect(n[1]).assertEqual(0.5);     // top/480
      expect(n[2]).assertEqual(0.25);    // width/640
      expect(n[3]).assertEqual(0.25);    // height/480
    });
  });

  describe('buildSeiPayload', () => {
    it('生成合法 user_data_unregistered SEI NALU', 0, () => {
      const snapshot = {
        eventType: 'enter' as const,
        persons: [
          { bounds: { left: 0, top: 0, width: 320, height: 480 }, confidence: 0.9 },
        ],
        bestConfidence: 0.9,
        timestamp: 1719500000123,
        frameSize: { width: 640, height: 480 },
      };
      const nal = buildSeiPayload(snapshot);

      // Annex-B start code
      expect(nal[0]).assertEqual(0);
      expect(nal[1]).assertEqual(0);
      expect(nal[2]).assertEqual(0);
      expect(nal[3]).assertEqual(1);
      // nal_unit_type = 6 (SEI),取首字节低 5 位
      expect(nal[4] & 0x1F).assertEqual(6);
      // payloadType = 5 (user_data_unregistered)
      expect(nal[5]).assertEqual(5);
      // 末字节 rbsp_trailing_bits = 0x80
      expect(nal[nal.length - 1]).assertEqual(0x80);

      // UUID 正确写入(payloadSize 字节之后)
      const uuidStart = 7;  // 4(start)+1(nal_hdr)+1(pt)+1(size)+0
      for (let i = 0; i < 16; i++) {
        expect(nal[uuidStart + i]).assertEqual(SEI_UUID_BYTES[i]);
      }

      // 解析 userData JSON
      const userDataStart = uuidStart + 16;
      const userDataEnd = nal.length - 1;  // 去掉 0x80
      const jsonBytes = nal.subarray(userDataStart, userDataEnd);
      const decoder = util.TextDecoder.create('utf-8');   // ★ verified API
      const json = decoder.decodeToString(jsonBytes);     // ★ verified API
      const obj = JSON.parse(json);
      expect(obj.v).assertEqual(1);
      expect(obj.ev).assertEqual('enter');
      expect(obj.n).assertEqual(1);
      expect(obj.best).assertEqual(0.9);
      expect(obj.box[0][0]).assertEqual(0);       // 0/640
      expect(obj.box[0][1]).assertEqual(0);       // 0/480
      expect(obj.box[0][2]).assertEqual(0.5);     // 320/640
      expect(obj.box[0][3]).assertEqual(1);       // 480/480
    });
  });
}
