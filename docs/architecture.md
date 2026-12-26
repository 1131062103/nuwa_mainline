# 架构

## 设备与存储

- 设备：Xiaomi 13 Pro，代号 `nuwa`，SM8550，UFS 逻辑块 **4 KiB**。
- Android A 槽：保留原厂 MIUI 14 / HyperOS，`boot_a`、`super`、`persist` 等不动。
- Linux 根：`sda33`，ext4，label `nuwa-root`，UUID `e7f6528c-37e5-410a-8459-ca0d99c6d1d7`。
- ESP：`sda34`，FAT32，4 KiB 扇区，1.001 GiB，位于磁盘最末尾。
- 开发槽：B 槽，`boot_b` 用于 ABL 直启镜像或 Mu UEFI 固件；槽位失败计数约 7 次后会回退 fastboot。

分区细节和校验见 [partitions.md](partitions.md)。

## 公共层

```
main
├── boot/                                          ABL 直启方案
├── uefi/                                          Mu UEFI + UniXNU + ESP
├── kernel/patches/0001-nuwa-kernel-support.patch   主线 DTB、面板、USB/PHY、诊断钩子
├── kernel/initramfs/                              busybox 基础树、rootfs init、rescue
├── tools/                                         源码准备、内核构建、打包、GPT 校验
└── docs/
```

内核基线固定在 `config/device.env` 的 `KERNEL_COMMIT`。构建时用 `git archive` 生成**非 git 源码树**，因此不会出现 `-g<sha>-dirty` 版本后缀；这对 Fedora 预编译模块的 vermagic 很关键。

## boot/：ABL 直启

```
ABL
 └─ boot_b: Android boot.img (header v4)
     ├─ kernel  = Image.gz
     ├─ ramdisk = 空
     ├─ cmdline = 固定诊断/启动参数
     └─ 内核内建 DTB (CONFIG_NUWA_FORCE_BUILTIN_DTB=y)
         └─ initramfs: 等 /dev/sda33 → mount ext4 → switch_root
             └─ Fedora 45 /sbin/init
```

要点：

- ABL 会传厂商 FDT；主线驱动不可用，所以在 `arch/arm64/kernel/setup.c` 里把 `__fdt_pointer` 指向内核内建的主线 DTB。
- boot header 必须是 **v4**；v1 在 MIUI 14 的 ABL 上会被接收但内核不执行。
- 根分区在 UFS 上，UFS 驱动可能 deferred；initramfs 必须等待 `/dev/sda33` 出现，不能假设立即就绪。
- 显示和 USB 的可用组合由 `sm8550-xiaomi-nuwa-ufs.dts` 与内核补丁共同决定，不再维护十几份诊断 DTS。

## uefi/：Mu UEFI + UniXNU + ESP

```
ABL
 └─ boot_b: Mu-nuwa UEFI (EDK2 + BootShim)
     └─ BDS → UniXNU
         └─ ESP /EFI/UniXNU/unixnu.toml
             └─ /EFI/Linux/NUWA-Linux-*.efi (EFI-stub Image)
                 ├─ DTB = nuwa-ufs.dtb（完整 DTB）
                 ├─ cmdline = iommu.passthrough=0, fbcon=font:TER16x32...
                 └─ initramfs → switch_root → Fedora 45
```

要点：

- UEFI 固件只负责引导；Linux 的 DTB 由 UniXNU 从 ESP 读取并传给内核。
- 内核构建时 **不**启用 `CONFIG_NUWA_FORCE_BUILTIN_DTB`，否则会覆盖 UniXNU 传入的 DTB。
- `CONFIG_EFI_STUB=y` 让 `make Image` 直接产出可被 UEFI LoadImage 的 PE 文件。
- 已验证参数：`iommu.passthrough=0`、`fbcon=font:TER16x32`；efifb 回退项额外带
  `msm.modeset=0` + `initcall_blacklist=...`。
- 显示默认是 msm DRM；`efifb-fallback` 菜单项保留旧参数。
- 菜单项：`fedora`（默认）、`previous`（上次 deploy 的内核）、
  `efifb-fallback`、`known-good`、`debug`。`deploy` 在替换当前内核前，
  把旧内核复制为 `/EFI/Linux/NUWA-Linux-previous.efi`，因此每次更新都有
  上一版可回退。

### DTB 交接

UniXNU 的 `dtb` 字段支持三种来源：

- 省略：不传 DTB；
- `firmware`：使用 UEFI 固件自带的 FDT；
- 文件路径：从 ESP 读取完整 DTB（当前所有菜单项都是 `dtb = "nuwa-ufs.dtb"`，144,393 B）。

它还会把“base DTB + 全局/条目级 DT patch”合成后，作为 `EFI_DTB_TABLE`
配置表交给 EFI stub；patch 操作包括 `set`/`delete-prop`/`add-node`/
`delete-node`/`overlay`。当前配置没有使用 patch，直接传完整 DTB。

运行时验证（2026-12-06）：

```text
/sys/firmware/fdt        144,770 B（内核 fixup 后）
/proc/device-tree/model  Xiaomi 13 Pro
compatible               xiaomi,nuwaqcom,sm8550
/sys/firmware/acpi       不存在（没有 ACPI 抢占）
```

换 DTB 不需要重编内核：把新的完整 DTB 放到 ESP 的
`/EFI/UniXNU/nuwa-ufs.dtb`（菜单相对路径）和 `/nuwa-ufs.dtb`，重启即可。
`CONFIG_EFI_ARMSTUB_DTB_LOADER=y` 只是允许 `dtb=` cmdline 的备用机制，
本路径用的是 `EFI_DTB_TABLE`。

## 方案边界

| 项 | boot/ | uefi/ |
| --- | --- | --- |
| `boot_b` 内容 | Linux boot.img | Mu UEFI 固件 |
| 内核位置 | boot.img | ESP |
| DTB 来源 | 内核内建 | ESP 上的 `nuwa-ufs.dtb` |
| 根分区 | `sda33` | `sda33` |
| 回 Android | `fastboot --set-active=a` | 同左；UEFI 不写槽位时可重启回 B |
| 主要风险 | 槽位重试计数 | ESP 写入一致性、UEFI 固件版本 |

两个方案目录都在 `main`，共用同一套内核补丁和 initramfs 基础树，差异只在配置、DTB 打包方式、启动链和 `./build.sh` 的 scheme 参数。
