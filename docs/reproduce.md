# 复现入口

先读这一页，再按分支读对应 README。这里只列“从哪里开始、需要什么、产物和哈希是什么”，细节不重复。

## 分支

| 分支 | 方案 | 详细说明 |
| --- | --- | --- |
| `boot-dev` | 单 Linux ABL 直启 | [boot/README.md](../boot/README.md) |
| `boot-dev` | 合体 BOOT（Android/UEFI 菜单，实验） | [boot/combined/README.md](../boot/combined/README.md) |
| `uefi-dev` | Mu UEFI + UniXNU + ESP | [uefi/README.md](../uefi/README.md) |
| `main` | 共享内核补丁、initramfs、工具、文档 | [build.md](build.md) |

共享改动先在 `main` 提交，再合并到两个方案分支；规则见 [branches.md](branches.md)。

## 固定输入

- 内核：`config/device.env` 的 `KERNEL_BRANCH=7.3`、`KERNEL_COMMIT=e61d48846ef61abb72dcaec421a24d07f499b7ed`。
- 共享补丁：`kernel/patches/series`；方案补丁：`boot/patches/`、`uefi/patches/`。
- 内核源码不进仓库；`./build.sh sources` 从固定提交导出并应用补丁，临时树在 `work/linux`。
- initramfs：`kernel/initramfs/base/` + `tools/mkinitramfs.sh`。
- 内核时间戳被固定（`KBUILD_BUILD_TIMESTAMP`），补丁重生成曾得到逐字节一致的 `Image`；完全一致的二进制仍要求相同工具链版本。

## 构建矩阵

| 产物 | 分支 | 命令 | 已验证产物 |
| --- | --- | --- | --- |
| 单 Linux boot.img | `boot-dev` | `./build.sh all` → `./build.sh verify` | `boot/artifacts/nuwa-boot-7.3.0-sm8550.img`、`nuwa-diag-7.3.0-sm8550.img` |
| UEFI 内核/DTB/菜单 | `uefi-dev` | `./build.sh all` → `./build.sh esp` → `./build.sh verify` | `uefi/artifacts/NUWA-Linux-7.3.0-sm8550.efi`、`nuwa-ufs.dtb`、`unixnu.toml` |
| 合体菜单/请求页镜像 | `boot-dev` | `STOCK_BOOT=... UEFI_FD=... BOOTSHIM=... ./build.sh combined all` | `out/combined/nuwa-combined-*.img` |

已验证哈希：

| 产物 | SHA256 |
| --- | --- |
| `nuwa-boot-7.3.0-sm8550.img` | `def634a14fee28fd18fcc0bfdf1c647ba2c964ab8ec6f97d857d7b236a11a7d2` |
| `nuwa-diag-7.3.0-sm8550.img` | `8467b6eef7b1bed8bcc7da3f72570146e32e703e7b931b728a1e2de6550ed490` |
| `NUWA-Linux-7.3.0-sm8550.efi` | `b424b0fd2fa6652a445cf2ece4c61b6d63a39c73257cae1700455a1569e20d6b` |
| `nuwa-ufs.dtb` | `7f34bd398dddbeebba579b58c9cf7bbb17c3a7973a437eeec2b58c6ff6fa5f69` |
| `nuwa-combined-miui14-menu.img`（MIUI14） | `27a56f58360d172cded7520cbc349f76738624d5817defced7c8f4a41f5231a8` |
| `nuwa-combined-miui14-uefi.img`（MIUI14） | `af476fa580fbd91005cc759332f1b44a1b0703491c5bf1de5de2aea9652d3021` |
| `nuwa-combined-hyperos3-menu.img` | `f643d9afe25986281e630a3951ff44595b7151a3a3588615a94f2db7ffb8637e` |
| `nuwa-combined-hyperos3-uefi.img` | `17535af2f338ac006fac5eb42d9a968f3b051cc4fd773270b69251f009bfe088` |

## 合体 BOOT 的外部输入

以下文件**不在仓库**，构建时必须提供；路径是本机已知位置，移动后改环境变量即可。

| 输入 | 本机路径 | 大小 | SHA256 |
| --- | --- | --- | --- |
| MIUI14 `boot_a` 分区 dump | `/run/media/yah/HDD/server/xiaomi13pro/android/MIUI14/备份/20261127-当前系统备份/启动分区/boot_a.img` | 201326592 | `42e6d1b1fa367e80d27341a043377b289fb55add587bbed97934f85e571fef1b` |
| HyperOS3 原厂 `boot.img` | `/run/media/yah/HDD/server/xiaomi13pro/android/HyperOS3/ROM包/原厂固件/stock-rescue-images-OS3.0.311.0/boot.img` | 100663296 | `69781035c7f61bec1e51ebe9652b01c090a0c74b13f4bc22ae9b9e0d1d9b2844` |
| `SILICIUM_UEFI.fd` | `/run/media/yah/HDD/server/xiaomi13pro/mainline/参考/uefi-nuwa/Build/nuwaPkg/RELEASE_CLANGPDB/FV/SILICIUM_UEFI.fd` | 3145728 | `03aa0506d9db80855fdfe6b6a969c8b1ef49f187c06653e6b2f2644c5f7d3ffc` |
| `BootShim.bin` | `/run/media/yah/HDD/server/xiaomi13pro/mainline/参考/uefi-nuwa/BootShim/BootShim.bin` | 112 | `9346a527441b242c69414fd7e3d6fa17813f281d562fef13d9ba8373d39007a9` |

`STOCK_BOOT` 可以是原厂 `boot.img`，也可以是 `boot_a` 分区 dump；要求 header v4、未压缩 ARM64 Image、空 ramdisk。`UEFI_FD` 必须是 0x300000 字节，`BOOTSHIM` 通常是 112 字节。

## 不能只靠仓库复现的部分

- 原厂 Android `boot.img`/内核（Xiaomi 版权，不在仓库）。
- Mu UEFI FD/BootShim（来自 `uefi-nuwa`；FD 哈希见上）。UEFI 方案的 Mu 固件镜像在 `uefi-dev` 的 `uefi/firmware/`。
- Fedora rootfs（设备上的独立安装，不在仓库）。
- 设备分区、`persist`、`modemst*` 等私有数据。
- 工具链的精确版本：源码/补丁/配置固定，功能可复现；逐字节一致要求相同 GCC/binutils/clang/lld 版本。

## initramfs 空目录

Git 不保存空目录，所以 `kernel/initramfs/base/{dev,proc,run,sys,tmp}` 在远程不会显示。这不会导致运行失败：

- `tools/mkinitramfs.sh` 组合时 `mkdir -p` 并校验这五个目录；
- `kernel/initramfs/{init-rootfs,rescue,diag-init}` 在第一次 mount/重定向前再次 `mkdir -p`，作为运行时兜底。

## 当前设备状态（2026-12-07）

- `boot_b`：合体 HyperOS3 优化菜单（`f643d9af...`，默认 UEFI）；ESP：
  `/EFI/Linux/NUWA-Linux-7.3.0-sm8550.efi` + `nuwa-ufs.dtb`。
- 活动槽：B；Fedora 45 运行中；WiFi `192.168.2.6`，USB NCM `192.168.42.1` 视 USB 枚举情况而定。
- 合体菜单已刷入 `boot_b`；`boot_a` 未动。优化版 2026-12-07 实机验证：默认 UEFI
  进 Fedora，音量+ 选 Android 进 HyperOS3。回滚镜像：
  `备份/b-slot-hyperos3-20261207/menu-backup/boot_b-menu-old-2e2477ef.img`（旧菜单）
  和 `备份/b-slot-hyperos3-20261207/device-backup/boot_b.img`（Mu UEFI）。
