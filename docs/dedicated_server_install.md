# Linux 独立服务器从零搭建指南

本文档面向首次在 Linux 独立服务器 / VDS / 云主机上部署 **CompetitiveWithAnne** 服务端整合包的服主，覆盖系统准备、SteamCMD 安装、L4D2 服务端拉取、整合包覆盖、必改配置项与进程守护方案。

---

## 一、推荐环境与硬件规格

- **操作系统**：**Ubuntu 22.04 LTS / 24.04 LTS** 或 **Debian 12+**（系统 **`GLIBC` 版本必须 `>= 2.35`**，否则部分随包原生 C++ 扩展无法加载）。
- **CPU 与内存**：建议每个 L4D2 服务端实例分配至少 **1 颗高频独享核心（主频 3.0GHz+ 尤佳，尤其是 100 Tickrate 或多特药役场景）** 与 **1GB~2GB 内存**。避免超售严重的共享虚拟主机。
- **网络**：开放服务端所需的 UDP/TCP 端口（默认 `27015`），生产公网服建议具备基础 UDP DDoS 防护。

---

## 二、安装 32 位运行库与基础工具

以 `root` 或具备 `sudo` 权限的用户 SSH 登录服务器后，开启 `i386` 多架构支持并安装 L4D2 Dedicated Server（32 位程序）所需的基础库：

```bash
sudo dpkg --add-architecture i386
sudo apt-get update
sudo apt-get install -y libc6:i386 lib32gcc-s1 lib32stdc++6 lib32z1 libcurl4-gnutls-dev:i386 screen tar curl ca-certificates
```

> 注：较旧系统若提示找不到 `lib32gcc-s1`，可改装 `lib32gcc1`。切勿直接使用 `root` 运行 SRCDS 游戏进程，建议按下方步骤创建专用的低权限用户。

---

## 三、创建 `steam` 专用用户并安装 L4D2 服务端

1. **创建并切换到 `steam` 用户**：
   ```bash
   sudo adduser --disabled-password --gecos "" steam
   sudo -iu steam
   ```

2. **下载并解压 SteamCMD**：
   ```bash
   mkdir -p ~/steamcmd
   cd ~/steamcmd
   curl -sqL "https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz" | tar zxvf -
   ```

3. **安装 Left 4 Dead 2 Dedicated Server（AppID `222860`）**：
   > 技巧：Valve 官方 Linux 服务端仓库偶发缺失部分跨平台清单文件，推荐先以 `windows` 平台校验拉取一次，再切回 `linux` 平台校验补齐二进制：
   ```bash
   ~/steamcmd/steamcmd.sh \
     +force_install_dir /home/steam/Steam/steamapps/common/l4d2 \
     +login anonymous \
     +@sSteamCmdForcePlatformType windows \
     +app_update 222860 validate \
     +quit && \
   ~/steamcmd/steamcmd.sh \
     +force_install_dir /home/steam/Steam/steamapps/common/l4d2 \
     +login anonymous \
     +@sSteamCmdForcePlatformType linux \
     +app_update 222860 validate \
     +quit
   ```

---

## 四、部署 CompetitiveWithAnne 整合包

1. 前往本仓库 [**Releases 页面**](https://github.com/fantasylidong/CompetitiveWithAnne/releases) 选择合适的发布包：
   - **无外部 MySQL 开箱即用**：下载 `CompetitiveWithAnne-<日期>-nomysql.tar.gz`
   - **完整功能（需自备 MySQL）**：下载 `CompetitiveWithAnne-<日期>.tar.gz`，并按 [`docs/database.md`](database.md) 使用仓库根目录 [`database.sql`](../database.sql) 初始化完整数据库表结构。

2. 解压并覆盖到 L4D2 安装目录下的 `left4dead2/`：
   ```bash
   cd /tmp
   # 以 nomysql 包为例，请将下载链接替换为 Releases 页面最新归档地址
   curl -fLO https://github.com/fantasylidong/CompetitiveWithAnne/releases/latest/download/CompetitiveWithAnne-<日期>-nomysql.tar.gz
   tar -xzf CompetitiveWithAnne-<日期>-nomysql.tar.gz
   cp -a CompetitiveWithAnne-*/left4dead2/* /home/steam/Steam/steamapps/common/l4d2/left4dead2/
   ```

3. **修改个性化与私有接口配置（必做）**：
   进入 `/home/steam/Steam/steamapps/common/l4d2/left4dead2/` 检查并调整以下文件：
   - **`cfg/server.cfg`**（多实例可复制为 `server1.cfg`、`server2.cfg`）：修改 `rcon_password`、`hostname`、`sv_steamgroup`、`mv_maxplayers` 等参数。
   - **`myhost.txt` 与 `mymotd.txt`**：修改进服欢迎页与主机横幅（`server.cfg` 默认指向这两个文件，避免游戏更新时被 Valve 覆盖原版 `host.txt` / `motd.txt`）。
   - **`addons/sourcemod/configs/core.cfg`**：将默认的 Anne 私有崩溃上传地址改为 Accelerator 官方地址（`http://crash.limetech.org/submit` 等），并填入自己的 `MinidumpAccount` SteamID64（详见主 [`README.md`](../README.md)）。
   - **`cfg/sourcemod/network_quality_hint.cfg`**：非网站白名单服务器请将 `nqh_report_enable` 设为 `"0"`。
   - **`addons/sourcemod/configs/admins_simple.ini`**（或 SourceBans++ `databases.cfg`）：写入服主自己的管理员 SteamID。

---

## 五、启动与守护服务端进程

### 方式 A：使用 `systemd` 守护进程（推荐）

`systemd` 支持崩溃后自动拉起、开机自启与统一日志查看。使用具有 `sudo` 权限的账号创建 `/etc/systemd/system/l4d2@.service`：

```ini
[Unit]
Description=Left 4 Dead 2 Dedicated Server (Instance %i)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=steam
Group=steam
WorkingDirectory=/home/steam/Steam/steamapps/common/l4d2
ExecStart=/home/steam/Steam/steamapps/common/l4d2/srcds_run \
  -game left4dead2 \
  -ip 0.0.0.0 \
  -port 27015 \
  -tickrate 100 \
  -timeout 10 \
  -maxplayers 32 \
  +sv_clockcorrection_msecs 20 \
  +map c1m1_hotel \
  +servercfgfile server%i.cfg
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
```

将 `cfg/server.cfg` 复制为 `cfg/server1.cfg` 后即可启动并设置开机自启：

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now l4d2@1
sudo systemctl status l4d2@1
```

### 方式 B：使用传统 `screen` 启动脚本（[`docs/srcds1`](srcds1)）

仓库同时保留了经典的单文件 `screen` 管理脚本 [`docs/srcds1`](srcds1)：
1. 编辑 `srcds1` 中的 `SRCDS_USER`、`DIR`、`IP`、`PORT` 与 `SVNUM`（对应 `cfg/server1.cfg`）。
2. 确保换行符为 Unix LF（若在 Windows 编辑过可执行 `dos2unix srcds1`），赋予执行权限即可启停：
   ```bash
   sudo cp docs/srcds1 /usr/local/bin/srcds1
   sudo chmod +x /usr/local/bin/srcds1
   sudo /usr/local/bin/srcds1 start    # 支持 start | stop | restart | status
   ```

---

## 六、常见问题（FAQ）

### 1. 游戏更新后客户端提示版本不一致无法进服？
先停止服务端进程，再切到 `steam` 用户通过 SteamCMD 执行更新校验：
```bash
~/steamcmd/steamcmd.sh \
  +force_install_dir /home/steam/Steam/steamapps/common/l4d2 \
  +login anonymous \
  +app_update 222860 validate \
  +quit
```

### 2. 开启 100 Tick（或更高 Tickrate）后客户端 `net_graph` 数值不对？
- **底部显示上限为 100**：L4D2 客户端对 `net_graph` 最底行数值有 100 的硬编码显示上限，属纯视觉限制；真实收发速率请看中间两行。
- **中间 `updaterate` / `cmdrate` 未达预期**：
  1. 确认 `cfg/server.cfg`（及对抗模式下的 `cfg/confogl_rates.cfg`）中的 `sv_minupdaterate`、`sv_maxupdaterate`、`sv_mincmdrate`、`sv_maxcmdrate`、`sv_minrate`、`sv_maxrate` 已与启动参数 `-tickrate 100` 匹配；
  2. 观察 `net_graph` 上的 `sv` 值是否因单核 CPU 算力不足而跌破目标 Tickrate；
  3. 客户端实际发送的 `cmdrate` 受限于玩家自身帧率（例如客户端仅 60 FPS 时，上行指令速率最高即为 60）。

### 3. 更新了原生扩展 `.so` 文件后需要怎么生效？
Linux 下 `sm exts unload` / `load` 可能复用进程已映射的旧动态库内存页。更换 `addons/sourcemod/extensions/` 下的 `.so` 后，**请务必完整重启 SRCDS 进程**，随后通过控制台 `sm exts list`、`sm_anne_fixes_status`、`sm_anne_nextbot_status` 核对实际加载状态。
