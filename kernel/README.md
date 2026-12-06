# 内核适配层

## 基线

- 仓库：`https://github.com/alfaonyt/nuwa-mainline.git`
- 分支：`7.3`
- 提交：见 `../config/device.env`
- 版本：`7.3.0-sm8550`

## 补丁

| 文件 | 内容 | 使用分支 |
| --- | --- | --- |
| `patches/0001-nuwa-kernel-support.patch` | 内建 DTB 机制、`sm8550-xiaomi-nuwa-ufs.dts`、DSI/DPU/面板/GDSC、USB DWC3/PHY、interconnect、SMMU、ath11k 与音频修正（29 个文件） | 两个方案共用 |
| `patches/0002-nuwa-usb-gadget-name.patch` | g_ether 设备名 `nuwa` / `nuwa linux` | boot-dev 跳过 |

补丁相对固定提交 `KERNEL_COMMIT` 生成。新增改动应更新补丁，不要直接把修改后的整棵内核树提交进仓库。

最终 DTS 在 `patches/0001-nuwa-kernel-support.patch` 里，执行 `./build.sh sources`
后位于 `work/linux/arch/arm64/boot/dts/qcom/sm8550-xiaomi-nuwa-ufs.dts`（见
`../docs/source.md`）。历史上的 `diag-drm*.dts`、`diag-noicc.dts`、`diag-usbtune.dts`
等实验树没有进入主线；它们的作用已经合并到最终 DTS 或记录在原归档中。

## 内建 DTB

`boot-dev` 依赖以下四处：

- `arch/arm64/Kconfig`：`NUWA_FORCE_BUILTIN_DTB`
- `arch/arm64/include/asm/setup.h`：声明 `nuwa_dtb[]`
- `arch/arm64/kernel/setup.c`：把 `__fdt_pointer` 指向内建 DTB
- `arch/arm64/kernel/{Makefile,nuwa_dtb.S}`：用 `.incbin` 嵌入编译出的 DTB

`uefi-dev` 必须关闭这个选项，否则 UniXNU 从 ESP 传入的 DTB 会被覆盖。

## initramfs

`initramfs/base/` 是静态 aarch64 busybox 和诊断工具，`initramfs/init-rootfs` 是共享的 switch-root 脚本，`initramfs/rescue` 是失败回退 shell。方案分支只负责选择 `/init` 并把这些文件组合进内核。

busybox 来源：原工程 `boot-dev/nuwa-diag-fastboot/work/ufs/img/ir-v14`，静态链接，SHA256：

```
c2f279d1d5640a0f327890d41cad594c0f059f3fed3f96dd72fdcc4f5e18ec02
```

UEFI 方案**固定使用** `uefi/config/initramfs-verified.cpio`（从已验证 efi7 镜像提取，
1,999,360 B，sha256 `81db4430…`）。Mu UEFI 交接对 initramfs 的解包足迹敏感：
少一个 `/diag-init` 文件造成的页级差异就可能让驱动 initcall 挂住。
`init-rootfs` 组合路径只用于实验（`USE_COMPOSED_INITRAMFS=1`），必须重新上机验证。

另外 git 不跟踪空目录；`tools/mkinitramfs.sh` 会显式重建 `dev/proc/run/sys/tmp` 并断言，
避免组合路径生成没有挂载点的 initramfs。

## 配置

完整 kconfig 在方案分支：

- `boot/config/boot.config`
- `uefi/config/uefi.config`

构建脚本只改少数运行相关项：`INITRAMFS_SOURCE`、`LOCALVERSION_AUTO`、`LOCALVERSION`、`NUWA_FORCE_BUILTIN_DTB`。其余保持与已验证镜像一致。
