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

    it('frameSize 为 0 时返回全 0(除零保护)', 0, () => {
      const n = normalizeBox(
        { left: 100, top: 100, width: 50, height: 50 },
        { width: 0, height: 0 }
      );
      expect(n[0]).assertEqual(0);
      expect(n[1]).assertEqual(0);
      expect(n[2]).assertEqual(0);
      expect(n[3]).assertEqual(0);
    });

    it('frameSize 宽为 0 时也返回全 0', 0, () => {
      const n = normalizeBox(
        { left: 100, top: 100, width: 50, height: 50 },
        { width: 0, height: 480 }
      );
      expect(n[0]).assertEqual(0);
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

      // 原始 NALU(无 Annex-B 起始码):第一字节即 nal_unit_type=6 的头字节 0x06
      expect(nal[0] & 0x1F).assertEqual(6);
      // payloadType = 5 (user_data_unregistered)
      expect(nal[1]).assertEqual(5);
      // 末字节 rbsp_trailing_bits = 0x80
      expect(nal[nal.length - 1]).assertEqual(0x80);

      // UUID 正确写入(payloadSize 字节之后)
      const uuidStart = 3;  // 1(nal_hdr)+1(pt)+1(size)+0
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
      expect(obj.v).assertEqual(2);
      expect(obj.ev).assertEqual('enter');
      expect(obj.n).assertEqual(1);
      expect(obj.best).assertEqual(0.9);
      expect(obj.box[0][0]).assertEqual(0);       // 0/640
      expect(obj.box[0][1]).assertEqual(0);       // 0/480
      expect(obj.box[0][2]).assertEqual(0.5);     // 320/640
      expect(obj.box[0][3]).assertEqual(1);       // 480/480
      // v2 坐标系元数据:未注入时缺省 0(与 v1 语义兼容)
      expect(obj.rot).assertEqual(0);
      expect(obj.mir).assertEqual(0);
    });

    it('v2:注入 rotation/mirrored 后 SEI 携带坐标系元数据', 0, () => {
      const snapshot = {
        eventType: 'update' as const,
        persons: [
          { bounds: { left: 0, top: 0, width: 320, height: 480 }, confidence: 0.8 },
        ],
        bestConfidence: 0.8,
        timestamp: 1719500000124,
        frameSize: { width: 640, height: 480 },
        rotation: 90,
        mirrored: true,
      };
      const nal = buildSeiPayload(snapshot);
      const decoder = util.TextDecoder.create('utf-8');
      const obj = JSON.parse(decoder.decodeToString(nal.subarray(3 + 16, nal.length - 1)));
      expect(obj.v).assertEqual(2);
      expect(obj.rot).assertEqual(90);    // cameraOrientation=90(传感器→竖屏顺时针旋转)
      expect(obj.mir).assertEqual(1);     // 前摄镜像标记
      expect(obj.box[0][0]).assertEqual(0);
    });

    it('小 payload(<255)使用单字节 size,与历史编码兼容', 0, () => {
      // 单人小框,JSON+UUID 远小于 255
      const snapshot = {
        eventType: 'enter' as const,
        persons: [{ bounds: { left: 10, top: 10, width: 20, height: 30 }, confidence: 0.6 }],
        bestConfidence: 0.6,
        timestamp: 1000,
        frameSize: { width: 640, height: 480 },
      };
      const nal = buildSeiPayload(snapshot);
      // nal_hdr(0x06) + pt(0x05) + size(单字节) + uuid(16) + userData + 0x80
      // size 字节位置 = nal[2],应 < 255 且 ≠ 0xFF
      expect(nal[2]).assertEqual(16 + userDataLen(snapshot));   // 16(UUID)+userData 长度
      expect(nal[2] < 255).assertTrue();
    });

    it('大 payload(>254)使用 ff_data 多字节 size 编码', 0, () => {
      // 构造使 JSON > 254B 的多人快照(payloadSize = 16 + userData > 254)
      const manyPersons = [];
      for (let i = 0; i < 40; i++) {
        manyPersons.push({
          bounds: { left: 100 + i * 10, top: 200 + i, width: 80, height: 160 },
          confidence: 0.7 + (i % 3) * 0.05,
        });
      }
      const snapshot = {
        eventType: 'enter' as const,
        persons: manyPersons,
        bestConfidence: 0.8,
        timestamp: 1719500000123,
        frameSize: { width: 1920, height: 1080 },
      };
      const nal = buildSeiPayload(snapshot);

      // 头部不变
      expect(nal[0] & 0x1F).assertEqual(6);
      expect(nal[1]).assertEqual(5);
      expect(nal[nal.length - 1]).assertEqual(0x80);

      // 动态解析 size 字节(ff_data):连续 0xFF 前缀 + 余数
      const userDataLen2 = userDataLen(snapshot);
      const payloadSize = 16 + userDataLen2;
      expect(payloadSize > 254).assertTrue();   // 前提:确实是大 payload

      let off = 2;   // 跳过 nal_hdr + pt
      let decoded = 0;
      while (nal[off] === 0xFF) {
        decoded += 255;
        off++;
      }
      decoded += nal[off];
      off++;   // 越过余数字节
      expect(decoded).assertEqual(payloadSize);

      // off 现在指向 UUID 起点
      for (let i = 0; i < 16; i++) {
        expect(nal[off + i]).assertEqual(SEI_UUID_BYTES[i]);
      }

      // userData 可被正确解码
      const jsonStart = off + 16;
      const jsonEnd = nal.length - 1;   // 去掉 0x80
      const decoder = util.TextDecoder.create('utf-8');
      const json = decoder.decodeToString(nal.subarray(jsonStart, jsonEnd));
      const obj = JSON.parse(json);
      expect(obj.n).assertEqual(40);
      expect(obj.box.length).assertEqual(40);
    });
  });
}

/** 计算快照经 JSON.stringify + encode 后的 userData 字节长度(与 buildSeiPayload v2 结构一致)。 */
function userDataLen(snapshot: any): number {
  const box = snapshot.persons.map((p: any): number[] => {
    const n = normalizeBox(p.bounds, snapshot.frameSize);
    return [n[0], n[1], n[2], n[3]];
  });
  const payload = {
    v: 2, t: snapshot.timestamp, ev: snapshot.eventType,
    n: snapshot.persons.length, best: snapshot.bestConfidence, box,
    rot: snapshot.rotation ?? 0, mir: snapshot.mirrored ? 1 : 0,
  };
  return new util.TextEncoder().encodeInto(JSON.stringify(payload)).length;
}

