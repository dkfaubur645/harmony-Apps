## 导入 CopyBubble 模块到 `tools/` 目录

将 `D:\workspace\My\harmony\CopyBubble-harmony` 的 `entry` 模块作为 **feature 模块**导入本项目 `tools/copybubble/`，完全遵循现有 `tools/materialfiles` 的约定（feature 模块 + 由 `app` 入口启动器按 `moduleName` 拉起）。

经核查该模块自包含：无 native/cpp 代码、无对 AppScope 级 `app_name`/`app_icon` 的引用、rawfile 为空、本地化字符串都在 `entry/src` 内，因此可干净地迁入。

### 步骤

**1. 复制源码（排除 `build/`）**
- 源：`D:\workspace\My\harmony\CopyBubble-harmony\entry\`
- 目标：`tools/copybubble/`
- 复制 `src/`、`build-profile.json5`、`hvigorfile.ts`、`obfuscation-rules.txt`、`oh-package.json5`，**不复制** `build/`。

**2. 改写 `src/main/module.json5`**（entry → feature）
- `"name": "entry"` → `"name": "copybubble"`
- `"type": "entry"` → `"type": "feature"`
- `deviceTypes` 扩展为 `["phone", "tablet"]`（与 materialfiles 一致）
- 其余保留：`EntryAbility`、`EntryBackupAbility`、`requestPermissions`（浮窗/后台/振动）完整保留。

**3. 改写 `oh-package.json5`**
- `"name": "entry"` → `"name": "copybubble"`
- 描述更新为 `Copy Bubble - 剪贴板气泡管理器 feature 模块`，author/license 保留。

**4. 模块级 `build-profile.json5`**
- 保留 CopyBubble 原有的 release 混淆配置（`buildOptionSet`），仅规范 targets，使其与宿主兼容。

**5. 注册到根 `build-profile.json5`**
- 在 `modules` 数组追加：
```json5
{
  "name": "copybubble",
  "srcPath": "./tools/copybubble",
  "targets": [{ "name": "default", "applyToProducts": ["default"] }]
}
```

**6. 在启动器添加入口** `app/src/main/ets/pages/Index.ets`
- 在「工具应用」分组增加一项：
```ts
{ name: 'copybubble', title: 'Copy Bubble', desc: '剪贴板气泡管理器', icon: '🫧', color: '#4C5BD4' }
```
启动器已有的 `startAbilityForResult({ bundleName: 'com.razor.app', moduleName, abilityName: 'EntryAbility' })` 无需改动即可拉起。

**7. 修正硬编码包名引用**（现在宿主是 `com.razor.app`）
- `src/main/ets/pages/SettingsPage.ets:227`：`'com.razor.tools.copybubble'` → `'com.razor.app'`（「关于」卡片展示的包名）
- `src/main/ets/model/ClipItem.ets:3`：注释里的 `com.razor.tools.copybubble` → `com.razor.app`

### 不做的事 / 说明
- **不**修改宿主 AppScope（`com.razor.app` 已存在，icon/label 用宿主的）。模块自身用 `$media:layered_image`/`$string:EntryAbility_label` 作为 ability 图标与标签，自包含。
- **不**改签名配置（feature 模块用宿主 `default` 签名，模块级无需签名）。
- CopyBubble 原目标 SDK `6.1.1(24)`，宿主为 `6.0.2(22)`。SDK 在 product 级统一，模块会按宿主 SDK 编译；若用到 6.1.1 专属 API，编译期才会暴露，届时单独处理（不在导入范围内）。

### 验证
- 复制后核对目录结构与文件清单。
- 确认根 `build-profile.json5` 含 `copybubble` 模块、`module.json5` 为 feature 类型、启动器含新入口。
- （可选）若需实际编译/运行验证，需你确认后执行 `hvigorw` 构建。