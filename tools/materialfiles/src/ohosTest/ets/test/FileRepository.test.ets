import { describe, expect, it } from '@ohos/hypium';
import { FormatUtils } from '../../../main/ets/service/FormatUtils';

export default function fileRepositoryTest(): void {
  describe('FormatUtils', () => {
    it('formatsBytes', 0, () => {
      expect(FormatUtils.size(1024)).assertEqual('1.0 KB');
      expect(FormatUtils.size(1048576)).assertEqual('1.0 MB');
    });
  });
}
