# 合体 BOOT（实验）

在 A 槽原厂 Android 内核入口前插入 selector：开机显示 5 秒菜单，默认进
UEFI；也可选 Android，继续走原厂内核、原厂 `vendor_boot`/`init_boot` 和
原厂 AVB/OTA 路径。

当前只做 **`fastboot boot` RAM 测试**，不写任何分区。`boot_a` 的永久安装
还没有实现，也不在本文档的安全边界内。

## 启动链

```
ABL
 └─ 原厂 boot.img (header v4, 原厂 ARM64 Image)
     └─ selector (容器内，原 Image 之后)
         ├─ 无请求 / 菜单选 Android
         │   └─ 恢复 ABL 的 x0-x3/sp/daif → 原厂 primary_entry
         │       └─ 原厂 vendor_boot/init_boot → Android
         └─ 菜单选 UEFI / NEXTv1 请求
             └─ BootShim → Mu UEFI FD → UniXNU → ESP 内核
```

- 原厂内核本身不改，只把 ARM64 Image 的入口分支改到 selector。
- Android 路径保留原厂 DTB、initrd、AVB/OTA 和 Recovery 行为。
- UEFI 路径把 BootShim、Mu UEFI FD 和 selector 一起塞进同一个 boot.img。

## 支持的 Android 系统

构建以原厂 `boot.img` 为输入，不依赖具体 MIUI/HyperOS 版本；要求：

- boot header v4；
- 内核是未压缩 ARM64 Image，且入口 `code0/code1` 能被 selector 识别；
- 活动槽的 `vendor_boot`/`init_boot` 与该 `boot.img` 属于同一系统版本。

当前验证：

| 系统 | 输入 | 状态 |
| --- | --- | --- |
| MIUI14 `V14.0.28.0.TMBCNXM` | `boot_a` 分区 dump | Android 原生启动通过；5 秒菜单通过 |
| HyperOS3 `OS3.0.311.0` | 原厂 `boot.img` | UEFI 请求路径通过；菜单/Android 路径待装上 HyperOS 后实机验证 |

MIUI14 和 HyperOS3 的 ARM64 入口 pattern 都通过了 metadata 校验；两者差异主要在
运行时 DTB、`vendor_boot`/`init_boot` 和系统分区，所以换系统时必须用对应系统的
原厂 `boot.img` 重新构建，并保证活动槽的 `vendor_boot`/`init_boot` 匹配。

## 目录

| 路径 | 说明 |
| --- | --- |
| `selector/` | freestanding AArch64 selector、early menu、按键和 MMIO 代码 |
| `tools/repack.py` | 读取原厂 boot.img，生成 selector 容器并校验最终镜像 |
| `build.sh` | 构建 selector、打包镜像、校验、`fastboot boot` 测试 |
| `NOTICE` | 第三方来源与许可 |

## 构建

需要 `clang`、`ld.lld`、`llvm-objcopy`、`nm`、`mkbootimg`、`python3`。

输入：

- `STOCK_BOOT`：原厂 `boot.img`，或 `boot_a` 分区 dump（文件开头就是
  `ANDROID!` 头）。必须是 header v4、内核为未压缩 ARM64 Image、空 ramdisk。
- `UEFI_FD`：`SILICIUM_UEFI.fd`，必须是 3,145,728 字节（0x300000）。
- `BOOTSHIM`：`BootShim.bin`，通常 112 字节。

```sh
git switch boot-dev
./build.sh combined selector        # 只编 selector

STOCK_BOOT=/path/to/boot_a.img \
UEFI_FD=/path/to/SILICIUM_UEFI.fd \
BOOTSHIM=/path/to/BootShim.bin \
./build.sh combined image
```

默认 `TARGET=none`：生成带 5 秒菜单的镜像，输出
`out/combined/nuwa-combined-menu.img`。

`TARGET=uefi`：在镜像里预埋 NEXTv1 `target=1` 请求页，跳过菜单直接进
UEFI，输出 `out/combined/nuwa-combined-uefi.img`。适合自动化/无按键场景。

`CMDLINE='...'` 可附加 boot.img cmdline，默认空。

`LABEL=miui14` 或 `LABEL=hyperos3` 会加到输出文件名，避免不同系统的镜像互相覆盖：

```sh
STOCK_BOOT=/path/to/hyperos3/boot.img \
UEFI_FD=... BOOTSHIM=... LABEL=hyperos3 \
./build.sh combined image     # out/combined/nuwa-combined-hyperos3-menu.img
```

构建完成后会自动运行结构校验（header v4、ARM64 Image、入口分支、metadata
范围、selector 字节、请求页 CRC）。也可以单独运行：

```sh
STOCK_BOOT=... UEFI_FD=... BOOTSHIM=... ./build.sh combined verify
```

## 菜单

- 5 秒倒计时，默认 **UEFI**；超时进 UEFI/UniXNU。
- **音量+** 选 Android，**音量−** 选 UEFI；按音量键后倒计时停止，显示
  `AUTO START CANCELLED`。
- **电源键** 确认当前选择；选择只对本次启动生效。
- 画布：nuwa ABL framebuffer `0xB8000000`，1440×3200；选中项用蓝色边框和
  `SELECTED` 标签表示。
- 如果 ABL 没有提供可用的 `splash_region` 或按键节点，selector 会直接返回
  默认路线（UEFI），不会盲目写显存。

## 实机测试

合体镜像依赖活动槽的 stock `vendor_boot`/`init_boot`，通常用 A 槽：

```sh
fastboot --set-active=a          # 只改槽位元数据，不动分区
CONFIRM=1 ./build.sh combined test

# 测试结束切回 B（UEFI 默认）
fastboot --set-active=b
```

`test` 只执行 `fastboot boot`，不写任何分区；如果当前槽不是 A 会打印警告。

已验证（2026-12-07，Xiaomi 13 Pro）：

- MIUI14 `boot_a` + 无请求 → 原厂 Android 原生启动；
- HyperOS3 `boot.img` + NEXTv1 请求 → BootShim → Mu UEFI → UniXNU；
- MIUI14 + 5 秒菜单：默认 UEFI；音量键停止倒计时并切换选择；电源键确认；
- 菜单在当前 ABL framebuffer 上绘制，按键和重绘不出现明显拖尾。

本次集成构建（2026-12-07）：

| 输入 | 镜像 | SHA256 |
| --- | --- | --- |
| MIUI14 `boot_a` | `nuwa-combined-menu.img` | `66369f4feb95ae83cbb69ea50831a00951f680489dfe612866d2776e410e5ad2` |
| MIUI14 `boot_a` | `nuwa-combined-uefi.img` | `42e5ea18e305a5643a96c0332bf5b5ffedada323d58d4cae9161692b0aff1e5a` |
| HyperOS3 `boot.img` | `nuwa-combined-hyperos3-menu.img` | `2e2477ef2e65fc368b25e00323fcec11fc8e558ca1313f0aaac4e9520c480993` |
| HyperOS3 `boot.img` | `nuwa-combined-hyperos3-uefi.img` | `1a0d7b0df39aa14b78ebae295a6a48f95baff7187cd0a4ff2c8ea3151a3915e2` |

`nuwa-combined-menu.img` 与实机 `fastboot boot` 通过的测试镜像逐字节一致。其余
镜像只做了结构/请求页校验；HyperOS3 的菜单/Android 原生启动待安装 HyperOS 后
实机验证。

## 与单 Linux 镜像共存

`boot-dev` 原有的单 Linux 镜像不受影响：

```sh
./build.sh all          # 构建 boot/artifacts/nuwa-boot-7.3.0-sm8550.img
./build.sh verify       # 校验现有单 Linux 镜像
CONFIRM=1 ./build.sh flash   # 写 boot_b
```

单 Linux 镜像仍然放在 boot_b；合体 BOOT 是额外的 A 槽入口，不替换它。两者可以
同时保留：

- boot_b：单 Linux 镜像（或当前的 Mu UEFI）；
- boot_a：合体菜单（Android / UEFI）。

合体菜单的 UEFI 项仍然从 ESP 启动 Linux，和 boot_b 的单 Linux 镜像是不同的
内核路径；单 Linux 镜像的构建、校验和刷写流程没有变化。

## 限制与风险

- selector 只支持 **未压缩 ARM64 Image** 和 boot header v4；`Image.gz` 或
  Android boot header v1 不支持。
- Android 路径使用活动槽的 `vendor_boot`/`init_boot`；原厂 boot.img 必须与
  该槽系统版本匹配。B 槽的 vendor_boot/init_boot 可能不是 Android 版本。
- 菜单依赖 ABL 保留的 framebuffer、SPMI 按键节点和 EL1/MMU-off 状态；不同
  ABL/系统版本可能不满足这些条件，此时会安全退回默认路线。
- **没有实现 `boot_a` 永久安装。** 真要做需要先备份 `boot_a`、评估 AVB/OTA
  和 Recovery 行为，并准备 fastboot 回退路径。不要直接 `fastboot flash boot_a`。
- 原厂镜像、UEFI FD、BootShim 和内核不进入本仓库；只提交 selector 源码和
  打包工具。

## 许可与归属

见 [NOTICE](NOTICE)。selector 中部分文件来自 Project-SunUEFI
（BSD-2-Clause-Patent），`EarlyKeys.c/h` 为 GPL-2.0-only；构建出的 selector
二进制按 GPL-2.0-only 分发，源码和 SPDX 头保留在本目录。
