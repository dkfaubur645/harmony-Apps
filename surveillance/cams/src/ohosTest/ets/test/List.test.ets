import { describe, it, expect } from '@ohos/hypium';
import personFilterTest from './PersonFilter.test';
import stateMachineTest from './StateMachine.test';
import seiBytesTest from './SeiBytes.test';
import boxMappingTest from './BoxMapping.test';

export default function testsuite(): void {
  describe('cams person detection', () => {
    personFilterTest();
    stateMachineTest();
    seiBytesTest();
    boxMappingTest();
  });
}
