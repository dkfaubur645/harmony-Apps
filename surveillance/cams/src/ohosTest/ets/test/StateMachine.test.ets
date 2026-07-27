import { describe, it, expect } from '@ohos/hypium';
import { decideTransition } from '../../../main/ets/utils/PersonDetector';

export default function stateMachineTest(): void {
  const LEAVE_COOLDOWN = 3000;

  describe('decideTransition', () => {
    it('无人→有人:emit enter', 0, () => {
      const r = decideTransition({ active: false, lastSeenAt: 0 }, makePersons(1), 10000, LEAVE_COOLDOWN);
      expect(r.eventType).assertEqual('enter');
      expect(r.newActive).assertTrue();
      expect(r.newLastSeenAt).assertEqual(10000);
    });

    it('有人→有人:emit update(持续刷新)', 0, () => {
      const r = decideTransition({ active: true, lastSeenAt: 5000 }, makePersons(2), 10000, LEAVE_COOLDOWN);
      expect(r.eventType).assertEqual('update');
      expect(r.newActive).assertTrue();
      expect(r.newLastSeenAt).assertEqual(10000);  // 持续刷新
    });

    it('有人→空但未过冷却:保持 active,无事件', 0, () => {
      // lastSeenAt=8000, now=10000, 差 2000 < 3000 → 还在冷却
      const r = decideTransition({ active: true, lastSeenAt: 8000 }, [], 10000, LEAVE_COOLDOWN);
      expect(r.eventType).assertNull();
      expect(r.newActive).assertTrue();      // 不变
      expect(r.newLastSeenAt).assertEqual(8000);  // 不刷新
    });

    it('有人→空且过冷却:emit leave', 0, () => {
      // lastSeenAt=6000, now=10000, 差 4000 ≥ 3000 → 判离开
      const r = decideTransition({ active: true, lastSeenAt: 6000 }, [], 10000, LEAVE_COOLDOWN);
      expect(r.eventType).assertEqual('leave');
      expect(r.newActive).assertFalse();
    });

    it('无人→空:无事件', 0, () => {
      const r = decideTransition({ active: false, lastSeenAt: 0 }, [], 10000, LEAVE_COOLDOWN);
      expect(r.eventType).assertNull();
      expect(r.newActive).assertFalse();
    });

    it('冷却边界:差值恰等于冷却 → 判离开', 0, () => {
      const r = decideTransition({ active: true, lastSeenAt: 7000 }, [], 10000, LEAVE_COOLDOWN);
      expect(r.eventType).assertEqual('leave');
    });
  });
}

function makePersons(n: number) {
  const arr = [];
  for (let i = 0; i < n; i++) {
    arr.push({ bounds: { left: i, top: 0, width: 100, height: 200 }, confidence: 0.8 });
  }
  return arr;
}
