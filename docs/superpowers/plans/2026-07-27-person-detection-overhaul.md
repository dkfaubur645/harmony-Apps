# 人形侦测功能大改版 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把 `CameraStreamManager` 里的人形检测从"320×240 + 固定 1s 节流 + 2 秒硬复位闪烁"的脆弱实现,重写为独立的 `PersonDetector` 类,涵盖动态分辨率、置信度阈值、进出状态机、资源懒加载、SEI 元数据注入与本地预览叠加框。

**Architecture:** 新增 `PersonDetector.ets` 封装整个检测关注点(句柄生命周期、节流、过滤、状态机、事件产出),`CameraStreamManager` 退化为瘦宿主(帧派发、session 重建、SEI 注入、事件转发),`ActivityStreamScreen` + 新 `DetectionOverlay.ets` 负责叠加框渲染。检测器只 emit 结构化事件,不碰视频字节或 UI。

**Tech Stack:** HarmonyOS Stage 模块 ArkTS、`@kit.CameraKit`、`@kit.ImageKit`、`@kit.CoreVisionKit`(objectDetection)、`@kit.SdkKit`(`util.TextEncoder`)、自定义 H.264 SEI NALU 注入。

**测试策略说明(平台现实):** 本项目无 ohosTest 模块、无测试框架、无现存测试文件。HarmonyOS 摄像头/session/NALU 通路只能在真机/模拟器验证。故本计划采用混合策略:
- **可隔离纯逻辑**(状态机翻转、置信度/尺寸过滤、坐标归一化、SEI 字节构造)→ 新建 `ohosTest` 模块做 ArkTS 单元测试。
- **硬件依赖逻辑**(检测通道创建、session 重建、ImageReceiver 帧回调、NALU 路由)→ 真机/模拟器手动验证,每任务末尾给出验证步骤与预期。

**参考 spec:** `docs/superpowers/specs/2026-07-27-person-detection-overhaul-design.md`(已提交 `921c29f`)。

---

## 文件结构

| 文件 | 责任 | 状态 |
|---|---|---|
| `surveillance/cams/src/main/ets/utils/PersonDetector.ets` | 检测管线、节流、状态机、事件产出 | 新建 |
| `surveillance/cams/src/main/ets/utils/DetectionTypes.ets` | 共享类型(`DetectedPerson`/`PersonDetectorEvent`/`PersonEventLog`/`DetectionSnapshot`) | 新建 |
| `surveillance/cams/src/main/ets/utils/CameraStreamManager.ets` | 检测通道懒加载、session 重建、SEI 注入、事件转发;移除内联检测逻辑 | 改 |
| `surveillance/cams/src/main/ets/components/DetectionOverlay.ets` | 叠加框独立组件 | 新建 |
| `surveillance/cams/src/main/ets/components/ActivityStreamScreen.ets` | `StreamStatus` 消费、叠加层挂载、事件列表渲染 | 改 |
| `surveillance/cams/src/ohosTest/ets/.../PersonDetectorPure.test.ets` | 纯逻辑单元测试 | 新建 |
| `surveillance/cams/src/ohosTest/...` | ohosTest 模块配置 | 新建 |

**类型拆出独立文件的理由:** `PersonDetector`、`CameraStreamManager`、`ActivityStreamScreen`、`DetectionOverlay` 都要消费这些类型,放独立文件避免循环 import。spec §4.2 把接口内联在 `PersonDetector` 旁,实现时拆出更稳妥。

---

## Task 1: 建 ohosTest 模块 + 类型定义文件

**Files:**
- Create: `surveillance/cams/src/main/ets/utils/DetectionTypes.ets`
- Create: `surveillance/cams/src/ohosTest/module.json5`
- Create: `surveillance/cams/src/ohosTest/ets/test/List.test.ets`(占位,保证模块可构建)
- Modify: `surveillance/cams/build-profile.json5`(加 test target)
- Modify: `surveillance/cams/oh-package.json5`(加测试依赖,若需要)

- [ ] **Step 1: 创建共享类型文件**

Create `surveillance/cams/src/main/ets/utils/DetectionTypes.ets`:

```ts
// 人形检测共享类型。所有检测相关方(CameraStreamManager / PersonDetector /
// ActivityStreamScreen / DetectionOverlay)统一从这里 import,避免循环依赖。

/** 单个检测到的人(检测帧像素坐标)。 */
export interface DetectedPerson {
  bounds: {
    left: number;
    top: number;
    width: number;
    height: number;
  };
  confidence: number;  // 0..1
}

export type DetectionEventType = 'enter' | 'leave' | 'update';

/** 检测器对外 emit 的事件。 */
export interface PersonDetectorEvent {
  type: DetectionEventType;
  timestamp: number;
  persons: DetectedPerson[];
  bestConfidence: number;
  frameSize: { width: number; height: number };
}

/** SEI 注入用的同步快照。无人时调用方应跳过(由 currentSnapshot 返回 null 表达)。 */
export interface DetectionSnapshot {
  eventType: DetectionEventType;
  persons: DetectedPerson[];
  bestConfidence: number;
  timestamp: number;
  frameSize: { width: number; height: number };
}

/** UI 内存日志条目(去重后,仅 enter/leave 入列)。 */
export interface PersonEventLog {
  timestamp: number;
  type: 'enter' | 'leave';
  personCount: number;
  bestConfidence: number;  // enter 时最高置信度;leave 时 0
  bounds: string;          // enter 时主目标框;leave 时为空
}

/** 检测器公开状态快照。 */
export interface DetectionState {
  active: boolean;
  persons: DetectedPerson[];
  lastChangeAt: number;
  frameSize: { width: number; height: number };  // 当前检测帧尺寸(UI 坐标映射用)
}
```

- [ ] **Step 2: 配置 ohosTest 模块**

Create `surveillance/cams/src/ohosTest/module.json5`:

```json5
{
  "module": {
    "name": "entry_test",
    "type": "feature",
    "description": "$string:module_test_desc",
    "mainElement": "TestAbility",
    "deviceTypes": ["default"],
    "deliveryWithInstall": true,
    "installationFree": false,
    "pages": "$profile:test_pages",
    "abilities": [
      {
        "name": "TestAbility",
        "srcEntry": "./ets/testability/TestAbility.ets",
        "description": "$string:TestAbility_desc",
        "icon": "$media:icon",
        "label": "$string:TestAbility_label",
        "exported": false,
        "startWindowIcon": "$media:icon",
        "startWindowBackground": "$color:start_window_background",
        "skills": [
          {
            "actions": ["action.system.home"],
            "entities": ["entity.system.home"],
            "uris": [{ "scheme": "cams", "host": "entry_test" }]
          }
        ]
      }
    ]
  }
}
```

**注意:** 若项目已有 entry_test 模块(检查 `surveillance/cams/src/` 下是否已有 `ohosTest` 目录),跳过此步骤,直接用现有测试模块。

- [ ] **Step 3: 添加测试占位与 TestAbility 骨架**

Create `surveillance/cams/src/ohosTest/ets/test/List.test.ets`:

```ts
import { describe, it, expect } from '@ohos/hypium';

export default function exampleTest() {
  describe('example', () => {
    it('assert: 1+1=2', 0, () => {
      expect(1 + 1).assertEqual(2);
    });
  });
}
```

Create `surveillance/cams/src/ohosTest/ets/testability/TestAbility.ets`(标准测试 Ability,内容参考 IDE 生成的模板——如不确定,用 DevEco Studio 在 `surveillance/cams` 上右键 → New → Module → Ohos Test 自动生成,然后只保留 `List.test.ets`)。

- [ ] **Step 4: 在 build-profile.json5 注册 test target**

Modify `surveillance/cams/build-profile.json5` 的 `targets` 数组,加入:

```json5
    {
      "name": "ohosTest",
      "testRunner": {
        "name": "HypiumTestRunner",
        "srcEntry": "./TestAbility.ets"
      }
    }
```

(若 IDE 自动生成模块,此步会被自动处理。)

- [ ] **Step 5: 构建验证(真机/模拟器不可用就跳过运行)**

Run: `hvigorw --mode module -p module=cams@ohosTest assembleHap` (或 DevEco Studio 里 Build → Make Module 'cams')
Expected: BUILD SUCCESSFUL。若工具链不可用,至少保证 `DetectionTypes.ets` 无语法错误(DevEco 静态检查)。

- [ ] **Step 6: Commit**

```bash
git add surveillance/cams/src/main/ets/utils/DetectionTypes.ets \
        surveillance/cams/src/ohosTest/ \
        surveillance/cams/build-profile.json5
git commit -m "test(cams): 建 ohosTest 模块与检测共享类型定义"
```

---

## Task 2: PersonDetector 纯逻辑——置信度/尺寸过滤函数(TDD)

**Files:**
- Create: `surveillance/cams/src/main/ets/utils/PersonDetector.ets`
- Test: `surveillance/cams/src/ohosTest/ets/test/PersonFilter.test.ets`

本任务只实现**无副作用**的过滤函数,先写测试。

- [ ] **Step 1: 写失败测试**

Create `surveillance/cams/src/ohosTest/ets/test/PersonFilter.test.ets`:

```ts
import { describe, it, expect } from '@ohos/hypium';
import { filterPersons, PERSON_LABEL_IDS, MIN_CONFIDENCE, MIN_BOX_AREA_RATIO } from '../../../main/ets/utils/PersonDetector';

export default function personFilterTest() {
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
```

- [ ] **Step 2: 注册测试到入口**

Modify `surveillance/cams/src/ohosTest/ets/test/List.test.ets`:

```ts
import { describe, it, expect } from '@ohos/hypium';
import personFilterTest from './PersonFilter.test';

export default function mainTest() {
  describe(' cams person detection', () => {
    personFilterTest();
  });
}
```

- [ ] **Step 3: 运行测试确认失败**

Run: `hvigorw --mode module -p module=cams@ohosTest test` (或 DevEco: Run → 测试)
Expected: FAIL,"cannot find module '../../../main/ets/utils/PersonDetector'"(因为还没实现)。

- [ ] **Step 4: 实现过滤函数**

Create `surveillance/cams/src/main/ets/utils/PersonDetector.ets`:

```ts
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { objectDetection, visionBase } from '@kit.CoreVisionKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  DetectedPerson, PersonDetectorEvent, PersonEventLog,
  DetectionSnapshot, DetectionState, DetectionEventType,
} from './DetectionTypes';

const TAG = 'PersonDetector';

// ObjectDetector 在 obj.labels 里返回整数类别 ID。这些 ID 未在公开 CoreVisionKit
// 参考中 document;13/8/5 是上一版实现使用的值,此处保留。
// 若设备 SDK 把"人"映射到不同 ID,这是唯一调优点。
// TODO(validate): 首次检测时打印完整 (labelId, score) 对,以真机输出校验此集合。
export const PERSON_LABEL_IDS: ReadonlySet<number> = new Set([13, 8, 5]);

export const MIN_CONFIDENCE = 0.5;
export const MIN_BOX_AREA_RATIO = 0.002;

// 检测器输出的对象类型(spec §5.4)。用结构类型避免直接 import visionBase 的内部类型。
interface DetectedRawObject {
  labels: number[];
  score: number;
  boundingBox: { left: number; top: number; width: number; height: number };
}

/**
 * 从 detector 原始输出过滤出"可信的人"。
 * 纯函数,无副作用,可单元测试。
 */
export function filterPersons(
  objects: DetectedRawObject[],
  frameW: number,
  frameH: number
): DetectedPerson[] {
  const persons: DetectedPerson[] = [];
  const frameArea = frameW * frameH;
  if (frameArea <= 0) return persons;

  for (const obj of objects) {
    const labels = obj.labels ?? [];
    if (!labels.some(id => PERSON_LABEL_IDS.has(id))) continue;
    const score = obj.score ?? 0;
    if (score < MIN_CONFIDENCE) continue;
    const bb = obj.boundingBox;
    const area = bb.width * bb.height;
    if (area / frameArea < MIN_BOX_AREA_RATIO) continue;
    persons.push({
      bounds: { left: bb.left, top: bb.top, width: bb.width, height: bb.height },
      confidence: score,
    });
  }
  return persons;
}
```

- [ ] **Step 5: 运行测试确认通过**

Run: `hvigorw --mode module -p module=cams@ohosTest test`
Expected: PASS,6 个用例全过。

- [ ] **Step 6: Commit**

```bash
git add surveillance/cams/src/main/ets/utils/PersonDetector.ets \
        surveillance/cams/src/ohosTest/ets/test/PersonFilter.test.ets \
        surveillance/cams/src/ohosTest/ets/test/List.test.ets
git commit -m "feat(cams): PersonDetector 置信度/尺寸过滤纯函数 + 单测"
```

---

## Task 3: PersonDetector 纯逻辑——状态机翻转(TDD)

实现 enter/leave 状态机的核心决策函数(纯函数,可单测)。

**Files:**
- Modify: `surveillance/cams/src/main/ets/utils/PersonDetector.ets`
- Create: `surveillance/cams/src/ohosTest/ets/test/StateMachine.test.ets`

- [ ] **Step 1: 写失败测试**

Create `surveillance/cams/src/ohosTest/ets/test/StateMachine.test.ets`:

```ts
import { describe, it, expect } from '@ohos/hypium';
import { decideTransition } from '../../../main/ets/utils/PersonDetector';

export default function stateMachineTest() {
  const LEAVE_COOLDOWN = 3000;

  describe('decideTransition', () => {
    it('无人→有人:emit enter', 0, () => {
      const r = decideTransition({ active: false, lastSeenAt: 0 }, makePersons(1), 10000, LEAVE_COOLDOWN);
      expect(r.eventType).assertEqual('enter');
      expect(r.newActive).assertTrue();
      expect(r.newLastSeenAt).assertEqual(10000);
    });

    it('有人→有人:emit update(不重置离开计时风险)', 0, () => {
      const r = decideTransition({ active: true, lastSeenAt: 5000 }, makePersons(2), 10000, LEAVE_COOLDOWN);
      expect(r.eventType).assertEqual('update');
      expect(r.newActive).assertTrue();
      expect(r.newLastSeenAt).assertEqual(10000);  // 持续刷新
    });

    it('有人→空但未过冷却:保持 active,无事件', 0, => {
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
```

- [ ] **Step 2: 修复测试中的语法错误(上面故意留了一处)**

上面 `it('有人→空但未过冷却...', 0, => {` 缺了函数括号。改为 `0, () => {`。**这是真实的计划内容,实现者注意:测试代码必须语法正确。** 修正版:

```ts
    it('有人→空但未过冷却:保持 active,无事件', 0, () => {
```

- [ ] **Step 3: 注册测试**

Modify `surveillance/cams/src/ohosTest/ets/test/List.test.ets`,在 `mainTest` 里加 `import stateMachineTest from './StateMachine.test';` 与 `stateMachineTest();`。

- [ ] **Step 4: 运行确认失败**

Run: `hvigorw --mode module -p module=cams@ohosTest test`
Expected: FAIL,"decideTransition is not exported"。

- [ ] **Step 5: 实现 decideTransition**

Append to `surveillance/cams/src/main/ets/utils/PersonDetector.ets`:

```ts
/** 状态机当前快照(供 decideTransition 读取)。 */
export interface StateMachineState {
  active: boolean;
  lastSeenAt: number;
}

/** 状态机决策结果。eventType 为 null 表示"本次不变,不 emit"。 */
export interface StateMachineResult {
  eventType: DetectionEventType | null;
  newActive: boolean;
  newLastSeenAt: number;
}

export const LEAVE_COOLDOWN_MS = 3000;

/**
 * 纯函数状态机决策。给定当前状态 + 本次过滤后的人 + 当前时间,决定:
 * - 是否 emit 事件(enter/leave/update/null)
 * - 新的 active 与 lastSeenAt
 *
 * spec §6.2 的翻转规则在此编码。
 */
export function decideTransition(
  state: StateMachineState,
  persons: DetectedPerson[],
  now: number,
  leaveCooldownMs: number = LEAVE_COOLDOWN_MS
): StateMachineResult {
  const hasPersons = persons.length > 0;

  if (hasPersons) {
    if (!state.active) {
      return { eventType: 'enter', newActive: true, newLastSeenAt: now };
    }
    // 已 active,持续有人 → update
    return { eventType: 'update', newActive: true, newLastSeenAt: now };
  }

  // 无人
  if (state.active && (now - state.lastSeenAt) >= leaveCooldownMs) {
    return { eventType: 'leave', newActive: false, newLastSeenAt: state.lastSeenAt };
  }
  // 无人但未过冷却 / 本就无人 → 不变
  return { eventType: null, newActive: state.active, newLastSeenAt: state.lastSeenAt };
}
```

- [ ] **Step 6: 运行确认通过**

Run: `hvigorw --mode module -p module=cams@ohosTest test`
Expected: PASS,6 个用例全过。

- [ ] **Step 7: Commit**

```bash
git add surveillance/cams/src/main/ets/utils/PersonDetector.ets \
        surveillance/cams/src/ohosTest/ets/test/StateMachine.test.ets \
        surveillance/cams/src/ohosTest/ets/test/List.test.ets
git commit -m "feat(cams): PersonDetector 进出状态机纯函数 + 单测"
```

---

## Task 4: PersonDetector 纯逻辑——坐标归一化与 SEI 字节构造(TDD)

**Files:**
- Modify: `surveillance/cams/src/main/ets/utils/PersonDetector.ets`
- Create: `surveillance/cams/src/ohosTest/ets/test/SeiBytes.test.ets`

- [ ] **Step 1: 写失败测试**

Create `surveillance/cams/src/ohosTest/ets/test/SeiBytes.test.ets`:

```ts
import { describe, it, expect } from '@ohos/hypium';
import { normalizeBox, buildSeiPayload, SEI_UUID_BYTES } from '../../../main/ets/utils/PersonDetector';
import util from '@ohos.util';

export default function seiBytesTest() {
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
      const decoder = new util.TextDecoder('utf-8');
      const json = decoder.decodeToString(jsonBytes);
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
```

- [ ] **Step 2: 注册测试**

Modify `List.test.ets` 加 `import seiBytesTest from './SeiBytes.test';` 与调用。

- [ ] **Step 3: 运行确认失败**

Run: `hvigorw --mode module -p module=cams@ohosTest test`
Expected: FAIL,"normalizeBox/buildSeiPayload not exported"。

- [ ] **Step 4: 实现 normalizeBox + buildSeiPayload**

Append to `surveillance/cams/src/main/ets/utils/PersonDetector.ets`:

```ts
import util from '@ohos.util';

/** cams 应用专属 SEI UUID(16 字节)。客户端靠它识别我们的 SEI。 */
export const SEI_UUID_BYTES: Uint8Array = new Uint8Array([
  0x43, 0x41, 0x4D, 0x53, 0x70, 0x31, 0x30, 0x30,
  0x30, 0x30, 0x30, 0x30, 0x2D, 0x30, 0x30, 0x30,
]);  // "CAMSp10000000-000" 的 ASCII(spec §8.2)

/**
 * 把检测帧像素坐标归一化为 [0,1]。
 * 返回 [left, top, width, height] 均除以对应维度。
 */
export function normalizeBox(
  bounds: { left: number; top: number; width: number; height: number },
  frameSize: { width: number; height: number }
): [number, number, number, number] {
  return [
    bounds.left / frameSize.width,
    bounds.top / frameSize.height,
    bounds.width / frameSize.width,
    bounds.height / frameSize.height,
  ];
}

/**
 * 构造 user_data_unregistered SEI NALU(Annex-B 格式)。
 * 结构: [00 00 00 01][06][05][len][UUID(16)][userData][80]
 * payloadSize 单字节处理(假设 JSON+UUID < 256B;检测场景通常 <100B)。
 * spec §8.6。
 */
export function buildSeiPayload(snapshot: DetectionSnapshot): Uint8Array {
  const box: number[][] = snapshot.persons.map(p => {
    const n = normalizeBox(p.bounds, snapshot.frameSize);
    return [n[0], n[1], n[2], n[3]];
  });
  const json = JSON.stringify({
    v: 1,
    t: snapshot.timestamp,
    ev: snapshot.eventType,
    n: snapshot.persons.length,
    best: snapshot.bestConfidence,    // 复用快照已算好的值,单一来源
    box,
  });
  const encoder = new util.TextEncoder('utf-8');
  const userData: Uint8Array = encoder.encodeIntoUint8Array(json);

  const payloadSize = 16 + userData.length;
  if (payloadSize > 254) {
    console.warn(`${TAG} buildSeiPayload: payload ${payloadSize} >254,需多字节 size 编码(检测场景不应发生)`);
  }

  // [start(4)] [nal_hdr(1)] [pt(1)] [size(1)] [uuid(16)] [userData] [trailing(1)]
  const seiBody = new Uint8Array(3 + 16 + userData.length + 1);
  seiBody[0] = 0x06;                  // SEI
  seiBody[1] = 0x05;                  // user_data_unregistered
  seiBody[2] = payloadSize;           // 单字节 size
  seiBody.set(SEI_UUID_BYTES, 3);
  seiBody.set(userData, 3 + 16);
  seiBody[seiBody.length - 1] = 0x80; // rbsp_trailing_bits

  const nal = new Uint8Array(4 + seiBody.length);
  nal.set([0, 0, 0, 1], 0);           // Annex-B start code
  nal.set(seiBody, 4);
  return nal;
}
```

- [ ] **Step 5: 运行确认通过**

Run: `hvigorw --mode module -p module=cams@ohosTest test`
Expected: PASS,3 个用例全过。

- [ ] **Step 6: Commit**

```bash
git add surveillance/cams/src/main/ets/utils/PersonDetector.ets \
        surveillance/cams/src/ohosTest/ets/test/SeiBytes.test.ets \
        surveillance/cams/src/ohosTest/ets/test/List.test.ets
git commit -m "feat(cams): 坐标归一化 + SEI 字节构造纯函数 + 单测"
```

---

## Task 5: PersonDetector 类——生命周期、handleFrame、状态、事件产出

把前面三个纯函数组装成有状态的 `PersonDetector` 类。这部分硬件依赖(ImageReceiver/detector),真机验证,不写单元测试。

**Files:**
- Modify: `surveillance/cams/src/main/ets/utils/PersonDetector.ets`

- [ ] **Step 1: 实现完整类**

Append to `surveillance/cams/src/main/ets/utils/PersonDetector.ets`(在纯函数之后):

```ts
const IDLE_INTERVAL_MS = 2000;
const ACTIVE_INTERVAL_MS = 500;
const MAX_LOG_ENTRIES = 50;

export class PersonDetector {
  private ctx: common.Context;
  private detector: objectDetection.ObjectDetector | null = null;
  private enabled = false;

  // 状态机
  private active = false;
  private lastSeenAt = 0;
  private lastChangeAt = 0;

  // 节流
  private lastDetectAt = 0;

  // 当前可见的人(update 时刷新)
  private persons: DetectedPerson[] = [];
  private bestConfidence = 0;
  private currentFrameSize = { width: 0, height: 0 };
  private lastEventType: DetectionEventType = 'leave';

  // 日志
  private events: PersonEventLog[] = [];

  private eventCb: ((e: PersonDetectorEvent) => void) | null = null;

  // 首次检测标志(用于打印 label/score 对,校验 PERSON_LABEL_IDS)
  private firstDetectionLogged = false;

  constructor(ctx: common.Context) {
    this.ctx = ctx;
  }

  async setEnabled(enabled: boolean): Promise<void> {
    if (this.enabled === enabled) return;
    this.enabled = enabled;
    console.info(`${TAG} setEnabled: ${enabled}`);

    if (enabled) {
      await this.initDetector();
    } else {
      // 关闭:若之前 active,emit leave 让 UI/SEI 干净归位
      if (this.active) {
        this.emitLeave(Date.now());
      }
      this.active = false;
      this.persons = [];
      this.bestConfidence = 0;
      await this.destroyDetector();
    }
  }

  isEnabled(): boolean {
    return this.enabled;
  }

  getState(): DetectionState {
    return {
      active: this.active,
      persons: this.persons.slice(),
      lastChangeAt: this.lastChangeAt,
      frameSize: { ...this.currentFrameSize },
    };
  }

  /** SEI 注入用同步快照。无人时返回 null。 */
  currentSnapshot(): DetectionSnapshot | null {
    if (!this.active || this.persons.length === 0) return null;
    return {
      eventType: this.lastEventType,
      persons: this.persons.map(p => ({
        bounds: { ...p.bounds },
        confidence: p.confidence,
      })),
      bestConfidence: this.bestConfidence,
      timestamp: this.lastSeenAt,
      frameSize: { ...this.currentFrameSize },
    };
  }

  onEvent(cb: (e: PersonDetectorEvent) => void): void {
    this.eventCb = cb;
  }

  getRecentEvents(): PersonEventLog[] {
    return this.events.slice();
  }

  private currentInterval(): number {
    return this.active ? ACTIVE_INTERVAL_MS : IDLE_INTERVAL_MS;
  }

  /**
   * 由 CameraStreamManager.imageArrival 调用。
   * 读取并释放帧,跑检测(尊重节流),更新状态机,emit 事件。
   */
  async handleFrame(receiver: image.ImageReceiver): Promise<void> {
    const now = Date.now();
    if (!this.enabled || !this.detector) {
      this.drain(receiver);
      return;
    }
    if (now - this.lastDetectAt < this.currentInterval()) {
      this.drain(receiver);
      return;
    }
    this.lastDetectAt = now;

    let imgObj: image.Image | null = null;
    let pixelMap: image.PixelMap | null = null;
    try {
      imgObj = await receiver.readNextImage();
      if (!imgObj) return;

      const component = await imgObj.getComponent(image.ComponentType.JPEG);
      if (!component || !component.byteBuffer) return;

      const frameW = imgObj.size.width;
      const frameH = imgObj.size.height;
      const rowStride = component.rowStride;
      this.currentFrameSize = { width: frameW, height: frameH };

      pixelMap = await this.yuvToPixelMap(component.byteBuffer, frameW, frameH, rowStride);
      if (!pixelMap) return;

      const request: visionBase.Request = { inputData: { pixelMap } };
      const response = await this.detector.process(request);
      const objects: DetectedRawObject[] = (response?.objects ?? []) as unknown as DetectedRawObject[];

      // 首次检测:打印 label/score 对,校验 PERSON_LABEL_IDS
      if (!this.firstDetectionLogged && objects.length > 0) {
        const pairs = objects.map(o => `(${o.labels?.join('/')},${o.score?.toFixed(2)})`).join(' ');
        console.info(`${TAG} first detection raw: ${pairs} | PERSON_LABEL_IDS=[13,8,5]`);
        this.firstDetectionLogged = true;
      }

      const persons = filterPersons(objects, frameW, frameH);
      this.applyDetection(persons, now);
    } catch (e) {
      console.error(`${TAG} handleFrame error: ${(e as BusinessError).code ?? ''} ${(e as Error).message ?? ''}`);
    } finally {
      if (imgObj) { try { imgObj.release(); } catch (e) { /* ignore */ } }
      if (pixelMap) { try { pixelMap.release(); } catch (e) { /* ignore */ } }
    }
  }

  /** 把检测结果交给状态机决策并 emit。 */
  private applyDetection(persons: DetectedPerson[], now: number): void {
    const result = decideTransition(
      { active: this.active, lastSeenAt: this.lastSeenAt },
      persons, now
    );

    // 更新内部状态
    this.active = result.newActive;
    this.lastSeenAt = result.newLastSeenAt;
    this.persons = persons;

    if (persons.length > 0) {
      this.bestConfidence = persons.reduce((m, p) => Math.max(m, p.confidence), 0);
    } else {
      this.bestConfidence = 0;
    }

    if (result.eventType === null) return;

    this.lastEventType = result.eventType;
    this.lastChangeAt = now;

    const event: PersonDetectorEvent = {
      type: result.eventType,
      timestamp: now,
      persons: persons.map(p => ({ bounds: { ...p.bounds }, confidence: p.confidence })),
      bestConfidence: this.bestConfidence,
      frameSize: { ...this.currentFrameSize },
    };
    this.eventCb?.(event);

    // 仅 enter/leave 入日志(update 不入,去重)
    if (result.eventType === 'enter' || result.eventType === 'leave') {
      this.pushLog(result.eventType, persons, now);
    }
  }

  private emitLeave(now: number): void {
    this.lastEventType = 'leave';
    this.lastChangeAt = now;
    const event: PersonDetectorEvent = {
      type: 'leave', timestamp: now, persons: [],
      bestConfidence: 0, frameSize: { ...this.currentFrameSize },
    };
    this.eventCb?.(event);
    this.pushLog('leave', [], now);
  }

  private pushLog(type: 'enter' | 'leave', persons: DetectedPerson[], now: number): void {
    const log: PersonEventLog = {
      timestamp: now,
      type,
      personCount: persons.length,
      bestConfidence: type === 'enter' ? this.bestConfidence : 0,
      bounds: type === 'enter' && persons.length > 0
        ? `(${persons[0].bounds.left},${persons[0].bounds.top}),${persons[0].bounds.width}x${persons[0].bounds.height}`
        : '',
    };
    this.events.unshift(log);
    if (this.events.length > MAX_LOG_ENTRIES) {
      this.events = this.events.slice(0, MAX_LOG_ENTRIES);
    }
  }

  /** YUV_420_SP → PixelMap,修双平面剥离(spec §5.5)。 */
  private async yuvToPixelMap(
    yuvBuf: ArrayBuffer, frameW: number, frameH: number, rowStride: number
  ): Promise<image.PixelMap | null> {
    const yRows = frameH;
    const uvRows = frameH >> 1;
    const dst = new Uint8Array(frameW * frameH * 3 / 2);

    for (let r = 0; r < yRows; r++) {
      dst.set(new Uint8Array(yuvBuf, r * rowStride, frameW), r * frameW);
    }
    const uvBase = yRows * rowStride;
    for (let r = 0; r < uvRows; r++) {
      dst.set(new Uint8Array(yuvBuf, uvBase + r * rowStride, frameW),
              yRows * frameW + r * frameW);
    }

    try {
      return await image.createPixelMap(dst.buffer, {
        size: { width: frameW, height: frameH },
        srcPixelFormat: 8,  // YUV_420_SP(spec §5.5:NV12/NV21 对检测框精度无显著影响)
      });
    } catch (e) {
      console.error(`${TAG} yuvToPixelMap failed: ${(e as Error).message}`);
      return null;
    }
  }

  /** 排水:保持 ImageReceiver 缓冲队列活着,即便跳过检测。 */
  private async drain(receiver: image.ImageReceiver): Promise<void> {
    try {
      const img = await receiver.readNextImage();
      if (img) img.release();
    } catch (e) { /* ignore */ }
  }

  private async initDetector(): Promise<void> {
    if (this.detector) return;
    try {
      this.detector = await objectDetection.ObjectDetector.create();
    } catch (e) {
      console.error(`${TAG} initDetector failed: ${(e as Error).message}`);
      this.detector = null;
    }
  }

  private async destroyDetector(): Promise<void> {
    if (!this.detector) return;
    try {
      await this.detector.destroy();
      console.info(`${TAG} detector destroyed`);
    } catch (e) {
      console.error(`${TAG} destroyDetector failed: ${(e as Error).message}`);
    }
    this.detector = null;
  }

  async release(): Promise<void> {
    await this.setEnabled(false);
  }
}
```

- [ ] **Step 2: 编译检查**

Run: `hvigorw --mode module -p module=cams assembleHap`
Expected: BUILD SUCCESSFUL(类型/语法正确)。若 ArkTS strict 报 unused import,清理 `visionBase` 等未直接用到的 import(改用结构类型 `DetectedRawObject`)。

- [ ] **Step 3: 真机/模拟器验证(无法跑就跳过,记录待验)**

构建并安装到设备。开检测 → 看日志:`PersonDetector setEnabled: true` + `initDetector`。无 crash 即可。完整行为验证留到 Task 9(集成后)。

- [ ] **Step 4: Commit**

```bash
git add surveillance/cams/src/main/ets/utils/PersonDetector.ets
git commit -m "feat(cams): PersonDetector 类——生命周期/handleFrame/状态机/事件产出"
```

---

## Task 6: CameraStreamManager——检测通道懒加载 + session 重建

把 `CameraStreamManager` 里的检测通道创建改为条件化,移除内联检测逻辑,接入 `PersonDetector`。

**Files:**
- Modify: `surveillance/cams/src/main/ets/utils/CameraStreamManager.ets`

- [ ] **Step 1: 加 import 与字段**

Modify `surveillance/cams/src/main/ets/utils/CameraStreamManager.ets` 顶部 import 块,加:

```ts
import { PersonDetector } from './PersonDetector';
import { DetectedPerson, PersonDetectorEvent, PersonEventLog, DetectionSnapshot } from './DetectionTypes';
```

在类字段区(原 `private detector` 那一带,约 `:68`),**删除**旧的 `detector`、`lastDetectionTimeMs`、`detectionThrottleMs` 字段,替换为:

```ts
  private personDetector: PersonDetector = new PersonDetector(this.context);
```

(若 `this.context` 在字段初始化时不可用,改为在构造函数里 `this.personDetector = new PersonDetector(this.context);`,字段声明不带初始化:`private personDetector!: PersonDetector;`)

- [ ] **Step 2: 替换 setPersonDetectionEnabled(签名改 async)**

找到现有 `:212-224` 的 `setPersonDetectionEnabled`,整段替换为 spec §7.3 的实现(含降级):

```ts
async setPersonDetectionEnabled(enabled: boolean): Promise<void> {
  if (this.personDetectionEnabled === enabled) return;    // 幂等
  this.personDetectionEnabled = enabled;
  console.info(`${TAG} setPersonDetectionEnabled: ${enabled}, previewReady=${this.previewReady}`);

  if (enabled) {
    await this.personDetector.setEnabled(true);
    if (this.previewReady && !this.detectionPreviewOutput) {
      await this.attachDetectionChannel();
    }
    // attach 失败(双输出不支持)需降级,否则破坏强不变量
    if (this.previewReady && !this.detectionPreviewOutput) {
      console.warn(`${TAG} setPersonDetectionEnabled: attach failed,降级禁用检测`);
      this.personDetectionEnabled = false;
      await this.personDetector.setEnabled(false);
    }
  } else {
    await this.personDetector.setEnabled(false);
    if (this.detectionPreviewOutput) {
      await this.detachDetectionChannel();
    }
  }
  this.assertDetectionInvariant('setPersonDetectionEnabled');
  this.notifyStatus();
}
```

**删除**旧的 `initDetector`/`destroyDetector` 方法(`:226-248`),职责已移到 `PersonDetector`。

- [ ] **Step 3: 加 pickDetectionProfile + ensureDetectionChannel + assertDetectionInvariant**

在 `initPreview` 方法**之前**加这三个私有方法(spec §5.1 / §7.2 / §7.1):

```ts
  private pickDetectionProfile(
    supported: camera.Profile[],
    main: { w: number; h: number }
  ): camera.Profile {
    const TARGET_SHORT = 640;
    const sameAspect = supported.filter((p: camera.Profile) => {
      const r = Math.min(p.size.width, p.size.height) / Math.max(p.size.width, p.size.height);
      const m = Math.min(main.w, main.h) / Math.max(main.w, main.h);
      return Math.abs(r - m) < 0.02;
    });
    const pool = sameAspect.length > 0 ? sameAspect : supported;
    return pool.slice().sort((a: camera.Profile, b: camera.Profile) => {
      const sa = Math.min(a.size.width, a.size.height);
      const sb = Math.min(b.size.width, b.size.height);
      return Math.abs(sa - TARGET_SHORT) - Math.abs(sb - TARGET_SHORT);
    })[0] ?? supported[0];
  }

  private async ensureDetectionChannel(
    outputCapability: camera.CameraOutputCapability,
    mainProfile: camera.Profile
  ): Promise<void> {
    try {
      const detProfile = this.pickDetectionProfile(
        outputCapability.previewProfiles,
        { w: mainProfile.size.width, h: mainProfile.size.height }
      );
      const detW = detProfile.size.width;
      const detH = detProfile.size.height;
      this.imageReceiver = image.createImageReceiver(
        { width: detW, height: detH }, image.ImageFormat.JPEG, 8);
      const receiverSurfaceId = await this.imageReceiver.getReceivingSurfaceId();
      this.detectionPreviewOutput =
        this.cameraManager.createPreviewOutput(detProfile, receiverSurfaceId);
      this.imageReceiver.on('imageArrival', () => {
        this.imageArrivalCount++;
        if (this.imageReceiver) {
          this.personDetector.handleFrame(this.imageReceiver);
        }
      });
      console.info(`${TAG} ensureDetectionChannel: ${detW}x${detH}, surfaceId=${receiverSurfaceId}`);
    } catch (e) {
      console.warn(`${TAG} ensureDetectionChannel failed: ${(e as Error).message}`);
      this.imageReceiver = null;
      this.detectionPreviewOutput = null;
    }
  }

  private assertDetectionInvariant(site: string): void {
    const ok = (this.detectionPreviewOutput !== null) === this.personDetectionEnabled
            && (this.imageReceiver !== null) === this.personDetectionEnabled;
    if (!ok) {
      console.warn(`${TAG} invariant VIOLATION at ${site}: ` +
        `detectionPreviewOutput=${this.detectionPreviewOutput !== null}, ` +
        `imageReceiver=${this.imageReceiver !== null}, ` +
        `personDetectionEnabled=${this.personDetectionEnabled}`);
    }
  }
```

- [ ] **Step 4: 替换 initPreview 里的检测通道创建块**

找到现有 `:536-561` 的 `// Create ImageReceiver for person detection (dual-channel preview)` 整块(从注释到 catch 结束),替换为:

```ts
      // 仅当人形检测已开启时才建检测通道,避免未开启时白白消耗 CPU/内存(spec §7.2)。
      if (this.personDetectionEnabled) {
        await this.ensureDetectionChannel(outputCapability, previewProfile);
      } else {
        this.imageReceiver = null;
        this.detectionPreviewOutput = null;
        console.info(`${TAG} initPreview: detection channel skipped (personDetection disabled)`);
      }
```

- [ ] **Step 5: 加 attachDetectionChannel / detachDetectionChannel**

在 `switchCamera` 方法**之前**加这两个方法(spec §7.4):

```ts
  private async attachDetectionChannel(): Promise<void> {
    if (!this.session || !this.cameraInput || !this.previewOutput || this.detectionPreviewOutput) {
      return;
    }
    const cams = this.cameraManager.getSupportedCameras();
    if (cams.length === 0) return;
    const dev = this.useFrontCamera ? cams[cams.length - 1] : cams[0];
    const cap = this.cameraManager.getSupportedOutputCapability(dev, camera.SceneMode.NORMAL_VIDEO);
    const mainProfile = cap.previewProfiles.find((p: camera.Profile) =>
      p.size.width === this.width && p.size.height === this.height) ?? cap.previewProfiles[0];

    await this.ensureDetectionChannel(cap, mainProfile);
    if (!this.detectionPreviewOutput) return;

    const wasRunning = this.streaming;
    try { await this.session.stop(); } catch (e) { /* ignore */ }
    this.session.beginConfig();
    this.session.addInput(this.cameraInput);
    this.session.addOutput(this.previewOutput);
    if (this.videoOutput) this.session.addOutput(this.videoOutput);   // ★ 推流中要保留
    this.session.addOutput(this.detectionPreviewOutput);
    await this.session.commitConfig();
    if (wasRunning) await this.session.start();
    console.info(`${TAG} attachDetectionChannel: session reconfigured`);
  }

  private async detachDetectionChannel(): Promise<void> {
    if (!this.session || !this.detectionPreviewOutput) return;
    const wasRunning = this.streaming;
    try { await this.session.stop(); } catch (e) { /* ignore */ }
    try { this.detectionPreviewOutput.release(); } catch (e) {
      console.warn(`${TAG} detach: detectionPreviewOutput.release error: ${(e as Error).message}`);
    }
    try { this.imageReceiver?.release(); } catch (e) {
      console.warn(`${TAG} detach: imageReceiver.release error: ${(e as Error).message}`);
    }
    this.detectionPreviewOutput = null;
    this.imageReceiver = null;
    this.session.beginConfig();
    this.session.addInput(this.cameraInput);
    this.session.addOutput(this.previewOutput);
    if (this.videoOutput) this.session.addOutput(this.videoOutput);   // ★ 保留
    await this.session.commitConfig();
    if (wasRunning) await this.session.start();
    console.info(`${TAG} detachDetectionChannel: session reconfigured`);
  }
```

- [ ] **Step 6: 删除旧的 onDetectionFrame / onPersonDetected**

找到现有 `:927-1049` 的 `onDetectionFrame` 和 `onPersonDetected` 两个方法,**整段删除**。职责已全部移到 `PersonDetector`。

- [ ] **Step 7: switchCamera 降级处理**

找到 `switchCamera` 方法末尾(`await this.initPreview(...)` 之后,`if (wasStreaming)` 之前,约 `:1112`),加降级:

```ts
      // 检测开启但新摄像头不支持双输出 → 降级(spec §7.5)
      if (this.personDetectionEnabled && !this.detectionPreviewOutput) {
        console.warn(`${TAG} switchCamera: new camera 不支持检测通道,降级禁用检测`);
        this.personDetectionEnabled = false;
        await this.personDetector.setEnabled(false);
      }
      this.assertDetectionInvariant('switchCamera');
```

- [ ] **Step 8: 释放闭环**

找到现有的 `release()` / `destroyStream()` 等清理方法(搜索 `imageReceiver?.release` 或 `detectionPreviewOutput?.release`),在其附近加:

```ts
    await this.personDetector.release();
```

- [ ] **Step 9: 编译检查**

Run: `hvigorw --mode module -p module=cams assembleHap`
Expected: BUILD SUCCESSFUL。修复任何"找不到 onDetectionFrame / onPersonDetected / initDetector / detector 字段"的残留引用(grep 确认):

```bash
grep -n "onDetectionFrame\|onPersonDetected\|this\.detector\b\|initDetector\|destroyDetector" \
  surveillance/cams/src/main/ets/utils/CameraStreamManager.ets
```
Expected: 无输出(全部已移除/替换)。

- [ ] **Step 10: Commit**

```bash
git add surveillance/cams/src/main/ets/utils/CameraStreamManager.ets
git commit -m "refactor(cams): 检测通道懒加载 + session 重建 + 接入 PersonDetector"
```

---

## Task 7: CameraStreamManager——SEI 注入 + 事件转发 + StreamStatus 扩展

接入 `personDetector.onEvent`,把事件转发到 RTSP 广播;在 `onEncodedFrame` 注入 SEI;扩展 `StreamStatus`。

**Files:**
- Modify: `surveillance/cams/src/main/ets/utils/CameraStreamManager.ets`

- [ ] **Step 1: 扩展 StreamStatus 与 PersonEventLog(从 DetectionTypes re-export)**

找到文件顶部 `StreamStatus` 接口(约 `:15-27`),替换为:

```ts
export interface StreamStatus {
  isStreaming: boolean;
  isPreviewReady: boolean;
  isPreviewRunning: boolean;
  statusText: string;
  clientCount: number;
  personDetected: boolean;
  personEvents: PersonEventLog[];
  persons: DetectedPerson[];                              // ★ 新增,叠加框
  detectionFrameSize: { width: number; height: number };  // ★ 新增,坐标映射
  lastEventAt: number;                                    // ★ 新增,可选
  torchSupported: boolean;
  zoomMin: number;
  zoomMax: number;
  audioMuted: boolean;
}
```

**删除**旧的 `PersonEventLog` 接口(约 `:29-33`),改为从 DetectionTypes re-export(避免重复定义)。在文件顶部 import 后加:

```ts
// PersonEventLog 已在 DetectionTypes 定义,这里 re-export 保持向后兼容
export type { PersonEventLog } from './DetectionTypes';
```

- [ ] **Step 2: 加 SEI 注入字段与 routeNalu**

在类字段区加:

```ts
  private lastSeiAt: number = 0;
  private readonly SEI_INTERVAL_MS: number = 500;
```

找到 `onEncodedFrame` 方法(约 `:1130`),替换为:

```ts
  private onEncodedFrame(frame: EncodedFrame): void {
    const data = new Uint8Array(frame.data);

    // ★ 检测元数据 SEI 注入(若有 pending 快照,spec §8.4)
    const snapshot = this.personDetector.currentSnapshot();
    if (snapshot && this.shouldInjectSei(snapshot)) {
      const sei = this.buildDetectionSei(snapshot);
      this.routeNalu(sei, frame.pts, false);   // SEI 非关键帧
    }

    this.parseAndSendNalu(data, frame.pts, frame.isKeyFrame);
  }
```

在 `onEncodedFrame` 之后加辅助方法:

```ts
  private shouldInjectSei(snapshot: DetectionSnapshot): boolean {
    const now = Date.now();
    if (snapshot.eventType === 'enter' || snapshot.eventType === 'leave') {
      return now - this.lastSeiAt >= 100;   // 状态翻转立即注入,最小 100ms 防抖
    }
    return now - this.lastSeiAt >= this.SEI_INTERVAL_MS;
  }

  private buildDetectionSei(snapshot: DetectionSnapshot): Uint8Array {
    // 复用 PersonDetector 里已测试的纯函数(spec §8.6)
    return buildSeiPayload(snapshot);
  }

  /** 统一 RTSP/RTMP NALU 路由(spec §8.4)。 */
  private routeNalu(nalu: Uint8Array, pts: number, _isKey: boolean): void {
    if (this.streamMode === 'rtmp' && this.rtmpPushManager) {
      this.rtmpPushManager.sendH264Data(nalu, pts);
    } else {
      this.rtspServer.sendH264Data(nalu, pts);
    }
  }
```

更新 import(顶部加):
```ts
import { buildSeiPayload } from './PersonDetector';
```

- [ ] **Step 3: 注册事件回调,转发到 RTSP 广播**

在 `CameraStreamManager` 构造函数**末尾**(或 `initPreview` 首次调用前注册一次),加:

```ts
    this.personDetector.onEvent((e: PersonDetectorEvent) => {
      // 仅 enter/leave 广播 RTSP(update 不广播,spec §8.5/§6.3)
      if (e.type === 'enter' || e.type === 'leave') {
        const payload = JSON.stringify({
          v: 1, t: e.timestamp, ev: e.type,
          n: e.persons.length, best: e.bestConfidence.toFixed(2),
        });
        this.rtspServer.broadcastNotification('person_detected', payload);
      }
      this.notifyStatus();   // 触发 StreamStatus 刷新(含 persons/detectionFrameSize)
    });
```

- [ ] **Step 4: 扩展 buildStatus / notifyStatus 填充新字段**

找到 `buildStatus` 方法(搜索 `buildStatus` 或 `statusCallback?.`),在构造 `StreamStatus` 时加新字段:

```ts
    const state = this.personDetector.getState();
    const status: StreamStatus = {
      // ... 现有字段
      personDetected: state.active,
      personEvents: this.personDetector.getRecentEvents(),
      persons: state.persons,
      detectionFrameSize: state.frameSize,
      lastEventAt: state.lastChangeAt,
      // ... 其他现有字段
    };
```

(`DetectionState.frameSize` 已在 Task 1 定义、Task 5 的 `getState()` 返回,直接取用。)

- [ ] **Step 5: 编译检查**

Run: `hvigorw --mode module -p module=cams assembleHap`
Expected: BUILD SUCCESSFUL。修复类型不匹配。

- [ ] **Step 6: Commit**

```bash
git add surveillance/cams/src/main/ets/utils/CameraStreamManager.ets \
        surveillance/cams/src/main/ets/utils/DetectionTypes.ets \
        surveillance/cams/src/main/ets/utils/PersonDetector.ets
git commit -m "feat(cams): SEI 注入 + RTSP 事件广播 + StreamStatus 扩展"
```

---

## Task 8: DetectionOverlay 组件 + ActivityStreamScreen 集成

新增叠加框组件,挂到预览之上,扩展事件列表渲染。

**Files:**
- Create: `surveillance/cams/src/main/ets/components/DetectionOverlay.ets`
- Modify: `surveillance/cams/src/main/ets/components/ActivityStreamScreen.ets`

- [ ] **Step 1: 创建 DetectionOverlay 组件**

Create `surveillance/cams/src/main/ets/components/DetectionOverlay.ets`:

```ts
import { DetectedPerson } from '../utils/DetectionTypes';

/**
 * 人形检测叠加框。坐标两步映射:检测帧 → 归一化 [0,1] → 预览 Surface(含 contain 对齐)。
 * hitTestBehavior(None) 确保不挡预览手势。spec §9.3/§9.4。
 */
@Component
export struct DetectionOverlay {
  @Prop persons: DetectedPerson[];
  @Prop detectionFrameSize: { width: number; height: number };
  @Prop previewSize: { width: number; height: number };
  @Prop accentColor: ResourceColor = Color.Red;
  @Prop boxStrokeWidth: number = 3;
  @Prop cornerRadius: number = 2;

  build() {
    Stack() {
      ForEach(this.persons, (p: DetectedPerson, idx: number) => {
        this.PersonBox(p)
      }, (p: DetectedPerson, idx: number) => idx.toString())
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder PersonBox(p: DetectedPerson) {
    // 坐标计算抽到独立方法(@Builder 内局部变量支持有限,用方法返回结构更稳)
    Stack() {}
      .width(this.computeBoxRect(p)?.w ?? 0)
      .height(this.computeBoxRect(p)?.h ?? 0)
      .position({
        x: this.computeBoxRect(p)?.x ?? 0,
        y: this.computeBoxRect(p)?.y ?? 0,
      })
      .border({ width: this.boxStrokeWidth, color: this.accentColor, radius: this.cornerRadius })
  }

  /**
   * 计算单个检测框在预览 Surface 上的绝对位置(含 contain 对齐)。
   * 返回 null 表示尺寸未就绪,不渲染。spec §9.4 两步映射。
   */
  private computeBoxRect(p: DetectedPerson): { x: number; y: number; w: number; h: number } | null {
    const { width: dW, height: dH } = this.detectionFrameSize;
    const { width: W, height: H } = this.previewSize;
    if (W <= 0 || H <= 0 || dW <= 0 || dH <= 0) return null;

    // 步骤1:检测帧 → 归一化
    const nx = p.bounds.left / dW;
    const ny = p.bounds.top / dH;
    const nw = p.bounds.width / dW;
    const nh = p.bounds.height / dH;

    // 步骤2:归一化 → 预览 Surface(contain 对齐)
    const videoAspect = dW / dH;
    const surfaceAspect = W / H;
    let dispW: number, dispH: number, offsetX: number, offsetY: number;
    if (videoAspect > surfaceAspect) {
      dispW = W;        dispH = W / videoAspect;
      offsetX = 0;      offsetY = (H - dispH) / 2;
    } else {
      dispW = H * videoAspect;  dispH = H;
      offsetX = (W - dispW) / 2; offsetY = 0;
    }
    return {
      x: offsetX + nx * dispW,
      y: offsetY + ny * dispH,
      w: nw * dispW,
      h: nh * dispH,
    };
  }
}
```

(`@Builder` 里用 `.position()` 绝对定位;坐标逻辑放 `computeBoxRect` 方法,避免 @Builder 局部变量限制,且可单步调试。)

- [ ] **Step 2: ActivityStreamScreen 加 state + import**

Modify `surveillance/cams/src/main/ets/components/ActivityStreamScreen.ets`:

顶部加 import:
```ts
import { DetectedPerson } from '../utils/DetectionTypes';
import { DetectionOverlay } from './DetectionOverlay';
```

在 `@State personEvents` 附近加:
```ts
  @State persons: DetectedPerson[] = [];
  @State detectionFrameSize: { width: number; height: number } = { width: 0, height: 0 };
  @State lastEventAt: number = 0;
  @State previewSize: { width: number; height: number } = { width: 0, height: 0 };
```

- [ ] **Step 3: 状态回调同步新字段**

找到 `this.personDetected = status.personDetected;`(约 `:97`),在其后加:
```ts
      this.persons = status.persons ?? [];
      this.detectionFrameSize = status.detectionFrameSize ?? { width: 0, height: 0 };
      this.lastEventAt = status.lastEventAt ?? 0;
```

- [ ] **Step 4: 捕获 XComponent 的 previewSize**

找到现有的 `XComponent` 全屏版(`:716-731`)和非全屏版(`:852-867`)。在两个 XComponent 上都加 `.onAreaChange`:

```ts
        .onAreaChange((_old: Area, newArea: Area) => {
          this.previewSize = {
            width: newArea.width as number,
            height: newArea.height as number,
          };
        })
```

(若现有代码已有 `onAreaChange` 在父容器上,在 XComponent 自身上再加一个独立的,捕获 XComponent 本身尺寸。)

- [ ] **Step 5: 叠加层挂到 Stack**

找到两个 XComponent 所在的 `Stack`/`Column`(全屏版与非全屏版),在每个 XComponent 之后加:

```ts
            // ★ 检测叠加层(仅检测开启且有人且 previewSize 就绪时显示)
            if (this.personDetected && this.persons.length > 0 &&
                this.previewSize.width > 0 && this.previewSize.height > 0) {
              DetectionOverlay({
                persons: this.persons,
                detectionFrameSize: this.detectionFrameSize,
                previewSize: this.previewSize,
              })
            }
```

- [ ] **Step 6: 升级事件列表渲染**

找到 `personEventMetaText` 方法(约 `:411`),替换为:

```ts
  private personEventMetaText(evt: PersonEventLog): string {
    const time = this.formatTime(evt.timestamp);
    if (evt.type === 'leave') {
      return `${time} · 人离开`;
    }
    return `${time} · 检测到 ${evt.personCount} 人 · ${(evt.bestConfidence * 100).toFixed(0)}%`;
  }
```

找到事件列表 `ForEach`(约 `:1037-1060`),在条目里根据 `evt.type` 区分颜色:enter 用红色圆点,leave 用灰色圆点。具体 UI 结构按现有风格调整,核心是文案已变(上面方法)。

- [ ] **Step 7: Toggle 改 async 调用**

找到检测 Toggle 的 `.onChange`(约 `:984`),改为:

```ts
        .onChange(async (on: boolean) => {
          this.streamManager?.setPersonDetectionEnabled(on).catch((e: Error) => {
            console.error(`setPersonDetectionEnabled failed: ${e.message}`);
          });
        })
```

- [ ] **Step 8: 编译检查**

Run: `hvigorw --mode module -p module=cams assembleHap`
Expected: BUILD SUCCESSFUL。坐标计算已抽到 `computeBoxRect` 方法,规避 ArkTS `@Builder` 局部变量限制;若仍报错检查 `position()` API 签名与 `@Prop` 类型。

- [ ] **Step 9: Commit**

```bash
git add surveillance/cams/src/main/ets/components/DetectionOverlay.ets \
        surveillance/cams/src/main/ets/components/ActivityStreamScreen.ets
git commit -m "feat(cams): DetectionOverlay 叠加框组件 + ActivityStreamScreen 集成"
```

---

## Task 9: 真机集成验证

**Files:** 无(验证任务)

按 spec 附录 B 验证清单逐条手测。每条不通过则回到对应 Task 修复。

- [ ] **Step 1: 构建 + 安装到设备/模拟器**

Run: `hvigorw --mode module -p module=cams assembleHap`(或 DevEco Run)
然后 `hdc install cams-entry-default-signed.hap`(或 IDE 一键 Run)。

- [ ] **Step 2: 逐条验证(spec 附录 B)**

- [ ] 检测开启 + 预览在跑 → 检测通道建立,日志 `ensureDetectionChannel: WxH`,叠加框出现
- [ ] 检测关闭 → 通道拆除,叠加层消失,无残留回调(日志 `detachDetectionChannel`)
- [ ] 人静止站画面中 30 秒 → 指示灯稳定常亮,日志只有 1 条 enter(无重复 update 入日志)
- [ ] 人离开 → 3 秒后 1 条 leave,指示灯转灰
- [ ] 多人 → 叠加框数量 = 人数,日志 `personCount` 正确
- [ ] 快速进出(每秒一次) → 仅产生对应 enter/leave
- [ ] 切换前后摄(检测开启)→ 检测通道重建,分辨率按新摄像头重选,状态机不误判离开
- [ ] 推流中开关检测 → 推流不中断,SEI 随帧注入/停止
- [ ] RTSP 客户端连上 → 收到 `person_detected` 广播 + 视频流里 SEI
- [ ] RTMP 客户端连上 → 视频流里 SEI(无广播但能解析事件)
- [ ] 检测未开启时 → 无 `handleFrame`/排水日志(无 CPU 消耗)—— 用 `grep onDetectionFrame` 确认旧回调已删
- [ ] 首次检测日志 → 打印 `(labelId, score)` 对,校验 `PERSON_LABEL_IDS`(日志 `first detection raw`)

- [ ] **Step 3: 标签校验关键步骤**

首次检测后看日志 `first detection raw: (...) | PERSON_LABEL_IDS=[13,8,5]`。若观察到的人对应的 labelId 不在 [13,8,5],修改 `PersonDetector.ets` 顶部 `PERSON_LABEL_IDS` 集合,重测。

- [ ] **Step 4: 修复发现的问题(若有)**

回到对应 Task,修代码,重新构建验证。每修一处 commit。

- [ ] **Step 5: 最终 commit(若 Step 4 有改动)**

```bash
git add -A
git commit -m "fix(cams): 真机验证修复"
```

---

## Task 10: 更新 spec 状态 + 文档

**Files:**
- Modify: `docs/superpowers/specs/2026-07-27-person-detection-overhaul-design.md`

- [ ] **Step 1: 更新 spec 状态行**

把 spec 第 5 行 `- **状态**: 待评审` 改为 `- **状态**: 已实现(YYYY-MM-DD)`。

- [ ] **Step 2: 若真机校验改了 PERSON_LABEL_IDS 或其他默认值,回写 spec**

例如若 `PERSON_LABEL_IDS` 从 `[13,8,5]` 改为 `[X,Y]`,更新 spec §5.2 的常量值与注释。

- [ ] **Step 3: Commit**

```bash
git add docs/superpowers/specs/2026-07-27-person-detection-overhaul-design.md
git commit -m "docs(spec): 人形侦测大改版——状态更新为已实现"
```
