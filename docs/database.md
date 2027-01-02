# MySQL 数据库部署与 `anne_db` 连接中枢说明

本文档面向部署 **CompetitiveWithAnne 完整数据库版**（`CompetitiveWithAnne-<日期>.tar.gz` 或源码仓库直装）的服主与二次开发者，说明表结构初始化、`databases.cfg` 分库职责以及 `extend/anne_db.smx` 共享连接池中枢的工作机制。

> 如果你不需要跨服积分排行、RPG 持久化商店、SourceBans++、聊天审计、反作弊记录与动态 AI 难度持久化，可直接使用 Release 页面的 **`-nomysql.tar.gz` 无外部数据库整合包**，无需阅读本文档配置外部 MySQL。

---

## 一、初始化完整数据库（`database.sql`）

1. **版本要求**：推荐使用 **MySQL 5.7+** 或 **MySQL 8.0+**（字符集统一使用 `utf8mb4`）。
2. **一步导入完整基线**：
   仓库根目录的 [`database.sql`](../database.sql) 始终维护当前最新、完整的数据库表结构，执行后会自动创建 **`chat`** 与 **`l4d2stats`** 两个数据库及全部 40 张业务表：
   ```bash
   mysql -h <你的MySQL地址> -P <端口> -u <用户名> -p < database.sql
   ```
3. **关于版本升级（无独立迁移脚本）**：
   - 本仓库**仅维护单份最新完整的 `database.sql`**，不提供也不维护历史增量迁移脚本。
   - 若你已有旧版数据库、希望平滑升级表结构，只需在旧库导出当前结构（`mysqldump --no-data`），将旧表结构与本仓库最新 `database.sql` 一并交给 AI 生成幂等差异 `ALTER TABLE / CREATE TABLE` 语句核对执行即可。

---

## 二、`databases.cfg` 分库结构与配置规范

编辑 [`addons/sourcemod/configs/databases.cfg`](../addons/sourcemod/configs/databases.cfg)，将各 MySQL 配置段（Section）中的 `host`、`port`、`user`、`pass` 替换为你自己的数据库凭据（**切勿保留仓库默认的示例地址**）：

| Section 名称 | 对应 `database` | 驱动类型 | 主要使用插件与职责 |
| --- | --- | --- | --- |
| **`l4dstats`** | `l4d2stats` | `mysql` | `l4d_stats`（积分排行、季度记录、地图通关计时 `map_runs`）、`l4d2_weapon_balance_stats`（武器实战遥测）、`annehappy_dynamic_ai_difficulty`（动态 AI 难度分位阈值）、`anne_traitor_quota`（内鬼配额）、`l4d2_blacklist`、`l4d2_damage_show`、`l4d2_scripted_hud`、`l4d_player_count_unload_mode` 等 |
| **`rpg`** | `l4d2stats` | `mysql` | `rpg`（RPG 商店、生还者角色优先级偏好、副武器拾取偏好）、`l4d_hats`（帽子佩戴与视角偏好）、`l4d2_hitsound`（个人击中/击杀音效配置）、`extend/rygive`（管理员 `!noff` 自身免友伤开关 `rygive_self_noff_prefs`，未配置或连不上时只用 `clientprefs`），与 `l4dstats` 共用 `l4d2stats` 库 |
| **`chatlog`** | `chat` | `mysql` | `chatlog`（游戏内聊天记录 `chat_log` 及进出服/指令/回合审计日志 `chat_audit_log`） |
| **`globalchat`** | `chat` | `mysql` | `global_chat`（跨服全服聊天与组队广播 `anne_global_chat*`），与 `chatlog` 共用 `chat` 库 |
| **`sourcebans`** | `sourcebans` | `default` (`mysql`) | `sbpp_main`、`sbpp_comms`、`sbpp_checker`、`sbpp_admcfg`、`sbpp_report`。**注**：`sourcebans` 库表由 SourceBans++ Web 端安装程序初始化，不包含在 `database.sql` 中；若未部署 SourceBans++，请从 `cfg/sharedplugins.cfg` 中注释掉 `sbpp_*.smx` |
| **`default`** | `l4d2stats`（推荐） | `mysql` | 未显式指定配置名插件的默认回退目标（例如 `lilac` 反作弊检测表 `lilac_detections` 已建在 `l4d2stats` 库中，自行部署建议将 `default` 的 `"database"` 同样设为 `"l4d2stats"`） |
| **`storage-local`** | `sourcemod-local` | `sqlite` | 本地 SQLite 存储（供 `l4d2_map_vote`、`spawn_vote_menu` 等本地持久化使用，**必须保持 `sqlite`**） |
| **`clientprefs`** | `clientprefs-sqlite` | `sqlite` | SourceMod 客户端 Cookie 本地偏好存储（**必须保持 `sqlite`**） |

> [!TIP]
> **保持各 MySQL Section 凭据格式完全一致**：指向同一 MySQL 实例的各 Section（如 `l4dstats` 与 `rpg`，或 `chatlog` 与 `globalchat`）请填写完全一致的 `host`、`port`、`user`、`pass` 字符串，以便下方的 `anne_db` 连接中枢自动识别并合并连接池。

---

## 三、`extend/anne_db.smx` 数据库连接中枢架构

在多服务器实例（如单机 10~20 个 SRCDS 容器）同时开启 30+ 个数据库插件的场景下，传统 SourceMod 每个插件各自建立独立 MySQL 连接会迅速耗尽数据库的 `max_connections` 并带来大量空闲心跳开销。

为此，本仓库通过 **`extend/anne_db.smx`** 统一接管所有 MySQL 连接：

1. **首行前置加载**：`extend/anne_db.smx` 固定在 [`cfg/generalfixes.cfg`](../cfg/generalfixes.cfg) 的第一条 `sm plugins load` 加载，先于所有业务插件就绪。
2. **按目标五元组收敛连接池**：
   - `anne_db` 解析 `databases.cfg`，按 `(driver, host, port, user, pass, database)` 对所有配置段自动去重。
   - 每个唯一目标数据库最多只建立 **1 条 `shared` 异步共享通道**（供 `SQL_TQuery` / 事务异步读写）与 **1 条按需惰性建立的 `sync` 同步通道**（仅供经过 `SQL_LockDatabase` / `AnneDB_Locked*` 保护的同步查询使用），并通过 `CloneHandle` 向各业务插件分发安全的句柄副本。
3. **统一心跳保活与代数防重入重连**：
   - 由 ConVar **`anne_db_keepalive`**（取值须严格在 `(0, 600)` 秒之间）统一驱动周期保活，各业务插件严禁自行发送私有 `SELECT 1` 保活定时器。
   - 仅在真正发生连接断开（如 MySQL 重启、网络闪断错误码）时触发代数（generation counter）保护的单飞重连，普通 SQL 语法或约束错误不会误触发断连重建。
4. **线上诊断命令**：
   在服务端控制台或通过 RCON（需 `ADMFLAG_ROOT`）执行：
   ```text
   sm_annedb_status
   ```
   即可实时查看每个数据库目标的配置别名映射、`shared` / `sync` 通道就绪状态、已克隆句柄数、累计失败次数与最近一次错误信息。

---

## 四、二次开发规范（`check_anne_db_policy.py` 门禁）

如果你在本仓库中新增或修改涉及数据库的 SourcePawn 插件，提交前必须通过 `python3 -B scripts/check_anne_db_policy.py`（已集成在 `check_repo_policy.py` 中）的静态审计：

- **禁止裸调原生连接 API**：活跃插件严禁直接调用 `Database.Connect`、`SQL_TConnect`、`SQL_Connect`、`SQL_DefConnect`，必须统一通过 `#include <anne_db>` 提供的 `AnneDB_TConnectCompat` / `AnneDB_ConnectSyncCompat` 接入。
- **禁止在 `OnPluginStart()` 内发起连接**：数据库连接应在 `OnAllPluginsLoaded()` / `OnConfigsExecuted()` 或 `anne_db` 库就绪回调中发起，且**严禁在 `OnMapStart()` / `OnMapEnd()` 中按每张地图频繁关闭销毁连接句柄**。
- **共享连接会话安全**：禁止在共享连接上无保护调用 `SetCharset` / `SET NAMES`（应使用 `AnneDB_SetCharsetIfOwned`），禁止执行污染共享连接上下文的 `SET SESSION`、临时表或非事务 API 裸写的 `BEGIN/COMMIT` 语句；同步查询必须使用 `AnneDB_LockedQuery` / `AnneDB_LockedFastQuery` 或显式加锁。
- **请勿向 Git 提交真实数据库密码**：`check_anne_db_policy.py` 会校验仓库检出态 `databases.cfg` 的标准字段格式，线上服务器请在部署覆盖层维护真实凭据。
