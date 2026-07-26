## 根因

HarmonyOS 后台播放需要两件事，当前都缺失：
1. **`module.json5` 的 ability 没声明 `backgroundModes: ["audioPlayback"]`** — 系统不允许该 ability 后台播放音频
2. **没有申请长时任务（Continuous Task）** — 应用进后台后会被系统冻结，AVPlayer 被强制暂停

现有 `onPageHide` 里 `bgPlaybackEnabled=true` 只是"不清除 UI 播放状态"，但没有向系统申请后台保活，所以播放器仍被挂起。

## 改动（3 个文件）

### 1. `module.json5` — 声明后台音频播放能力
在 EntryAbility 配置里加 `"backgroundModes": ["audioPlayback"]`

### 2. `EntryAbility.ets` — 申请/释放长时任务
import `backgroundTaskManager` from `@kit.BackgroundTasksKit`，在生命周期里管理长时任务：
- `onBackground`：读 AppStorage `wantBackgroundPlayback`，若为 true 则 `startBackgroundRunning(context, AUDIO_PLAYBACK)`
- `onForeground`：`stopBackgroundRunning(context)` 释放

### 3. `MainPage.ets` — 设置后台播放标志
- `onPageHide`：`AppStorage.setOrCreate('wantBackgroundPlayback', allowed && 有播放中的摄像头)`
- `onPageShow`：`AppStorage.setOrCreate('wantBackgroundPlayback', false)`

## 验证
- 开启"允许后台播放" + 播放视频 → Home 键 → 后台继续播放音频
- 关闭 → 后台停止播放（现有行为不变）