import { describe, it, expect } from '@ohos/hypium';
import personFilterTest from './PersonFilter.test';

export default function testsuite(): void {
  describe('cams person detection', () => {
    personFilterTest();
  });
}
