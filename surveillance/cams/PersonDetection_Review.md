# 人形侦测功能代码 Review — 问题与风险

> 审查范围: `surveillance/cams` 模块人形侦测功能全部代码
> 审查日期: 2026-07-27

---

## 问题与风险清单

### 1. `PERSON_LABEL_IDS` 硬编码且未验证 (中风险)

**文件**: `src/main/ets/utils/PersonDetector.ets:18`

```typescript
export const PERSON_LABEL_IDS: ReadonlySet<number> = new Set([13, 8, 5]);
```

**描述**: 这三个 label ID 来自上一版实现,未在当前设备 SDK 上验证。若设备模型的标签映射不同,所有人都会被 `filterPersons` 过滤掉,功能静默失效。代码中已有 `firstDetectionLogged` 打印首次原始 label/score 对,但仅是日志,没有运行时自适应。

**建议**: 真机首测时确认 label ID;或改用 SDK 提供的 label 名称匹配(若 API 支持)。

---

### 2. `yuvToPixelMap` 中 `dst` buffer 大小计算用整数除法 (低风险)

**文件**: `src/main/ets/utils/PersonDetector.ets:426`

```typescript
const dst = new Uint8Array(frameW * frameH * 3 / 2);
```

**描述**: 若 `frameW * frameH` 为奇数(理论上不应发生),`3/2` 会截断,导致 buffer 末尾少 1 字节。实际相机分辨率均为偶数,影响极小。

**建议**: 可加 `Math.ceil` 防御,或断言 `frameW * frameH` 为偶数。

---

### 3. `personDetected` legacy 字段冗余 (代码异味)

**文件**: `src/main/ets/utils/CameraStreamManager.ets:70`

```typescript
private personDetected: boolean = false;  // legacy write-only
```

**描述**: 注释标明 write-only,实际读取一律走 `buildStatus` 里的 `detState.active`。此字段已无实际用途。

**建议**: 删除该字段及其所有赋值语句。

---

### 4. SEI payload size 单字节限制 (低风险)

**文件**: `src/main/ets/utils/PersonDetector.ets:177-179`

```typescript
if (payloadSize > 254) {
  console.warn(...);
}
```

**描述**: 超过 254 字节只 warn 不处理,`nal[2] = payloadSize` 会溢出截断,导致 SEI NALU 损坏。检测场景 JSON 通常 <100B,但若同时检测到多人(box 数组膨胀),理论可超。

**建议**: 超限时不注入;或实现 H.264 多字节 payload size 编码(`0xFF` 前缀链)。

---

### 5. `DetectionOverlay` 中 `computeBoxRect` 被重复调用 (性能微小浪费)

**文件**: `src/main/ets/components/DetectionOverlay.ets:30-34`

```typescript
.width(this.computeBoxRect(p)?.w ?? 0)
.height(this.computeBoxRect(p)?.h ?? 0)
.position({
  x: this.computeBoxRect(p)?.x ?? 0,
  y: this.computeBoxRect(p)?.y ?? 0,
})
```

**描述**: 每个 box 调用 `computeBoxRect` 4 次(宽、高、x、y)。人数通常很少影响有限,但属于不必要的重复计算。

**建议**: 考虑用 `@Local` 缓存或提取为 `@Builder` 参数传递。

---

### 6. `if (true)` 包裹检测卡片 (代码异味)

**文件**: `src/main/ets/components/ActivityStreamScreen.ets:1020`

```typescript
if (true) {
  Column() { ... }
}
```

**描述**: `if (true)` 无意义,疑似调试残留。

**建议**: 去掉条件,或改为有意义的条件(如 `if (this.personDetectionEnabled || this.personEvents.length > 0)`)。

---

### 7. `attachDetectionChannel` 重建 session 时潜在 output 遗漏 (低风险)

**文件**: `src/main/ets/utils/CameraStreamManager.ets:1000-1004`

**描述**: `attachDetectionChannel` 在 `beginConfig` 后手动重新 `addInput` + `addOutput(preview)` + `addOutput(videoOutput)` + `addOutput(detection)`。如果 session 上未来增加其他 output(如 audio),会被遗漏。当前架构只有 preview + video + detection,暂时没问题。

**建议**: 若未来扩展 session output,需同步更新此处;或考虑收集现有 output 列表后统一 re-add。

---

### 8. 事件日志 `pushLog` 只记录第一个人的 bounds (信息不完整)

**文件**: `src/main/ets/utils/PersonDetector.ets:410-411`

```typescript
bounds: type === 'enter' && persons.length > 0
  ? `(${persons[0].bounds.left},${persons[0].bounds.top}),${persons[0].bounds.width}x${persons[0].bounds.height}`
  : '',
```

**描述**: 多人时只记录 `persons[0]` 的位置,丢失其他人信息。UI 日志展示场景可接受,但用于回溯分析时不完整。

**建议**: 如需完整记录,可改为 JSON 数组或拼接所有人框坐标。

---

## 测试覆盖缺口

| 函数 | 当前状态 | 建议 |
|---|---|---|
| `filterPersons` | 充分覆盖 | — |
| `decideTransition` | 充分覆盖 | — |
| `buildSeiPayload` | **无测试** | 补充单测:验证 NALU 头字节(0x06/0x05)、UUID 字节、trailing bit(0x80)、size 一致性、JSON 内容正确性 |
| `normalizeBox` | **无测试** | 补充边界用例:frameSize 为 0 的除零保护、正常归一化值 |
| `computeBoxRect` | **无测试** | 补充测试:contain 对齐两种分支(videoAspect > surfaceAspect / ≤)、尺寸未就绪返回 null |
