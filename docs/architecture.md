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
├── kernel/patches/0001-nuwa-kernel-support.patch   主线 DTB、面板、USB/PHY、诊断钩子
├── kernel/initramfs/                              busybox 基础树、rootfs init、rescue
├── tools/                                         源码准备、内核构建、打包、GPT 校验
└── docs/
```

内核基线固定在 `config/device.env` 的 `KERNEL_COMMIT`。构建时用 `git archive` 生成**非 git 源码树**，因此不会出现 `-g<sha>-dirty` 版本后缀；这对 Fedora 预编译模块的 vermagic 很关键。

## boot-dev：ABL 直启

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

## uefi-dev：Mu UEFI + UniXNU + ESP

```
ABL
 └─ boot_b: Mu-nuwa UEFI (EDK2 + BootShim)
     └─ BDS → UniXNU
         └─ ESP /EFI/UniXNU/unixnu.toml
             └─ /EFI/Linux/NUWA-Linux-*.efi (EFI-stub Image)
                 ├─ DTB = nuwa-ufs.dtb
                 ├─ cmdline = iommu.passthrough=0, msm.modeset=0, blacklist...
                 └─ initramfs → switch_root → Fedora 45
```

要点：

- UEFI 固件只负责引导；Linux 的 DTB 由 UniXNU 从 ESP 读取并传给内核。
- 内核构建时 **不**启用 `CONFIG_NUWA_FORCE_BUILTIN_DTB`，否则会覆盖 UniXNU 传入的 DTB。
- `CONFIG_EFI_STUB=y` 让 `make Image` 直接产出可被 UEFI LoadImage 的 PE 文件。
- 已验证参数：`iommu.passthrough=0`、`msm.modeset=0`、`initcall_blacklist=msm_drm_register,disp_cc_sm8550_driver_init`、`fbcon=font:TER16x32`。
- 显示目前是 `efifb`，不是 msm DRM；这是当前可用方案的一部分。

## 方案边界

| 项 | boot-dev | uefi-dev |
| --- | --- | --- |
| `boot_b` 内容 | Linux boot.img | Mu UEFI 固件 |
| 内核位置 | boot.img | ESP |
| DTB 来源 | 内核内建 | ESP 上的 `nuwa-ufs.dtb` |
| 根分区 | `sda33` | `sda33` |
| 回 Android | `fastboot --set-active=a` | 同左；UEFI 不写槽位时可重启回 B |
| 主要风险 | 槽位重试计数 | ESP 写入一致性、UEFI 固件版本 |

两个方案共用同一套内核补丁和 initramfs 基础树，差异只在配置、DTB 打包方式和启动链。
