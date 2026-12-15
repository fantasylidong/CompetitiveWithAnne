# `actions` 扩展 Anne 定制补丁说明（`3.7.6-anne.2`）

本目录保存基于上游 BHaType `Actions` 扩展 `3.7.6` 制作的定制补丁：[`actions-3.7.6-anne.2.patch`](actions-3.7.6-anne.2.patch)，对应随包 Linux 产物 `addons/sourcemod/extensions/actions.ext.2.l4d2.so`（通过 `actions.autoload` 自动加载；Windows `actions.ext.2.l4d2.dll` 为上游预编译版）。

## 相对上游 `3.7.6` 修复与改动内容

1. **开启自定义 Action 构造器支持（`INCLUDE_ACTIONS_CONSTRUCTOR`）**：在 `AMBuilder` 显式定义 `INCLUDE_ACTIONS_CONSTRUCTOR`，供 AI 状态机插件（如 `ai_tank3` 主动打铁状态机 `AnneTankHitProp`、`ai_charger3` 等）在 SourcePawn 中创建自定义 NextBot Behavior Action。
2. **修复 Action 销毁后的悬垂映射与内存累积（`ClearUserData`）**：将 `m_actionsUserData[action].clear()` 改为同时 `erase(action)` 清理 `m_actionsUserData`、`m_actionsIndentityUserData` 与 `m_actionActor`，避免旧 Action 地址长期残留空桶或复用地址命中脏归属。
3. **修复 `ProcessInitialContainedAction` 与无效迁移导致的重复释放 / 悬垂 Pending**：
   - 新增 `IsTrackedAction()` 判断，并在 `NAT_action_Deallocate`、`ProcessInitialContainedAction`、`ProcessResultTransition` 与覆盖丢弃旧 `Action` 前统一调用 `RemovePending()`，防止同一 `Action` 被重复 `delete` 或在 `Pending` 集合残留悬垂指针；
   - 仅当 `CHANGE_TO` / `SUSPEND_FOR` 时才把新 `Action` 写入 `AddPending()`，并对 `AddPending(nullptr)` 做空指针保护。
4. **修复回调重入与执行期间移除监听者的迭代器失效崩溃**：
   - 将 `ActionPropagation` 的布尔状态 `m_isInExecution` 升级为可重入深度计数 `m_executionDepth`，并保存/恢复嵌套的 `RuntimeAction`；
   - 将执行期间的监听者删除改为标记 `ActionListener::removed` + `m_actionsPendingRemoval` 延迟清理（等最外层 `m_executionDepth == 0` 时通过 `ProcessDeletors()` 与 `PruneEmptyListeners()` 统一回收），并在目标 Action 已进入待删除集合时立即中断当前分发循环，防止插件卸载或嵌套销毁 Action 触发崩溃。
5. **修复 Linux Clang 编译兼容性**：将 `actions_natives.h` 中 Windows 专有的 `strcpy_s` 替换为 `ke::SafeStrcpy`，调整 Clang 编译警告项并保留 `-static-libstdc++`。
6. **补充 ELF SHA-1 Build-ID**：在 Linux 链接参数添加 `-Wl,--build-id=sha1`，便于 Accelerator 崩溃转储精确匹配 `actions.ext.2.l4d2.so` 符号。

## 依赖此扩展的活跃插件

以下 10 个活跃插件直接 `#include <actions>`，因此**不可移除 `actions.ext`**，且 Linux 生产服**不应回退为未打补丁的上游 `3.7.6`**：

- `optional/AnneHappy/ai_tank3.sp`
- `optional/AnneHappy/ai_charger3/ai_charger3.sp`
- `optional/AnneHappy/ai_boomer_3.sp`
- `optional/AnneHappy/ai_spitter_3.sp`
- `optional/AnneHappy/ai_smoker3.sp`
- `optional/AnneHappy/ai_hunter_2.sp`
- `optional/AnneHappy/ai_jockey_2.sp`
- `fixes/l4d_fix_common_shove.sp`
- `optional/l4d2_block_bot_pills.sp`
- `duoren/l4d2_witch_pursuit_manager.sp`

更多原生扩展总览见 [`docs/extensions.md`](../../docs/extensions.md)。
