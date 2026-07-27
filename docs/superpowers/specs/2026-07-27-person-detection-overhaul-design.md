# cams「人形侦测」功能大改版设计

- **日期**: 2026-07-27
- **范围**: `surveillance/cams` 模块人形检测管线(`CameraStreamManager`、新增 `PersonDetector`、`ActivityStreamScreen`、RTSP/RTMP 推流元数据通道)
- **状态**: 代码已完成(2026-07-27,提交 4bdb80e..7a5426c),待真机校验 PERSON_LABEL_IDS 与 6 类问题修复

## 1. 背景与问题

当前人形检测实现位于 `CameraStreamManager.ets`,存在 6 类不足:

1. **检测精度** —— 检测通道固定 320×240(远低于主流检测输入尺寸);标签判定是硬编码 `labels.includes(13)||includes(8)||includes(5)`,无置信度阈值(score=0.1 也触发);只取第一个命中(`break`),多人只记录一个。
2. **节流** —— 固定 1000ms 写死;无自适应(人在时不加速、无人时不减速)。
3. **事件管理** —— 每秒检测到人就生成一条事件(同一人持续在场 → 日志刷屏,上限 50 条);无"人离开"事件,只有 `personDetected=true` + 2 秒后无条件复位 → 人一直在画面里指示灯会闪烁。
4. **资源管理** —— `initPreview` 无条件创建 `ImageReceiver` + `detectionPreviewOutput`,即便用户未开启人形检测,接收器也持续触发回调并排水,白白消耗 CPU/内存。
5. **YUV 处理脆弱** —— `srcPixelFormat:8` 硬编码假设 NV12;`rows = Math.floor(frameH*1.5)` 把 Y 平面(frameH 行)和 UV 平面(frameH/2 行)混在一个循环里按统一 stride 剥离,某些硬件 Y/UV stride 不同时会出错。
6. **功能缺失** —— 无截图/录像联动;无区域过滤(ROI);无灵敏度调节;RTMP 推流模式下客户端收不到人形检测事件(通知只走 `rtspServer.broadcastNotification`)。

经代码核查与用户决策,本设计覆盖**全部 6 类问题**,但按用户取舍**省略**了以下子项(列此明示边界):
- ROI:不做(用置信度阈值 + 最小框面积过滤替代)。
- 灵敏度 UI:不加设置项(参数硬编码为合理默认值,常量化、单点可调)。
- 截图/录像存盘:不做(改为"在流上打标"——元数据随帧 + 本地预览画框)。

## 2. 目标

- 建立一个**职责单一、可独立推理**的 `PersonDetector` 单元,封装检测器生命周期、节流、过滤、进出状态机、事件产出。
- 检测精度提升:动态分辨率、置信度阈值、最小框过滤、多人收集。
- 修掉指示灯闪烁与日志刷屏:基于"持续未见"的真实进出状态机 + 事件去重。
- 资源懒加载:检测通道仅在开启时创建,关闭时彻底拆掉。
- 修掉 YUV 双平面剥离 bug。
- 元数据随帧(SEI)统一 RTSP/RTMP 事件通路 + 本地预览叠加框。

## 3. 用户决策(已确认)

| 决策点 | 选择 |
|---|---|
| 范围 | **全部 6 类**(大改版) |
| 截图/录像联动 | **不存文件,只在流上打标** |
| 打标形式 | **元数据随帧(SEI)+ 本地预览画框** |
| ROI | **不做**(用置信度阈值 + 最小人体尺寸过滤替代) |
| 灵敏度 UI | **不加设置项**(参数常量化) |
| 检测节流策略 | **自适应**(有人时快、无人时慢) |
| 架构方案 | **A:抽出 `PersonDetector` 类** |

## 4. 架构总览

### 4.1 新增类 `PersonDetector`

新文件 `surveillance/cams/src/main/ets/utils/PersonDetector.ets`。封装**整个**检测关注点:检测器句柄、节流、置信度/尺寸过滤、进出状态机、事件产出。**不碰**视频字节(H.264 NALU)和 UI——只产出结构化事件。

```
┌─────────────────────────────────────────────────────────────┐
│ CameraStreamManager (host — 拥有 camera + NALU 通路)       │
│                                                             │
│  initPreview() ──► 仅当 personDetectionEnabled 时建检测通道 │
│  imageArrival ──► personDetector.handleFrame(imageReceiver) │
│  onEncodedFrame(NALU) ──► 有 pending 快照时注入 SEI         │
│  event callback ◄── personDetector.onEvent(cb)              │
└──────────────┬──────────────────────────────────────────────┘
               │ 转发 PersonDetectorEvent
               ▼
   ┌───────────────────────────┐   ┌──────────────────────────┐
   │ ActivityStreamScreen (UI) │   │ SEI / RTSP 广播发射器    │
   │ - 叠加框 DetectionOverlay │   │ - RtspServer.broadcast   │
   │ - 事件列表                │   │ - (RTMP 走 SEI,不加 API) │
   └───────────────────────────┘   └──────────────────────────┘
```

### 4.2 公共接口

```ts
export interface DetectedPerson {
  bounds: { left: number; top: number; width: number; height: number };  // 检测帧像素坐标
  confidence: number;                                                     // 0..1
}

export type DetectionEventType = 'enter' | 'leave' | 'update';

export interface PersonDetectorEvent {
  type: DetectionEventType;
  timestamp: number;
  persons: DetectedPerson[];        // 当前所有人(update 时刷新位置)
  bestConfidence: number;           // 最高置信度,指示灯快速判断用
  frameSize: { width: number; height: number };  // 检测帧实际尺寸
}

export interface PersonEventLog {
  timestamp: number;
  type: 'enter' | 'leave';          // 仅 enter/leave 入日志,update 不入
  personCount: number;
  bestConfidence: number;           // enter 时最高置信度;leave 时 0
  bounds: string;                   // enter 时主目标框;leave 时空
}

export interface DetectionSnapshot {
  eventType: DetectionEventType;
  persons: DetectedPerson[];
  bestConfidence: number;
  timestamp: number;
  frameSize: { width: number; height: number };
}

export class PersonDetector {
  constructor(ctx: common.Context);
  setEnabled(enabled: boolean): Promise<void>;     // 建/销毁 detector 句柄,禁用时 emit leave
  isEnabled(): boolean;
  getState(): { active: boolean; persons: DetectedPerson[]; lastChangeAt: number };

  // 由 CameraStreamManager.imageArrival 调用。读取并释放帧,跑检测(尊重节流),更新状态机,emit 事件。
  handleFrame(receiver: image.ImageReceiver): Promise<void>;

  // SEI 注入用同步快照:无人时返回 null。
  currentSnapshot(): DetectionSnapshot | null;

  onEvent(cb: (e: PersonDetectorEvent) => void): void;
  getRecentEvents(): PersonEventLog[];             // 去重后的内存日志(上限 50)

  release(): Promise<void>;
}
```

### 4.3 职责归属(单一事实来源)

| 关注点 | 归属 |
|---|---|
| 检测器句柄生命周期 | `PersonDetector` |
| 节流(自适应) | `PersonDetector` |
| 置信度 + 尺寸过滤 | `PersonDetector` |
| 多人收集 | `PersonDetector` |
| 进出状态机 | `PersonDetector` |
| 去重后内存事件日志 | `PersonDetector` |
| YUV → PixelMap | `PersonDetector` |
| 检测通道创建(`ImageReceiver` + `PreviewOutput`) | `CameraStreamManager`(拥有 session) |
| `imageArrival` → `handleFrame` 派发 | `CameraStreamManager`(拥有 receiver) |
| SEI NALU 构造 + 注入点 | `CameraStreamManager`(拥有 NALU 通路) |
| 预览叠加框渲染 | `ActivityStreamScreen`(拥有 UI) |
| RTSP 广播 + RTMP 通知 | `CameraStreamManager`(转发事件) |

边界严格:`PersonDetector` 只 emit `PersonDetectorEvent`;宿主各自决定如何消费。

---

## 5. 检测管线(`PersonDetector` 内部)

解决 #1(分辨率、置信度、魔数、仅首个)与 #5(YUV 脆弱)。

### 5.1 检测通道分辨率 —— 从设备能力动态选择

**目标工作点:** 短边 ≥ 480、目标 ~640(主流检测器工作区间,远好于 320×240,又不过度消耗 CPU/内存);纵横比与主流一致(叠加框按比例缩放不变形)。

**选择算法(在 `CameraStreamManager.initPreview` 建检测通道时执行一次):**

```ts
function pickDetectionProfile(
  supported: camera.Profile[],
  main: { w: number; h: number; }
): camera.Profile {
  const TARGET_SHORT = 640;
  const sameAspect = supported.filter(p => {
    const r = Math.min(p.size.width, p.size.height) / Math.max(p.size.width, p.size.height);
    const m = Math.min(main.w, main.h) / Math.max(main.w, main.h);
    return Math.abs(r - m) < 0.02;            // 同纵横比(容差 2%)
  });
  const pool = sameAspect.length > 0 ? sameAspect : supported;   // 退回全集
  return pool.slice().sort((a, b) => {
    const sa = Math.min(a.size.width, a.size.height);
    const sb = Math.min(b.size.width, b.size.height);
    return Math.abs(sa - TARGET_SHORT) - Math.abs(sb - TARGET_SHORT);
  })[0] ?? supported[0];
}
```

**配套保证:**
- `PersonDetector.handleFrame` **每帧读取** `imgObj.size.width/height`,不缓存构造时尺寸。即便相机实际给的帧和请求的不同,检测器仍正确。
- `MIN_BOX_AREA_RATIO` 是**比例**(见 5.3),与分辨率无关。
- 事件/快照里携带 `frameSize`,叠加层据此把检测帧坐标线性映射到预览帧坐标。
- 日志打出实际协商出的检测通道尺寸,便于真机验证。

### 5.2 标签匹配 —— 命名常量替代魔数

```ts
// ObjectDetector 在 obj.labels 里返回整数类别 ID。这些 ID 未在公开 CoreVisionKit
// 参考中 documenting;13/8/5 是上一版实现使用的值,此处保留。
// 若你的设备 SDK 把"人"映射到不同 ID,这是唯一调优点。
// TODO(validate): 首次检测时打印完整 (labelId, score) 对,以真机输出校验此集合。
const PERSON_LABEL_IDS: ReadonlySet<number> = new Set([13, 8, 5]);
```

替换 `labels.includes(13) || labels.includes(8) || labels.includes(5)`。

### 5.3 置信度 + 尺寸过滤(无 ROI 时的抗误报主力)

| 过滤器 | 默认值 | 理由 |
|---|---|---|
| `MIN_CONFIDENCE` | **0.5** | 直接修"score 0.1 也触发";标准平衡点;常量化,单点可调 |
| `MIN_BOX_AREA_RATIO` | **0.002**(0.2% 帧面积) | 640×480 下 ≈ 614 px²(~25×25)。滤掉碎片噪声,保留真正小目标/远距人体 |

二者同时满足才保留。比例口径使过滤与具体分辨率解耦。

### 5.4 多人收集 —— 收集所有命中,不再 `break`

```ts
const persons: DetectedPerson[] = [];
for (const obj of response.objects) {
  const labels = obj.labels ?? [];
  if (!labels.some(id => PERSON_LABEL_IDS.has(id))) continue;
  const score = obj.score ?? 0;
  const bb = obj.boundingBox;
  const area = bb.width * bb.height;
  const frameArea = frameW * frameH;
  if (score < MIN_CONFIDENCE) continue;
  if (area / frameArea < MIN_BOX_AREA_RATIO) continue;
  persons.push({
    bounds: { left: bb.left, top: bb.top, width: bb.width, height: bb.height },
    confidence: score,
  });
}
```

`persons.length` 即人数统计;`bestConfidence = max(confidence)` 供指示灯快速判断。

### 5.5 YUV → PixelMap —— 修双平面剥离(#5)

当前 `rows = Math.floor(frameH * 1.5)` 把 Y 行和 UV 行混在一个循环按统一 stride 剥离。修复为**两个独立平面**:

```ts
// NV12/NV21(YUV_420_SP):Y 平面 = frameH 行 × frameW 字节;
// 交错 UV 平面 = frameH/2 行 × frameW 字节(UV 对),紧跟 Y 平面之后。
// rowStride 是 Y 行的填充宽度(所有已知 HarmonyOS 相机输出下,UV 行同 stride)。
const yRows = frameH;
const uvRows = frameH >> 1;
const dst = new Uint8Array(frameW * frameH * 3 / 2);   // 精确,无 floor() 漂移

for (let r = 0; r < yRows; r++) {
  dst.set(new Uint8Array(yuvBuf, r * rowStride, frameW), r * frameW);
}
const uvBase = yRows * rowStride;
for (let r = 0; r < uvRows; r++) {
  dst.set(new Uint8Array(yuvBuf, uvBase + r * rowStride, frameW),
          yRows * frameW + r * frameW);
}
pixelMap = await image.createPixelMap(dst.buffer, {
  size: { width: frameW, height: frameH },
  srcPixelFormat: 8,    // YUV_420_SP;见下方格式检测说明
});
```

**为什么正确:** Y 与 UV 现在按各自实际偏移独立寻址。当 `rowStride === frameW`(无填充)时该逻辑等价于直接建缓冲,所以**移除原 `else` 分支**——单一路径,更少边界。

**格式检测(尽力而为):** `srcPixelFormat:8` 仍假设 NV12 类 YUV_420_SP。若 `imgObj`/`component` 暴露 `pixelFormat` 或 `format` 字段,读取并选匹配常量;否则保留 8 并日志标注假设。两种 UV 排序(NV12/NV21)对检测框精度无显著影响(色度子采样不移动框中心),检测仍有效——故此项**非阻塞**。

### 5.6 帧错误处理

- `getComponent` 返回 null / `byteBuffer` 空 → 静默跳过(保留现有排水语义)。
- `createPixelMap` 抛错 → 日志 + 跳过,不中断管线。
- `detector.process` 抛错 → 同上。
- `finally` 仍释放 `imgObj` 与 `pixelMap`。

---

## 6. 自适应节流 + 进出状态机(`PersonDetector` 内部)

解决 #2(固定节流)与 #3(无去重、无"人离开"、2 秒硬复位闪烁)。

### 6.1 自适应节流

两档间隔,按当前是否有人切换:

| 状态 | 间隔 | 理由 |
|---|---|---|
| 无人(idle) | **2000ms** | 静止场景不需频繁扫,省 CPU |
| 有人(active) | **500ms** | 追踪进出/移动,避免漏检短暂经过 |

```ts
private readonly IDLE_INTERVAL_MS = 2000;
private readonly ACTIVE_INTERVAL_MS = 500;
private lastDetectAt = 0;

private currentInterval(): number {
  return this.active ? this.ACTIVE_INTERVAL_MS : this.IDLE_INTERVAL_MS;
}

// handleFrame 开头
const now = Date.now();
if (now - this.lastDetectAt < this.currentInterval()) {
  this.drain(receiver);    // 仍排水,保持接收器队列活着
  return;
}
this.lastDetectAt = now;
```

状态切换即时:`active` 一旦翻 true,下一帧立刻用 500ms 口径。无人时首次进入最多 2 秒延迟(可接受)。

### 6.2 进出状态机(修 2 秒硬复位闪烁)

```ts
private active = false;
private lastSeenAt = 0;
private readonly LEAVE_COOLDOWN_MS = 3000;   // 连续多久未见才判"离开"
```

**翻转规则(`handleFrame` 检测完拿到过滤后 `persons[]` 后):**

```
persons.length > 0:
  ├─ active === false → 翻 active=true,emit 'enter',写日志
  ├─ active === true  → emit 'update'(仅刷新 persons 快照 + bestConfidence,
  │                     不写日志、不广播——去重关键)
  └─ lastSeenAt = now(两种情况都刷新)

persons.length === 0:
  └─ active === true 且 (now - lastSeenAt) >= LEAVE_COOLDOWN_MS
        → 翻 active=false,emit 'leave',写日志
  └─ 否则:什么都不做(保持 active=true,等冷却)
```

**为什么修掉闪烁:** 人静止时每帧(500ms)都检测到,`lastSeenAt` 持续刷新,`now - lastSeenAt` 永远 < 3000,**永不误判离开**,指示灯稳定常亮。人真走后连续 3 秒(≈6 次检测)都空才翻 `active=false`。**不再有任何 `setTimeout`**——状态完全由"下次检测结果 + 时间差"驱动,可预测、可测试、无竞态。

### 6.3 事件去重(修"每秒一条、日志刷爆")

| 事件类型 | 何时触发 | 写日志? | 广播? | SEI 注入? | UI 叠加? |
|---|---|---|---|---|---|
| `enter` | 无人→有人(翻转) | ✓ | ✓ | ✓ | ✓(开始画) |
| `leave` | 有人→无人(冷却后翻转) | ✓ | ✓ | ✗(清空) | ✗(清除) |
| `update` | 有人且持续有人 | ✗ | ✗ | ✓(刷新框位置/人数) | ✓(刷新) |

**关键:`update` 不写日志、不广播,但刷新 SEI + 叠加。** 框跟着人动,但不会每 500ms 推一条消息/日志。10 秒持续在场 = 1 条 enter(离开时再 1 条 leave)。

### 6.4 `active` 与现有 `personDetected` 字段关系

- `StreamStatus.personDetected` 保留,由 `personDetector.getState().active` 填充。
- 新增 `StreamStatus.persons: DetectedPerson[]`(叠加框)与 `StreamStatus.detectionFrameSize: {w,h}`(坐标映射)与 `StreamStatus.lastEventAt: number`(可选)。

UI 可渐进升级——先继续只用 `personDetected` 显示指示灯(行为已修正),叠加框第二步加。

### 6.5 边界情况

- **检测禁用(`setEnabled(false)`):** 立即 `active=false`、清空 `persons`、若之前 active 则 emit 一次 `leave`,让 UI/SEI 干净归位。无残留 setTimeout。
- **摄像头切换:** 宿主重建检测通道后 `handleFrame` 自然恢复;`lastSeenAt` 保留,切换瞬间若之前有人不误判离开(切换很快,在冷却期内)。切换期间无新帧,状态机静止。
- **app 进后台:** 宿主已有 `pausedForBackground` 逻辑;检测器无需额外处理——无帧进来则 `handleFrame` 不被调,状态保持。

---

## 7. 资源懒加载 + 摄像头切换恢复(`CameraStreamManager`)

解决 #4(检测未开启也建通道、持续排水浪费)。核心原则:**检测通道只在 `personDetectionEnabled === true` 时创建,关闭时彻底拆掉。**

### 7.1 强不变量

```
detectionPreviewOutput !== null  ⇔  personDetectionEnabled === true  ⇔  imageReceiver !== null
```

三者强一致,任意时刻可互相推断。加 debug 断言守护(仅 `console.warn`,不抛异常避免生产崩溃):

```ts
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

### 7.2 `initPreview` 改为条件创建

替换现有 `:536-561` 无条件块:

```ts
if (this.personDetectionEnabled) {
  await this.ensureDetectionChannel(outputCapability, previewProfile);
} else {
  this.imageReceiver = null;
  this.detectionPreviewOutput = null;
  console.info(`${TAG} initPreview: detection channel skipped (personDetection disabled)`);
}
```

新增私有方法 `ensureDetectionChannel`(原 `:536-561` 逻辑搬入 + 接入 5.1 动态分辨率):

```ts
private async ensureDetectionChannel(
  outputCapability: camera.CameraOutputCapability,
  mainProfile: camera.Profile
): Promise<void> {
  try {
    const detProfile = pickDetectionProfile(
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
      this.personDetector.handleFrame(this.imageReceiver!);
    });
    console.info(`${TAG} ensureDetectionChannel: ${detW}x${detH}, surfaceId=${receiverSurfaceId}`);
  } catch (e) {
    console.warn(`${TAG} ensureDetectionChannel failed: ${(e as Error).message}`);
    this.imageReceiver = null;
    this.detectionPreviewOutput = null;
  }
}
```

`addOutput` 判断保持(已是条件判断),但现在 `detectionPreviewOutput` 只在 enabled 时非空。

### 7.3 `setPersonDetectionEnabled` 重写为生命周期管理

替换现有 `:212-224`(签名由同步改 `async`):

```ts
async setPersonDetectionEnabled(enabled: boolean): Promise<void> {
  if (this.personDetectionEnabled === enabled) return;    // 幂等
  this.personDetectionEnabled = enabled;

  if (enabled) {
    await this.personDetector.setEnabled(true);
    if (this.previewReady && !this.detectionPreviewOutput) {
      await this.attachDetectionChannel();                // 预览已在跑需重建 session
    }
    // ★ attach 失败(双输出不支持)需降级,否则破坏 §7.1 强不变量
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
  this.notifyStatus();
}
```

### 7.4 中途开/关检测 —— session 重建封装

camera session 的 output 集合在 `commitConfig` 时锁定,运行中不能直接 `addOutput`,故"预览已在跑、中途开启检测"必须走完整 begin/commit 流程:

```ts
private async attachDetectionChannel(): Promise<void> {
  if (!this.session || !this.cameraInput || !this.previewOutput || this.detectionPreviewOutput) {
    return;
  }
  const cams = this.cameraManager.getSupportedCameras();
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
}

private async detachDetectionChannel(): Promise<void> {
  if (!this.session || !this.detectionPreviewOutput) return;
  const wasRunning = this.streaming;
  try { await this.session.stop(); } catch (e) { /* ignore */ }
  try { this.detectionPreviewOutput.release(); } catch (e) { /* warn */ }
  try { this.imageReceiver?.release(); } catch (e) { /* warn */ }
  this.detectionPreviewOutput = null;
  this.imageReceiver = null;
  this.session.beginConfig();
  this.session.addInput(this.cameraInput);
  this.session.addOutput(this.previewOutput);
  if (this.videoOutput) this.session.addOutput(this.videoOutput);   // ★ 保留
  await this.session.commitConfig();
  if (wasRunning) await this.session.start();
}
```

**`videoOutput` 必须重新挂回**——推流中途开/关检测不能打断推流。

### 7.5 `switchCamera` 对齐

现有 `:1086-1097` 已会 `release()` 旧通道、`initPreview` 重建。因为 7.2 改成条件创建:
- 检测**开启**时:重建正常,新摄像头分辨率经 5.1 重新选择(前后摄 profile 可能不同)。
- 检测**关闭**时:`initPreview` 不建通道,干净。
- 切换后若检测开启但 `ensureDetectionChannel` 失败(新摄像头不支持双输出):**降级**——调 `personDetector.setEnabled(false)` 并日志告警,让 UI 反映"此摄像头不支持检测",而非假装开着。

### 7.6 资源释放闭环

现有 `release()` / `destroyStream()` 清理路径补一句:
```ts
await this.personDetector.release();
// imageReceiver / detectionPreviewOutput 的释放逻辑保持现有
```

---

## 8. 元数据 SEI 注入 + RTSP/RTMP 通知(`CameraStreamManager`)

解决 #6(打标 + RTMP 盲区)。

### 8.1 可行性(已读代码确认)

`parseAnnexBNalu`/`parseAvccNalu`(`:1148-1211`)**已逐个 NALU 路由**到 RTSP 和 RTMP,且 SEI(nal_type=6)在两种格式下都能被 `sendH264Data` 接受。故可在任意帧 NALU 流插入自定义 SEI,**无需重编码、无需新传输通道**,RTSP/RTMP 自动携带。

### 8.2 SEI 载荷格式(`user_data_unregistered`)

H.264 `user_data_unregistered` 结构:
```
nal_header(1B, 0x06) | payloadType(1B, 0x05) | payloadSize(1B+) | UUID(16B) | userData(NB)
```

**JSON 载荷(UTF-8):**
```json
{
  "v": 1,                          // schema 版本,防未来不兼容
  "t": 1719500000123,              // 检测时刻 ms 时间戳
  "ev": "enter",                   // enter|update|leave
  "n": 2,                          // 当前人数
  "best": 0.87,                    // 最高置信度
  "box": [[l,t,w,h],[l,t,w,h]]    // 归一化 0..1 的框(见 8.3)
}
```

**固定应用 UUID**(`cams` 专属,客户端靠它识别我们的 SEI):
```
UUID = "CAMSp10000000-0000-0000-0000-000000000001"(16B)
```

### 8.3 坐标归一化(关键)

检测帧分辨率动态(5.1),且可能与推流分辨率不同。**SEI 绝不传绝对像素**,一律归一化 `[0,1]`:

```ts
const box = snapshot.persons.map(p => [
  p.bounds.left   / snapshot.frameSize.width,
  p.bounds.top    / snapshot.frameSize.height,
  p.bounds.width  / snapshot.frameSize.width,
  p.bounds.height / snapshot.frameSize.height,
]);
```

客户端乘以自己显示尺寸即可画框,与检测/推流分辨率解耦。本地预览叠加(第 9 节)也用同一归一化口径。

### 8.4 注入点与节流(防刷爆带宽)

注入在 `onEncodedFrame`(`:1130`),**在 `parseAndSendNalu` 之前**插入 SEI NALU:

```ts
private onEncodedFrame(frame: EncodedFrame): void {
  const data = new Uint8Array(frame.data);

  const snapshot = this.personDetector.currentSnapshot();
  if (snapshot && this.shouldInjectSei(snapshot)) {
    const sei = this.buildDetectionSei(snapshot, frame.pts);
    this.routeNalu(sei, frame.pts, false);     // SEI 非关键帧
  }

  this.parseAndSendNalu(data, frame.pts, frame.isKeyFrame);
}
```

**注入节流:**
```ts
private lastSeiAt = 0;
private readonly SEI_INTERVAL_MS = 500;        // 与 active 节流一致

private shouldInjectSei(snapshot: DetectionSnapshot): boolean {
  const now = Date.now();
  if (snapshot.eventType === 'enter' || snapshot.eventType === 'leave') {
    return now - this.lastSeiAt >= 100;        // 状态翻转立即注入,最小 100ms 防抖
  }
  return now - this.lastSeiAt >= this.SEI_INTERVAL_MS;
}
```

带宽估算:一条 SEI ≈ UUID(16)+JSON(~80B)+封装 ≈ 100B;500ms 一次 = 200B/s,可忽略。

**`routeNalu` 抽取**(现有 `:1173-1177`/`:1203-1207` 重复逻辑):
```ts
private routeNalu(nalu: Uint8Array, pts: number, isKey: boolean): void {
  if (this.streamMode === 'rtmp' && this.rtmpPushManager) {
    this.rtmpPushManager.sendH264Data(nalu, pts);
  } else {
    this.rtspServer.sendH264Data(nalu, pts);
  }
}
```
SEI 与原 NALU 都走它,保证 RTSP/RTMP 双通道一致。

### 8.5 RTSP 广播 + RTMP 通知(修"RTMP 收不到")

**RTSP:** 现有 `rtspServer.broadcastNotification('person_detected', ...)`:1042 保留,但**只在 enter/leave 时调用**(update 不广播,与 6.3 一致)。载荷结构对齐 SEI JSON 字段。

**RTMP:** `RtmpPushManager` 目前只有 `sendH264Data`/`sendAacData`,无事件通道。**选 SEI 即通知方案**——RTMP 客户端从 SEI 解析事件,不单独发通知。零新增 API,RTSP/RTMP 走同一套元数据;要求客户端支持 SEI 解析。这统一了两条通道的事件通路——是 #6"RTMP 收不到"的根因修复(两条通道现在都靠 SEI,不再有 RTSP 独享广播)。

### 8.6 SEI 构建

```ts
private buildDetectionSei(snapshot: DetectionSnapshot, pts: number): Uint8Array {
  const json = JSON.stringify({
    v: 1, t: snapshot.timestamp,
    ev: snapshot.eventType,
    n: snapshot.persons.length,
    best: snapshot.bestConfidence,        // 复用快照已算好的值,单一来源
    box: snapshot.persons.map(p => [
      p.bounds.left   / snapshot.frameSize.width,
      p.bounds.top    / snapshot.frameSize.height,
      p.bounds.width  / snapshot.frameSize.width,
      p.bounds.height / snapshot.frameSize.height,
    ]),
  });
  const userData = new TextEncoder().encode(json);

  // [00 00 00 01] [06] [05] [len] [UUID(16)] [userData] [80]
  const seiBody = new Uint8Array(3 + 16 + userData.length + 1);
  seiBody[0] = 0x06;                               // SEI
  seiBody[1] = 0x05;                               // user_data_unregistered
  seiBody[2] = 16 + userData.length;               // payloadSize(单字节,<256)
  seiBody.set(SEI_UUID_BYTES, 3);
  seiBody.set(userData, 3 + 16);
  seiBody[seiBody.length - 1] = 0x80;              // rbsp_trailing_bits

  const nal = new Uint8Array(4 + seiBody.length);
  nal.set([0, 0, 0, 1], 0);                        // Annex-B start code
  nal.set(seiBody, 4);
  this.lastSeiAt = Date.now();
  return nal;
}
```

**payloadSize 单字节处理:** JSON <256B 场景足够(检测场景通常 <100B)。加防御断言:`if (seiBody[2] > 254) console.warn('SEI payload >254, 需多字节 size 编码')`。未来人数极多导致 JSON 超长时,按 H.264 规范扩展多字节 `0xFF` 前缀编码。

### 8.7 SEI 位置正确性

注入在 `parseAndSendNalu` **之前**(`onEncodedFrame` 开头),SEI 在同一帧 SPS/PPS/I-frame 之前发出,符合标准(解码器顺序 `SEI → VCL NALUs`)。客户端按 `pts` 配对知道 SEI 描述哪一帧。

### 8.8 边界情况

- **`update` 但 persons 几乎不变(人静止):** 仍按 500ms 注入——客户端可能随时接入需尽快拿到当前状态。带宽可忽略。
- **推流未启动(`streaming === false`):** `onEncodedFrame` 不被调,SEI 不注入;但检测器仍在跑(检测开启+预览在),enter/leave 仍写日志 + RTSP 广播(若有客户端连着)。
- **检测关闭:** `currentSnapshot()` 返回 null,不注入;已有最后帧 SEI 被后续帧冲掉,客户端很快看到无人。

---

## 9. UI 集成(`ActivityStreamScreen`)

修 #3 的 UI 呈现(指示灯闪烁 + 日志刷屏)+ #6 的本地预览画框。**最小改动现有 UI 契约**,渐进增强。

### 9.1 `StreamStatus` 扩展(向后兼容)

```ts
export interface StreamStatus {
  // ... 现有字段全部保留
  personDetected: boolean;                          // 保留,= personDetector.active
  personEvents: PersonEventLog[];                   // 类型升级(见 9.2)
  persons: DetectedPerson[];                        // ★ 新增,叠加框用
  detectionFrameSize: { width: number; height: number };  // ★ 新增,坐标映射
  lastEventAt: number;                              // ★ 新增,可选
}
```

**即便 UI 一行不改**,指示灯行为也已修好(不再闪烁),因 `personDetected` 现由真正状态机驱动。叠加框是纯增量。

### 9.2 `PersonEventLog` 升级渲染

```ts
export interface PersonEventLog {
  timestamp: number;
  type: 'enter' | 'leave';      // ★ 新增
  personCount: number;          // ★ 新增
  bestConfidence: number;
  bounds: string;               // enter 时主目标框;leave 时空
}
```

现有 `personEventMetaText`(`:411`)升级:
```ts
private personEventMetaText(evt: PersonEventLog): string {
  const time = this.formatTime(evt.timestamp);
  if (evt.type === 'leave') return `${time} · 人离开`;
  return `${time} · 检测到 ${evt.personCount} 人 · ${(evt.bestConfidence * 100).toFixed(0)}%`;
}
```

日志条目视觉区分:`enter` 红色圆点、`leave` 灰色圆点,用户一眼看出"几进几出"。

### 9.3 叠加框独立组件 `DetectionOverlay`

```ts
@Component
export struct DetectionOverlay {
  @Prop persons: DetectedPerson[];
  @Prop detectionFrameSize: { width: number; height: number };
  @Prop previewSize: { width: number; height: number };
  @Prop accentColor: ResourceColor = Color.Red;
  @Prop boxStrokeWidth: number = 3;

  build() {
    Stack() {
      ForEach(this.persons, (p: DetectedPerson, idx: number) => {
        this.PersonBox(p)
      }, (p: DetectedPerson, idx: number) => idx.toString())
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)    // ★ 不挡预览手势
  }

  @Builder PersonBox(p: DetectedPerson) { /* 坐标计算见 9.4 */ }
}
```

独立组件:隔离坐标映射;高频刷新(500ms)只重画叠加层,不触发整个 screen 重渲染。

### 9.4 坐标两步映射(检测帧 → 预览 Surface)

**步骤 1:检测帧 → 归一化 `[0,1]`**
```ts
const nx = p.bounds.left   / this.detectionFrameSize.width;
const ny = p.bounds.top    / this.detectionFrameSize.height;
const nw = p.bounds.width  / this.detectionFrameSize.width;
const nh = p.bounds.height / this.detectionFrameSize.height;
```

**步骤 2:归一化 → 预览 Surface 实际显示区(含 contain 对齐)**

预览 XComponent 尺寸 `W × H`,视频纵横比 `videoAspect = detectionFrameSize.w / h`:
```ts
const videoAspect = this.detectionFrameSize.width / this.detectionFrameSize.height;
const surfaceAspect = W / H;
let dispW, dispH, offsetX, offsetY;
if (videoAspect > surfaceAspect) {
  dispW = W;        dispH = W / videoAspect;
  offsetX = 0;      offsetY = (H - dispH) / 2;
} else {
  dispW = H * videoAspect;  dispH = H;
  offsetX = (W - dispW) / 2; offsetY = 0;
}
const x = offsetX + nx * dispW;
const y = offsetY + ny * dispH;
const w = nw * dispW;
const h = nh * dispH;
```

5.1 强制检测通道与主流同比例,故检测帧比例 = 推流帧比例,用哪个算 contain 对齐一致。

**预览 Surface 尺寸获取:** XComponent `onLoaded`/`onAreaChange` 拿实际渲染尺寸存 `@State previewSize`;若现有代码已有读取 `previewSurfaceId` surface 尺寸机制,复用。

### 9.5 叠加到预览之上

```ts
Stack() {
  XComponent({ /* 现有,不变 */ })
  // previewSize 未就绪时不渲染叠加层(首帧坐标会错),见 §10 风险行
  if (this.personDetected && this.persons.length > 0 &&
      this.previewSize.width > 0 && this.previewSize.height > 0) {
    DetectionOverlay({
      persons: this.persons,
      detectionFrameSize: this.detectionFrameSize,
      previewSize: this.previewSize,
    })
  }
}
```

`hitTestBehavior(HitTestMode.None)` 确保不挡预览现有手势(缩放/点击/切换前后摄)。

### 9.6 指示灯文案优化(可选增强)

利用 `persons.length` 和 `lastEventAt`:有人时显示 `检测到 N 人` + 进入时间;无人时显示 `未检测到人` + 上次离开时间。i18n 新增(走现有 `rstr`):`person_detected_count`("检测到 {count} 人")、`person_left_at`("上次离开: {time}")。**不改也能用**——指示灯颜色已正确反映状态。

### 9.7 检测开关 UI 微调

现有 `:984` Toggle 保留,调用处配合 async 签名:
```ts
.onChange(async (on: boolean) => {
  this.streamManager?.setPersonDetectionEnabled(on).catch((e: Error) => {
    console.error(`setPersonDetectionEnabled failed: ${e.message}`);
  });
})
```

### 9.8 关闭检测时的 UI 清理(状态驱动,无需额外逻辑)

`setPersonDetectionEnabled(false)` → emit `leave` → `persons=[]`、`personDetected=false` → 叠加层消失、指示灯转灰、日志多一条"人离开"。

---

## 10. 风险与未决项

| 项 | 风险 | 缓解 |
|---|---|---|
| `PERSON_LABEL_IDS = {13,8,5}` | 设备 SDK 实际 ID 可能不同 | 首次检测日志打印完整 `(labelId, score)` 对,真机校验;常量化,单点调优 |
| `srcPixelFormat:8` 假设 NV12 | 部分设备输出 NV21/其他 | 尽力读 `component.pixelFormat`;NV12/NV21 对检测框精度无显著影响,非阻塞 |
| SEI `payloadSize` 单字节 | 极端多人时 JSON >254B | 加防御断言 + warn 日志;未来按 H.264 规范扩展多字节编码 |
| 中途开关检测重建 session | 短暂中断预览/推流 | 保留 `videoOutput` 重挂;`wasRunning` 恢复 session.start() |
| 新摄像头不支持双输出 | 检测开启但收不到帧 | 降级:`setEnabled(false)` + 日志告警 + UI 反映 |
| 客户端不支持 SEI 解析 | RTMP 客户端收不到事件 | 文档说明 SEI 协议;RTSP 仍保留 `broadcastNotification` 作补充通道 |
| 预览 Surface 尺寸未就绪时叠加框 | 首帧叠加框位置错 | `previewSize` 未就绪时不渲染叠加层(条件判断) |

## 11. 不在本设计范围(YAGNI)

明示排除,避免范围蔓延:
- **ROI 区域过滤** —— 用置信度阈值 + 最小框面积替代。
- **灵敏度 UI 设置项** —— 参数常量化,未来需要再开放。
- **截图/录像存盘** —— 改为流上打标(SEI + 本地叠加)。
- **多人轨迹追踪(ReID)** —— 当前只统计瞬时人数,不做跨帧身份关联。
- **检测模型替换/升级** —— 继续用 CoreVisionKit `ObjectDetector`,不引入第三方模型。

---

## 附录 A:文件改动清单

| 文件 | 改动 |
|---|---|
| `surveillance/cams/src/main/ets/utils/PersonDetector.ets` | **新增** —— 检测管线、节流、状态机、事件产出 |
| `surveillance/cams/src/main/ets/utils/CameraStreamManager.ets` | 改 —— 检测通道懒加载、session 重建、SEI 注入、事件转发;移除内联检测逻辑 |
| `surveillance/cams/src/main/ets/components/ActivityStreamScreen.ets` | 改 —— `StreamStatus` 消费升级、新增 `DetectionOverlay` 叠加、事件列表渲染 |
| `surveillance/cams/src/main/ets/components/DetectionOverlay.ets` | **新增** —— 叠加框独立组件 |
| i18n 资源(`resources/.../element/string.json`) | 可选 —— 新增 `person_detected_count` / `person_left_at` |

## 附录 B:验证清单(实现后)

- [ ] 检测开启 + 预览在跑 → 检测通道建立,叠加框出现
- [ ] 检测关闭 → 通道拆除,叠加层消失,无残留回调
- [ ] 人静止站在画面中 30 秒 → 指示灯稳定常亮,日志只有 1 条 enter(无重复)
- [ ] 人离开 → 3 秒后 1 条 leave,指示灯转灰
- [ ] 多人 → 叠加框数量 = 人数,日志 `personCount` 正确
- [ ] 快速进出(每秒一次) → 仅产生对应 enter/leave,无中间 update 入日志
- [ ] 切换前后摄(检测开启)→ 检测通道重建,分辨率按新摄像头重选,状态机不误判离开
- [ ] 推流中开关检测 → 推流不中断,SEI 随帧注入/停止
- [ ] RTSP 客户端 → 收到 `person_detected` 广播 + SEI
- [ ] RTMP 客户端 → 收到 SEI(无广播但能解析事件)
- [ ] 检测未开启时 → `onDetectionFrame`/排水回调完全不触发(无 CPU 消耗)
- [ ] 首次检测日志 → 打印 `(labelId, score)` 对,校验 `PERSON_LABEL_IDS`
