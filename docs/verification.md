# 构建验证（2026-12-06）

## 环境

- 内核基线：`e61d48846ef61abb72dcaec421a24d07f499b7ed`
- 交叉编译器：`aarch64-linux-gnu-gcc (GCC) 16.2.1 20260819`
- 内核版本：`7.3.0-sm8550`（无 `+` / `-dirty`）
- 构建时间戳、用户、主机和 build version 固定，initramfs mtime 归零。

## boot-dev

由固定的 29 文件内核补丁重新构建：

| 项 | 值 |
| --- | --- |
| rootfs `Image.gz` | `1fb5a34f48de2ef3e8662f79c9f3ba2f7a1243fcb899abdd1bf5f4f813766782` |
| diag `Image.gz` | `08e29ba2c9f226076519d875bbd90e8ef00ef81a04d444be30b8775161eeb420` |
| `nuwa-boot-7.3.0-sm8550.img` | `47e97bdadbb1722461c7068f3a3926d88f345b5f3e3bea108a6e288f4bd5f0be` |
| `nuwa-diag-7.3.0-sm8550.img` | `5e0896ad43a32c6909e258095067eb179914a947f822c7482524c6b2c2baf2e0` |
| 大小 | 16,990,208 字节 / 个 |
| boot header | v4，ramdisk 0 字节 |
| 内建 init | rootfs 镜像为 `NUWA rootfs`；诊断镜像是 `NUWA DRM DIAG` |
| 重新打包 | 用同一个 `Image.gz` + cmdline 重跑 `mkbootimg`，哈希与发布文件完全一致 |
| 符号检查 | `System.map` 含 `msm_dsi_host_batch_begin` 和面板驱动 initcall |

结论：配置与已验证的 Dec-3 ABL 镜像只在 `LOCALVERSION_AUTO` 和 initramfs 路径上不同；镜像本身可重复打包。

## uefi-dev

| 项 | 值 |
| --- | --- |
| 已发布 EFI 内核 | `NUWA-K-7.3.0-sm8550.efi`，44,030,464 B，`a4d4442876df659fe2d122e85929ec9cc90784e3236bfcda403c56ea665d2070` |
| 已发布 DTB | `nuwa-ufs.dtb`，144,393 B，`7f34bd398dddbeebba579b58c9cf7bbb17c3a7973a437eeec2b58c6ff6fa5f69` |
| Mu UEFI 固件 | 2,136,064 B，`10c3dc9282029deedb782e1068e5fa82174d12ba32b09365cb943c4039a3ddfd` |
| 重建候选 EFI | 44,030,464 B，`2d6d3e6ffa0d6be4c2f9e6260ed01921625d0f759bc2beaec927ef0e3272b0ff` |
| 内建 init | 重建候选的 `/init` 为 `NUWA rootfs`，带 `/rescue` 回退 |
| ESP 测试镜像 | 320 MiB，FAT32 4K 扇区，`fsck.fat -n` 通过，7 个文件 |

说明：

- `artifacts/` 里保留 **已验证** 的 EFI 内核；`./build.sh all` 只写 `out/`，`release` 才会覆盖发布文件。
- 重建候选与已发布文件的哈希不同，原因是构建时间戳、用户/主机和 initramfs 组合不同；两者版本字符串都是 `7.3.0-sm8550`。
- 重建候选还没有在真机上重新启动；需要按 [status.md](status.md) 的 UEFI 检查清单验证。

## 未完成的验证

本次构建期间 `adb devices` 和 `fastboot devices` 都没有设备，主机也没有 `192.168.42.1` 的 USB 网络，因此**没有重新做真机启动测试**。已完成的是：

- 源码导出、补丁应用、内核/DTB/initramfs 编译；
- boot.img 头部、内核版本、内建 init 与重复打包；
- EFI 内核/DTB/菜单/ESP 镜像的结构校验。

真机测试按以下顺序进行：

```sh
adb devices
fastboot devices
git switch boot-dev && ./build.sh verify
CONFIRM=1 ./build.sh boot
# 确认 rootfs 启动后，再 CONFIRM=1 ./build.sh flash

git switch uefi-dev && ./build.sh verify
CONFIRM=1 ./build.sh boot
# 确认 UniXNU 菜单和 Fedora 启动后，再 ./build.sh deploy
```
