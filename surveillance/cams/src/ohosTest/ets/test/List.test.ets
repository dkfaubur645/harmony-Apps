import { describe, it, expect } from '@ohos/hypium';

export default function testsuite(): void {
  describe('cams placeholder', () => {
    it('assert: 1+1=2', 0, () => {
      expect(1 + 1).assertEqual(2);
    });
  });
}
