# 舒尔特表格子颜色取色逻辑技术文档

## 0. 文档信息

| 项 | 内容 |
|---|---|
| 应用 | `games/memorygame`（记忆力 / 注意力训练游戏集） |
| 页面 | 舒尔特表（Schulte Table） |
| 源文件 | `games/memorygame/src/main/ets/pages/SchultzTablesPage.ets` |
| 入口 | `MainPage.ets` 游戏 id `22` → `pages/SchultzTablesPage` |
| 核对日期 | 2026-10-18 |
| 行号基准 | 上述日期时的 `main` 分支版本，后续改动可能导致行号漂移 |

### 一句话结论

格子的颜色**不是按格子位置随机，也不是逐格独立随机**。它来自一个固定的 10 色盘：先把色盘洗牌，再按 `color = shuffledColors[(num - 1) % 10]` 绑定到数字上，最后把 48 个带色数字随机摆进 6×8 网格。因此同一关内颜色只由数字决定，且 `n、n+10、n+20、n+30、n+40` 这组数字的颜色必然相同；点击后色相不变，只把背景改为同色 30% 透明度并加绿框。

---

## 1. 相关符号索引

| 符号 | 位置 | 作用 |
|---|---|---|
| `TOTAL_NUMBERS` | `SchultzTablesPage.ets:5` | 数字总数，固定 48 |
| `COLS` | `SchultzTablesPage.ets:6` | 列数常量，**当前未被使用**（列模板在 `:520` 硬编码为 6 列） |
| `GAME_DURATION_MS` | `SchultzTablesPage.ets:7` | 单局总时长 50 000 ms（跨关卡连续计时） |
| `CELL_COLORS` | `SchultzTablesPage.ets:9-20` | 10 色盘常量 |
| `NumberElement` | `SchultzTablesPage.ets:24-28` | 格子数据：`num` / `color` / `isClicked` |
| `shuffleColors()` | `SchultzTablesPage.ets:32-41` | 对色盘副本做 Fisher-Yates 洗牌 |
| `generateElements()` | `SchultzTablesPage.ets:43-61` | 生成 48 个数字、绑定颜色并打乱位置 |
| `hexWithAlpha()` | `SchultzTablesPage.ets:69-74` | 把 `#RRGGBB` 转成 `rgba(r,g,b,a)` |
| `NumberCell.bgColor()` | `SchultzTablesPage.ets:86-89` | 计算格子背景色 |
| `NumberCell.cellBorderColor()` | `SchultzTablesPage.ets:91-95` | 计算格子边框色 |
| `NumberCell.textColor()` | `SchultzTablesPage.ets:97-99` | 计算数字文字色 |
| `startGame()` | `SchultzTablesPage.ets:314-326` | 整局开始：重置关卡/生命/计时并生成格子 |
| `startLevel()` | `SchultzTablesPage.ets:328-332` | 单个关卡重开：重新生成格子与颜色 |
| `onNumberTapped()` | `SchultzTablesPage.ets:335-379` | 点击判定，触发颜色状态变化 |
| 网格 `ForEach` | `SchultzTablesPage.ets:503-519` | 渲染 48 个 `NumberCell`，key 为 `${level}_${num}` |

---

## 2. 总体数据流

```
CELL_COLORS（10 个固定色值常量，:9-20）
        │
        │ shuffleColors()：Fisher-Yates 洗牌（:32-41）
        ▼
shuffledColors[10]（本关的随机色序）
        │
        │ generateElements()：
        │   num = i + 1
        │   color = shuffledColors[(num - 1) % 10]   （:43-51）
        ▼
48 个 { num, color, isClicked }，此时按数字 1→48 顺序排列，
颜色已与数字绑定
        │
        │ 对整个数组再做一次 Fisher-Yates（:53-59）
        ▼
elements[48]：数字及其颜色被随机分配到 6×8 网格的各个位置
        │
        │ ForEach → NumberCell(@Prop color)
        ▼
渲染期按 isClicked / showWrongFeedback 计算
背景色、边框色、文字色、缩放（:86-131）
```

关键点：**位置洗牌发生在颜色绑定之后，所以颜色跟着数字走，而不跟着格子坐标走。**

---

## 3. 色盘定义

`SchultzTablesPage.ets:9-20`：

```ts
const CELL_COLORS: string[] = [
  '#E91E63', // Pink
  '#9C27B0', // Purple
  '#3F51B5', // Indigo
  '#2196F3', // Blue
  '#00BCD4', // Cyan
  '#4CAF50', // Green
  '#FFEB3B', // Yellow
  '#FF9800', // Orange
  '#FF5722', // Deep Orange
  '#795548', // Brown
];
```

| 槽位（洗牌前） | 名称 | HEX | RGB |
|---|---|---|---|
| 0 | Pink | `#E91E63` | 233, 30, 99 |
| 1 | Purple | `#9C27B0` | 156, 39, 176 |
| 2 | Indigo | `#3F51B5` | 63, 81, 181 |
| 3 | Blue | `#2196F3` | 33, 150, 243 |
| 4 | Cyan | `#00BCD4` | 0, 188, 212 |
| 5 | Green | `#4CAF50` | 76, 175, 80 |
| 6 | Yellow | `#FFEB3B` | 255, 235, 59 |
| 7 | Orange | `#FF9800` | 255, 152, 0 |
| 8 | Deep Orange | `#FF5722` | 255, 87, 34 |
| 9 | Brown | `#795548` | 121, 85, 72 |

约束与特征：

- 全部为**不透明**的 7 字符 `#RRGGBB`，色盘本身不含 alpha。
- 这批颜色接近 Material Design 500 级别的饱和色，不含明度分层。
- 色盘长度固定为 10；取色公式对长度做了取模，因此修改色盘长度会改变周期结构（见 §10）。
- `NumberCell` 的默认色 `#2196F3`（`:81`）只是兜底值，实际渲染时总会传入 `element.color`。

---

## 4. 取色算法

### 4.1 第一步：洗牌色盘

`SchultzTablesPage.ets:32-41`：

```ts
function shuffleColors(): string[] {
  const arr = [...CELL_COLORS];
  for (let i = arr.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    const tmp = arr[i];
    arr[i] = arr[j];
    arr[j] = tmp;
  }
  return arr;
}
```

- 使用 `[...CELL_COLORS]` 复制数组，**不会修改常量本身**，因此每次调用都从同一基准色盘出发。
- 标准 Fisher-Yates（倒序遍历、`j ∈ [0, i]`），10 个元素的 10! 种排列等概率。
- 随机源是 `Math.random()`，不设种子，因此每个关卡的颜色顺序不可复现。
- 该函数只决定“色盘槽位 i 对应哪个色相”，与网格位置无关。

### 4.2 第二步：数字 → 颜色绑定

`SchultzTablesPage.ets:43-52`：

```ts
function generateElements(): NumberElement[] {
  const colors = shuffleColors();
  const elements: NumberElement[] = [];
  for (let i = 0; i < TOTAL_NUMBERS; i++) {
    elements.push({
      num: i + 1,
      color: colors[i % colors.length],
      isClicked: false,
    });
  }
  // ...
}
```

用 `num` 表示时，绑定关系为：

```
color(num) = shuffledColors[(num - 1) mod 10]
```

由于 `i` 从 0 到 47，颜色按数字顺序循环使用 10 色盘，形成 10 个固定的“等价类”：

| 色盘槽位 `k` | 使用该槽位的数字 | 出现次数 |
|---|---|---|
| 0 | 1, 11, 21, 31, 41 | 5 |
| 1 | 2, 12, 22, 32, 42 | 5 |
| 2 | 3, 13, 23, 33, 43 | 5 |
| 3 | 4, 14, 24, 34, 44 | 5 |
| 4 | 5, 15, 25, 35, 45 | 5 |
| 5 | 6, 16, 26, 36, 46 | 5 |
| 6 | 7, 17, 27, 37, 47 | 5 |
| 7 | 8, 18, 28, 38, 48 | 5 |
| 8 | 9, 19, 29, 39 | 4 |
| 9 | 10, 20, 30, 40 | 4 |

要点：

- **槽位号与具体色相无关**：`k=0` 这一组到底显示粉色还是棕色，取决于本关 `shuffleColors()` 的结果。因此“数字 1 永远是什么颜色”不成立。
- **等价类本身是固定的**：无论色盘怎么洗，`1、11、21、31、41` 永远同色；`2、12、22、32、42` 永远同色，以此类推。这是由取模公式决定的结构性不变量。
- 颜色分布：前 8 组各 5 个数字，后 2 组各 4 个数字，合计 `8×5 + 2×4 = 48`。所有 10 种颜色必定全部出现。
- 每个数字取到任意颜色的**边际概率**都是 1/10（因为色盘洗牌均匀），但同一关内不同数字的颜色**并不独立**（相差 10 的数字完全相关）。

### 4.3 第三步：打乱网格位置

`SchultzTablesPage.ets:53-59`：

```ts
  // Fisher-Yates shuffle
  for (let i = elements.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    const tmp = elements[i];
    elements[i] = elements[j];
    elements[j] = tmp;
  }
  return elements;
```

- 打乱的是 `elements` 数组顺序，`Grid` 按数组顺序逐个填充 6 列网格（`:503-525`），因此第 `p` 个位置放哪个数字是均匀随机的。
- `color` 是 `NumberElement` 的字段，会随对象一起移动，**不会按位置重新取色**。
- 结果是：网格上不存在任何空间颜色规律（无渐变、无对称、无行列规律）；颜色只泄露数字本身的信息。

### 4.4 随机性总结

| 属性 | 结论 |
|---|---|
| 位置随机 | 48 个位置上的数字为均匀随机排列 |
| 数字取色边际分布 | 每个数字 1/10 均匀取到 10 色之一 |
| 数字间颜色相关性 | `color(n) ≡ color(n+10) ≡ color(n+20) …`，强相关 |
| 每关是否可复现 | 否，无随机种子 |
| 色盘常量是否被修改 | 否，每次洗牌基于副本 |

---

## 5. 颜色的生命周期

颜色在以下时机重新生成（均通过 `generateElements()`）：

| 触发事件 | 调用链 | 是否重新取色 | 说明 |
|---|---|---|---|
| 进入页面 | `aboutToAppear()` → `startGame()` | 是 | 关卡重置为 1，生命 3，计时 50s |
| 通关一个关卡（1→48 全部点完） | `:352-359` → 500 ms 后 `startLevel()` | 是 | `level + 1`，`currentNumber` 回到 1，**剩余时间延续** |
| 点错且仍有生命 | `:364-377` → 800 ms 后 `startLevel()` | 是 | 生命 -1，`currentNumber` 回到 1，**剩余时间延续** |
| 点错且生命耗尽 | `:369-374` | 否 | 直接 `isGameOver = true` |
| 计时归零 | `:304-309` | 否 | 游戏结束 |
| 暂停 / 继续 | `pauseGame()` / `resumeGame()` | 否 | 仅停/启计时器，格子与颜色保持不变 |
| 结算页“再玩一次” | `startGame()` | 是 | 关卡、生命、计时全部重置 |

补充：

- 同一关卡内（包括暂停、点击格子、错误反馈窗口内），色盘与布局都**不会**变化；已点击格子的颜色字段也不变，只是渲染时按 `isClicked` 换算法。
- `ForEach` 的 key 是 `${this.level}_${el.num}`（`:517`）。关卡号变化时 key 全部失效，网格会整体重建；同一关内 key 稳定，只更新 `@Prop`。注意通关瞬间 `level` 先自增、500 ms 后才重新生成元素（`:354` 与 `:355-359`），这段窗口内 key 已变化但数据仍是旧的，视觉上无影响。
- 计分只与关卡数有关（`calcScore()`，`:418-420`），与颜色无关。

---

## 6. 渲染期颜色计算

颜色字段只是“基色”，最终样式由 `NumberCell` 根据三个状态量计算：`isClicked`、`showWrongFeedback`、`color`。

### 6.1 状态与优先级

| 优先级 | 条件 | 背景 | 边框 | 文字 | 缩放 |
|---|---|---|---|---|---|
| 1 | `isClicked === true` | 基色 30% 透明 | 2 px `#4CAF50`（绿） | `#9E9E9E`（灰） | 0.82 |
| 2 | `showWrongFeedback === true`（且未点击） | 基色实心 | 2 px `#F44336`（红） | `#FFFFFF` | 1.0 |
| 3 | 默认（未点击、无错误反馈） | 基色实心 | 0 px，透明 | `#FFFFFF` | 1.0 |

`cellBorderColor()` 先判断 `isClicked`（`:91-95`），所以已点击格子即使处于错误反馈窗口也保持绿框；但 `showWrongFeedback` 由父组件传入时已排除已点击格子（`:512`），两条逻辑互相印证。

### 6.2 背景色

`SchultzTablesPage.ets:86-89`：

```ts
private bgColor(): string {
  if (this.isClicked) return hexWithAlpha(this.color, 0.3);
  return this.color;
}
```

`hexWithAlpha()`（`:69-74`）：

```ts
function hexWithAlpha(hex: string, alpha: number): string {
  const r = parseInt(hex.slice(1, 3), 16);
  const g = parseInt(hex.slice(3, 5), 16);
  const b = parseInt(hex.slice(5, 7), 16);
  return `rgba(${r},${g},${b},${alpha})`;
}
```

- 仅支持 7 字符 `#RRGGBB`，不做格式校验；若色盘改成 3 位缩写或 8 位带 alpha，会解析出错误结果。
- 点击后色相完全不变，只是 alpha 从 1 降到 0.3。
- 半透明背景会与页面底色 `#E5F6FE`（`:528`，网格自身无背景）叠加，按 8 位 sRGB 通道线性混合 `0.3 × C + 0.7 × bg` 估算，实际观感如下（真实渲染受色彩管理影响，可能有 ±1～2 的通道差异）：

| 基色 | 点击后 `rgba` | 叠加 `#E5F6FE` 后约等于 |
|---|---|---|
| `#E91E63` Pink | `rgba(233,30,99,0.3)` | `#E6B5CF` |
| `#9C27B0` Purple | `rgba(156,39,176,0.3)` | `#CFB8E7` |
| `#3F51B5` Indigo | `rgba(63,81,181,0.3)` | `#B3C5E8` |
| `#2196F3` Blue | `rgba(33,150,243,0.3)` | `#AAD9FB` |
| `#00BCD4` Cyan | `rgba(0,188,212,0.3)` | `#A0E5F1` |
| `#4CAF50` Green | `rgba(76,175,80,0.3)` | `#B7E1CA` |
| `#FFEB3B` Yellow | `rgba(255,235,59,0.3)` | `#EDF3C3` |
| `#FF9800` Orange | `rgba(255,152,0,0.3)` | `#EDDAB2` |
| `#FF5722` Deep Orange | `rgba(255,87,34,0.3)` | `#EDC6BC` |
| `#795548` Brown | `rgba(121,85,72,0.3)` | `#C5C6C7` |

> 因为依赖页面底色，一旦把 `#E5F6FE` 改成深色背景，所有“已点击”格子的实际观感都会显著变深，而代码中的 alpha 常量不会自动适配。

### 6.3 边框

`SchultzTablesPage.ets:91-95`、`:108-111`：

```ts
private cellBorderColor(): string {
  if (this.isClicked) return '#4CAF50';
  if (this.showWrongFeedback) return '#F44336';
  return 'transparent';
}
```

```ts
.border({
  width: this.isClicked || this.showWrongFeedback ? 2 : 0,
  color: this.cellBorderColor()
})
```

- 绿色 `#4CAF50` 同时被用作进度条安全色（`:413`）和暂停页“继续”按钮色（`:163`），属于复用而非统一语义色板。
- 红色 `#F44336` 同时用于生命值、倒计时告警、错误反馈、退出按钮。
- 边框颜色在错误反馈时**应用到所有未点击格子**，而不是仅被点错的那一格（详见 §6.6）。

### 6.4 文字色

`SchultzTablesPage.ets:97-99`：

```ts
private textColor(): string {
  return this.isClicked ? '#9E9E9E' : '#FFFFFF';
}
```

- 未点击统一白字；已点击改为中灰，弱化已完成的数字。
- 字体固定 `16`、`FontWeight.Bold`（`:119-121`），不随色相调整。黄色格子配白字可读性极差（见 §7）。
- 文字颜色与 `showWrongFeedback` 无关：错误反馈期间文字仍为白色。

### 6.5 缩放与动画

`SchultzTablesPage.ets:113-117`：

```ts
.scale({
  x: this.isClicked ? 0.82 : 1.0,
  y: this.isClicked ? 0.82 : 1.0
})
.animation({ duration: 150, curve: Curve.EaseOut })
```

- 点击正确后格子缩小到 0.82，150 ms `EaseOut`；背景与边框使用同一时长和曲线（`:112`）。
- 缩放是点击态除了颜色之外的第二重反馈，也是颜色对比度不足时的兜底线索。

### 6.6 错误反馈的全局行为

`showWrongFeedback` 是页面级 `@State`（`:275`），不是单格状态：

- 点错时任一格子触发 `showWrongFeedback = true`（`:363`），800 ms 后归位（`:365-377`）。
- 传入每个格子时计算为 `this.showWrongFeedback && !el.isClicked`（`:512`），因此**所有尚未点击的格子**同时出现 2 px 红框，已点击格子不受影响。
- 同时“找到: N”区域背景变为 `rgba(244,67,54,0.08)`（`:499`），作为整盘提示的一部分。
- 800 ms 内的重复错误点击会清除并重设定时器（`:364`），相当于去抖：一次只扣一条命。
- 若在 800 ms 窗口内点对了下一个数字，该格子会先正常变为点击态，但窗口结束时的定时器**不会因这次正确点击而取消**，仍会执行扣命并 `startLevel()` 重开本关（`:365-376`）。也就是说正确点击无法撤销已经触发的错误惩罚。

---

## 7. 对比度与可访问性

计算方法：WCAG 2.x 相对亮度公式，sRGB 通道先线性化，再按 `0.2126R + 0.7152G + 0.0722B` 加权。文字为 16 px 粗体，未达到 WCAG“大文本”标准（粗体需 ≥ 18.66 px），因此 AA 正常文本门槛为 **4.5:1**。

### 7.1 未点击：白字 on 实心基色

| 基色 | 白字对比度 | AA 4.5:1 | AA 大文本 3:1 |
|---|---|---|---|
| Pink `#E91E63` | 4.35 | 不通过 | 通过 |
| Purple `#9C27B0` | 6.30 | 通过 | 通过 |
| Indigo `#3F51B5` | 6.87 | 通过 | 通过 |
| Blue `#2196F3` | 3.12 | 不通过 | 通过 |
| Cyan `#00BCD4` | 2.30 | 不通过 | 不通过 |
| Green `#4CAF50` | 2.78 | 不通过 | 不通过 |
| Yellow `#FFEB3B` | 1.22 | 不通过 | 不通过 |
| Orange `#FF9800` | 2.16 | 不通过 | 不通过 |
| Deep Orange `#FF5722` | 3.16 | 不通过 | 通过 |
| Brown `#795548` | 6.55 | 通过 | 通过 |

结论：10 色中有 **7 色**达不到白字 4.5:1；其中 Cyan、Green、Yellow、Orange 连 3:1 都达不到。**黄底白字（1.22:1）几乎不可读**，是最严重的一档。相对更安全的只有 Purple、Indigo、Brown，以及边际上的 Pink。

### 7.2 已点击：灰字 `#9E9E9E` on 30% 浅色底

| 点击后背景（估算） | 灰字对比度 |
|---|---|
| `#E6B5CF` | 1.52 |
| `#CFB8E7` | 1.49 |
| `#B3C5E8` | 1.54 |
| `#AAD9FB` | 1.79 |
| `#A0E5F1` | 1.91 |
| `#B7E1CA` | 1.87 |
| `#EDF3C3` | 2.32 |
| `#EDDAB2` | 1.95 |
| `#EDC6BC` | 1.71 |
| `#C5C6C7` | 1.57 |

全部落在 1.49～2.32，低于 3:1。作为“已完成”的弱化样式可以理解，但此时数字本身基本不可再读，玩家只能依靠绿框和 0.82 缩放确认状态，而不是数字内容。

### 7.3 颜色作为信号

- 正确 / 错误分别用绿框与红框区分。红绿色觉异常用户可能难以区分两者，但缩放（正确时）与整盘红框（错误时）提供了非颜色的辅助线索，功能性影响有限。
- 格子基色本身不承载游戏规则（数字才是规则），因此色觉差异不会直接导致无法游戏；但色相差距较小的组合（Pink/Deep Orange、Blue/Cyan、Green/Cyan）在快速扫视时辨识度较低。
- 颜色重复（每 10 个数字一轮）会让“颜色”成为潜在的记忆线索而非纯干扰，见 §10。

---

## 8. 颜色相关不变量

在任意关卡、任意时刻，以下性质恒成立：

1. **纯函数性**：同一关内 `color` 只由 `num` 决定，与网格坐标、点击顺序、当前进度、计时无关。
2. **周期 10**：`color(n) = color(n + 10) = color(n + 20) = …`（只要不超过 48）。
3. **位置独立**：网格位置由独立的 Fisher-Yates 决定，与颜色无关；颜色不会因布局打乱而改变。
4. **每关重置**：色盘洗牌发生在每个关卡生成时，关卡之间没有颜色连续性；同一关卡内保持不变。
5. **点击不改色相**：点击只改变 alpha、边框、文字色和缩放，`NumberElement.color` 字段本身不被修改。
6. **错误反馈不改色相**：红框是叠加的边框状态，不改变背景基色。
7. **颜色集合恒定**：无论洗牌结果如何，本关 10 种颜色全部出现，每色出现 4 或 5 次。

可用以下断言在不启动应用的情况下校验算法（伪代码）：

```
for level in 1..N:
    elements = generateElements()
    assert elements.length == 48
    assert count(elements) == 48
    for each e in elements:
        assert e.color == elements_by_num[((e.num - 1) % 10)].color
    counts = group_by_color(elements).size()
    assert counts has 10 entries
    assert counts == 8 个 5 + 2 个 4
```

---

## 9. 颜色分配的统计特征

- 每个数字的颜色边际分布为 10 色均匀（1/10）。
- 48 个格子中，颜色的期望计数为 4.8；实际结构固定为 8 色 × 5 次 + 2 色 × 4 次，不是多项分布。
- 同一行 / 同一列出现重复颜色的概率较高（48 个格子仅 10 色），但无结构性规律。
- 色盘洗牌与位置洗牌是两次独立的 Fisher-Yates 调用，互不耦合。
- 若把色盘长度从 10 改为 `K`，周期会变为 `K`；当 `K` 不整除 48 时，末尾颜色出现次数不均；`K > 48` 时多余颜色不会出现（被取模跳过）。`K = 0` 会导致 `colors[i % 0]` 为 `undefined`，需避免。

---

## 10. 已知问题与风险

| # | 问题 | 说明 | 影响 |
|---|---|---|---|
| 1 | 颜色与数字存在每 10 一循环的强相关 | `n` 与 `n+10` 必同色，颜色等价类固定 | 玩家若记住本关“残差类 → 色相”的 10 组对应关系，可把颜色当作辅助定位线索，削弱“视觉干扰”的设计意图；也让颜色不具备唯一标识能力 |
| 2 | 黄底白字对比度 1.22:1 | 黄色 `#FFEB3B` 配 `#FFFFFF` | 数字几乎不可读；Cyan/Green/Orange 同样低于 3:1 |
| 3 | 已点击文字对比度 1.49～2.32 | `#9E9E9E` on 30% 浅色底 | 完成态数字不可读；状态识别依赖边框与缩放 |
| 4 | 错误反馈是全局红框 | `showWrongFeedback` 为页面级布尔 | 点错时所有未点击格子一起变红，无法指出究竟点错了哪个，且视觉噪声大 |
| 5 | 正确点击无法取消错误惩罚 | 800 ms 定时器未在正确点击时清除 | 反馈窗口内点对数字仍会扣命并重开本关，行为可能反直觉 |
| 6 | 点击态依赖页面底色 | `rgba(...,0.3)` 叠在 `#E5F6FE` 上 | 改背景色或做深色模式时，点击态观感随之变化，缺少自适应 |
| 7 | `hexWithAlpha` 无格式校验 | 仅按固定下标截取 `#RRGGBB` | 色盘若改成 3 位/8 位色值会静默解析错误 |
| 8 | `COLS` 常量未使用 | 列数在 `:520` 硬编码 6 列 | 修改常量不会改变布局，易产生误解 |
| 9 | 颜色不参与存档/统计 | 无持久化 | 关卡颜色不可复现，无法回放或分享同一布局 |
| 10 | 色盘未做色觉/对比度适配 | 固定 10 色、固定白字 | 可访问性不足，见 §7 |

---

## 11. 修改指引

### 11.1 只换色盘

直接替换 `CELL_COLORS` 数组即可，取色与布局逻辑无需改动。若希望保持“每 10 个数字一轮”的节奏，保持长度为 10；若要减少黄色类低对比颜色，建议同时检查 §7 的对比度表。

### 11.2 改成真正的逐格独立随机

当前结构刻意让颜色绑定数字；若目标是纯视觉噪声、避免数字间颜色关联，可在生成每个元素时独立取色：

```ts
for (let i = 0; i < TOTAL_NUMBERS; i++) {
  elements.push({
    num: i + 1,
    color: CELL_COLORS[Math.floor(Math.random() * CELL_COLORS.length)],
    isClicked: false,
  });
}
```

这样 `color(n+10) = color(n)` 的概率降为 1/10，但不再保证 10 种颜色全部出现，也可能出现大面积同色聚集。若需要“每色出现次数尽量均匀且互不关联”，应先构造 48 个槽位（8 色 × 5 + 2 色 × 4），再独立洗牌分配，而不是按数字取模。

### 11.3 提升可读性

- 按基色亮度选择文字色：黄色、Cyan、Orange、Green 等浅色用深色文字（如 `#212121`），Purple、Indigo、Brown 等深色继续用白字。
- 或整体改用 600/700 级别的深色盘，使白字对比度稳定在 4.5:1 以上。
- 已点击态可提高文字对比度（如 `#616161`）或保留原文字色只降背景饱和，避免完成态完全不可读。

### 11.4 把错误反馈收敛到具体格子

将页面级 `showWrongFeedback: boolean` 改为 `wrongNumber: number`（或 `Set<number>`），只给被点错的格子加红框；这样既准确又降低整盘闪烁。

### 11.5 让正确点击取消错误惩罚

在正确点击分支中清除 `wrongFeedbackId` 并把 `showWrongFeedback` 置回 `false`，或在定时器回调中检查 `currentNumber` 是否已变化，避免“点对仍扣命”。

---

## 12. 关键代码摘录

### 12.1 色盘与数据模型（`:5-28`）

```ts
const TOTAL_NUMBERS = 48;
const COLS = 6;
const GAME_DURATION_MS = 50000;

const CELL_COLORS: string[] = [
  '#E91E63', // Pink
  '#9C27B0', // Purple
  '#3F51B5', // Indigo
  '#2196F3', // Blue
  '#00BCD4', // Cyan
  '#4CAF50', // Green
  '#FFEB3B', // Yellow
  '#FF9800', // Orange
  '#FF5722', // Deep Orange
  '#795548', // Brown
];

interface NumberElement {
  num: number;
  color: string;
  isClicked: boolean;
}
```

### 12.2 取色与布局（`:32-61`）

```ts
function shuffleColors(): string[] {
  const arr = [...CELL_COLORS];
  for (let i = arr.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    const tmp = arr[i];
    arr[i] = arr[j];
    arr[j] = tmp;
  }
  return arr;
}

function generateElements(): NumberElement[] {
  const colors = shuffleColors();
  const elements: NumberElement[] = [];
  for (let i = 0; i < TOTAL_NUMBERS; i++) {
    elements.push({
      num: i + 1,
      color: colors[i % colors.length],
      isClicked: false,
    });
  }
  // Fisher-Yates shuffle
  for (let i = elements.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    const tmp = elements[i];
    elements[i] = elements[j];
    elements[j] = tmp;
  }
  return elements;
}
```

### 12.3 渲染取色（`:69-131`）

```ts
function hexWithAlpha(hex: string, alpha: number): string {
  const r = parseInt(hex.slice(1, 3), 16);
  const g = parseInt(hex.slice(3, 5), 16);
  const b = parseInt(hex.slice(5, 7), 16);
  return `rgba(${r},${g},${b},${alpha})`;
}

private bgColor(): string {
  if (this.isClicked) return hexWithAlpha(this.color, 0.3);
  return this.color;
}

private cellBorderColor(): string {
  if (this.isClicked) return '#4CAF50';
  if (this.showWrongFeedback) return '#F44336';
  return 'transparent';
}

private textColor(): string {
  return this.isClicked ? '#9E9E9E' : '#FFFFFF';
}
```

```ts
Column()
  .width('100%')
  .height('100%')
  .backgroundColor(this.bgColor())
  .borderRadius(8)
  .border({
    width: this.isClicked || this.showWrongFeedback ? 2 : 0,
    color: this.cellBorderColor()
  })
  .animation({ duration: 150, curve: Curve.EaseOut })
  .scale({
    x: this.isClicked ? 0.82 : 1.0,
    y: this.isClicked ? 0.82 : 1.0
  })
  .animation({ duration: 150, curve: Curve.EaseOut })
```

### 12.4 网格渲染（`:503-525`）

```ts
Grid() {
  ForEach(
    this.elements,
    (el: NumberElement) => {
      GridItem() {
        NumberCell({
          num: el.num,
          color: el.color,
          isClicked: el.isClicked,
          showWrongFeedback: this.showWrongFeedback && !el.isClicked,
          onTap: (n: number) => this.onNumberTapped(n)
        })
      }
    },
    (el: NumberElement) => `${this.level}_${el.num}`
  )
}
.columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr')
.columnsGap(4)
.rowsGap(4)
.width('100%')
.layoutWeight(1)
.padding({ left: 10, right: 10, top: 4, bottom: 10 })
```

---

## 13. 变更检查清单

修改颜色相关逻辑后，建议逐项确认：

- [ ] 关内数字是否仍然 48 个、颜色是否恰好来自色盘、是否出现 `undefined`
- [ ] 若修改了色盘长度，`(num - 1) % colors.length` 的周期与各色出现次数是否符合预期
- [ ] `hexWithAlpha` 的输入是否仍为 7 字符 `#RRGGBB`
- [ ] 未点击 / 已点击 / 错误反馈三态的优先级是否仍为“点击 > 错误 > 默认”
- [ ] 错误反馈是否仍只作用于未点击格子
- [ ] 页面底色变化后，已点击格子的 30% 叠加观感是否可接受
- [ ] 白字 / 灰字在 10 种基色上的对比度是否满足目标（至少 3:1，正文 4.5:1）
- [ ] 暂停、通关、点错重开、再玩一次后颜色是否按 §5 的预期重新生成
- [ ] `COLS` 常量与 `.columnsTemplate()` 的列数是否一致（或删除未使用常量）
