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
- **音量+** 选 Android，**音量−** 选 UEFI；按音量键后倒计时停止，状态区显示
  `SELECTED: ANDROID/UEFI` 和 `PRESS POWER TO START`。
- **电源键按下**后整屏显示 `STARTING ANDROID/UEFI` 和
  `RELEASE KEYS TO CONTINUE`；确认选择，但会等到所有按键松开才跳转。这样电源键
  不会在 CPU 切到原厂内核时仍被按住（PMIC 会把长按当成关机/重启，bootloader
  随后进入充电电池动画）。选择只对本次启动生效。
- 画布：nuwa ABL framebuffer `0xB8000000`，1440×3200；选中项整卡蓝色高亮，
  带 `SELECTED` 标签。
- 取消倒计时后，状态区右侧有一个每 0.5 秒闪烁的小方块作为心跳，避免静态页面
  被误认为死机；松开按键后整屏变为 `STARTING ...` / `PLEASE WAIT...` /
  `STOCK KERNEL IS BOOTING`（UEFI 启动很快时可能一闪而过）。
- 如果 ABL 没有提供可用的 `splash_region` 或按键节点，selector 会直接返回
  默认路线（UEFI），不会盲目写显存。

### 为什么现在不卡

selector 被调用时 MMU 是关闭的，此时所有数据访问都被架构视为
Device-nGnRnE：全屏 1440×3200 白色填充要几百万次不可合并的写，菜单因此
非常慢。现在 picker 内部会：

1. 丢弃 DTB 窗口里可能残留的 D 缓存行；
2. 安装 4 GB 恒等映射（四个 1 GB block：`0x80000000-0xBFFFFFFF` 为
   Normal write-back，其余为 Device-nGnRnE）；
3. 打开 MMU、D-cache、I-cache，绘制和 DTB 遍历都在缓存里完成；
4. 每次绘制后按矩形 `dc cvac` 到 PoC，显示控制器能立即看到；
5. picker 返回后，`Entry.S` 调用 `PianoBootSelectUnmap`：清理 framebuffer 和
   BootShim 记录、丢弃 selector 自己的缓存行，然后关掉 MMU/caches，再跳原厂
   内核或 BootShim（两者都要求 MMU 关闭）。

映射只覆盖恒等地址，且只在 EL1 生效；如果进入时 MMU 已经打开或不是 EL1，
picker 直接回退默认路线，不碰 MMU。按键读取的 MMIO guard 现在允许 MMU 打开
的状态（异常向量仍在同一恒等映射内）。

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

本次 MMU/cache 优化构建（2026-12-07，已在 B 槽 HyperOS3 实机验证）：

| 输入 | 镜像 | SHA256 |
| --- | --- | --- |
| MIUI14 `boot_a` | `nuwa-combined-miui14-menu.img` | `27a56f58360d172cded7520cbc349f76738624d5817defced7c8f4a41f5231a8` |
| MIUI14 `boot_a` | `nuwa-combined-miui14-uefi.img` | `af476fa580fbd91005cc759332f1b44a1b0703491c5bf1de5de2aea9652d3021` |
| HyperOS3 `boot.img` | `nuwa-combined-hyperos3-menu.img` | `f643d9afe25986281e630a3951ff44595b7151a3a3588615a94f2db7ffb8637e` |
| HyperOS3 `boot.img` | `nuwa-combined-hyperos3-uefi.img` | `17535af2f338ac006fac5eb42d9a968f3b051cc4fd773270b69251f009bfe088` |

MIUI14 的两个镜像使用同一 selector，只做了结构校验；本次实机只验证了 HyperOS3
（B 槽）的菜单/UEFI/Android 路径。

优化前的 MIUI14 菜单镜像（`66369f4f...`）是 2026-12-07 已在实机 `fastboot boot`
通过的那一版，行为（默认 UEFI、音量键停止倒计时）相同，但填充全屏时没有启用
缓存。

本次优化版在 B 槽 HyperOS3 上的实机结果（2026-12-07，`fastboot boot` 和刷入
`boot_b` 都验证）：

- 默认 UEFI：5 秒后跳转，Fedora `7.3.0-sm8550`、systemd `running`；UEFI 启动很快，
  `STARTING UEFI` 画面几乎一闪而过；
- 音量+ 选 Android：HyperOS3 `OS3.0.311.0.WMBCNXM` 正常启动，Magisk root 正常；
- 选 Android 后到出现启动 logo 的几秒是原厂内核/init 启动，selector 已经退场；
- 之前选 Android 后出现电池充电图标的根因是电源键仍被按住（PMIC 长按/充电
  模式），现在确认后显示 `RELEASE KEYS TO CONTINUE`，等所有按键松开再跳转。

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
