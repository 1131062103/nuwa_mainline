# Xiaomi 13 Pro（nuwa）主线 Linux

面向 `nuwa`（SM8550，型号 2210132C）的主线 Linux 构建、启动与刷写项目。目标是把内核、设备树、initramfs、分区和启动镜像放在同一套可复现的工程里，而不是散落在临时目录和历史脚本中。

设备上的最终布局：**Android userdata 在前，Linux 根分区居中，ESP 在末尾**。Android A 槽保持原样；Linux 使用独立分区，两个方案互不覆盖。

```
GPT (4 KiB sectors)
┌──────────────┬───────────────────────────┬──────────┐
│ userdata     │ linux (ext4, nuwa-root)   │ ESP      │
│ 128 GiB      │ 333.417 GiB               │ 1.001 GiB│
└──────────────┴───────────────────────────┴──────────┘
```

## 两个方案，同一个 `main`

| 目录 | 方案 | 启动链 | 产物 |
| --- | --- | --- | --- |
| `boot/` | ABL 直启 | ABL → `boot_b` 中的 Android boot.img（header v4）→ 内建主线 DTB → initramfs → `switch_root` | 约 17 MB 的 boot.img |
| `uefi/` | UEFI 启动 | ABL → `boot_b` 中的 Mu UEFI（默认）→ UniXNU → ESP 上的 EFI-stub 内核 → `switch_root` | `Mu-*.img` + `NUWA-Linux-*.efi` + DTB + ESP |

两个方案目录并存于 `main`，共享内核补丁、initramfs 基础树、分区工具和文档。用 `./build.sh` 前面的 scheme 参数选择方案（默认 `uefi`）：

```sh
./build.sh boot <cmd>   # ABL 直启方案
./build.sh uefi <cmd>   # UEFI + ESP 方案
```

## 快速开始

```sh
# 查看环境（默认 uefi）
./build.sh doctor

# ABL 直启（boot/）
./build.sh boot all
./build.sh boot flash       # 明确确认后写入 boot_b

# UEFI + ESP（uefi/，默认 scheme，可省略 uefi）
./build.sh all
./build.sh esp              # 生成可写入/挂载的 ESP 镜像
./build.sh deploy           # 运行中的 Fedora 上通过 SSH 原子更新 ESP
./build.sh rootfs           # 安装/更新设备上的 rootfs helper 和 unit
./build.sh flash            # 明确确认后把 Mu 写入 boot_b（ABL 默认启动）
tools/verify-live.sh        # 部署后检查运行状态
```

构建不接触手机；`flash` / `deploy` 是独立命令，并会再次确认目标。

## 已验证状态

- `boot/`：Android boot header v4；内建主线 DTB；UFS/rootfs、USB NCM、显示、Wi-Fi 已在 Fedora 45 环境验证。
- `uefi/`：Mu UEFI → UniXNU → ESP 内核 → Fedora 45 全链路已验证；
  2026-12-06 起 Mu 安装在 `boot_b`，UEFI 是默认启动路径；systemd、67 个模块、
  Wi-Fi、USB 网络和 SSH 正常。
- UEFI 显示默认走 msm DRM（2026-12-06 验证），`efifb-fallback` 保留旧参数；
  efifb 回退路径仍使用 top-down、2000px 文本区和 fbcon 释放（见 `docs/adr/0001`）。
- 两个方案都保留 `fastboot --set-active=a` 回 Android 的路径。

详细现状、已知缺口和风险见 [docs/status.md](docs/status.md)；构建环境见 [docs/build.md](docs/build.md)。

## 文档

| 文档 | 内容 |
| --- | --- |
| [docs/reproduce.md](docs/reproduce.md) | 复现入口：方案、命令、外部输入和已验证哈希 |
| [docs/architecture.md](docs/architecture.md) | 启动链、方案关系和关键设计 |
| [docs/partitions.md](docs/partitions.md) | GPT 布局、校验、ESP 处理与安全边界 |
| [docs/build.md](docs/build.md) | 依赖、源码准备、内核/DTB/镜像构建、复现 |
| [docs/recovery.md](docs/recovery.md) | 回到 Android、槽位重试、UEFI/ABL 故障恢复 |
| [docs/rootfs.md](docs/rootfs.md) | Fedora rootfs、fstab、网络和模块 |
| [docs/verification.md](docs/verification.md) | 本次构建验证、镜像哈希、重复打包结果 |
| [docs/status.md](docs/status.md) | 当前可用能力、已知限制、验证记录 |
| [docs/branches.md](docs/branches.md) | 单主干开发、scheme 选择和 CI 规则 |
| [docs/firmware-build.md](docs/firmware-build.md) | Mu 固件可复现构建与 manifest |
| [docs/modules.md](docs/modules.md) | 模块 ABI 与重编流程 |
| [docs/upstreaming.md](docs/upstreaming.md) | 本地补丁的上游拆分计划 |
| [docs/adr/](docs/adr/) | 架构决策记录 |
| [docs/README.md](docs/README.md) | 文档索引 |

## 安全边界

- 不执行 `flash_all`、`clean all`、bootloader 加锁/解锁。
- 不写 `persist`、`modemst*`、`fsg`、`userdata`、`super`。
- 改分区前先备份 GPT；ESP 写入优先在运行中的 Linux 内 `dd`/文件复制并校验。
- 大镜像不依赖 fastboot 的一次性下载；超过 `max-download-size` 时必须用手机内写入。
- 失败后至少有两条退路：`fastboot --set-active=a` 回 Android，或长按电源强制断电。

## 来源与归属

内核基线是 [`alfaonyt/nuwa-mainline`](https://github.com/alfaonyt/nuwa-mainline) 的 7.3 分支，固定提交写在 [config/device.env](config/device.env)。UEFI 固件来自 `uefi-nuwa`，启动菜单来自 `UniXNU-nuwa`。本地补丁、initramfs 和脚本在各自方案目录中维护；不要把上游源码整树复制进仓库，原因和源码导出方法见 [docs/source.md](docs/source.md)。
