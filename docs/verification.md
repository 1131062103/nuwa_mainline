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
| rootfs `Image.gz` | `817e2f9c9af09967de13f4c9400b73f1428b8f460efad50d444fbeff89c2c89e` |
| diag `Image.gz` | `782512f2261d0c30f5ee5a009f496b1a107348d702a4c2ba6b0bf16ac227bf66` |
| `nuwa-boot-7.3.0-sm8550.img` | `def634a14fee28fd18fcc0bfdf1c647ba2c964ab8ec6f97d857d7b236a11a7d2` |
| `nuwa-diag-7.3.0-sm8550.img` | `8467b6eef7b1bed8bcc7da3f72570146e32e703e7b931b728a1e2de6550ed490` |
| 大小 | 16,990,208 字节 / 个 |
| boot header | v4，ramdisk 0 字节 |
| 内建 init | rootfs 镜像为 `NUWA rootfs`；诊断镜像是 `NUWA DRM DIAG` |
| 重新打包 | 用同一个 `Image.gz` + cmdline 重跑 `mkbootimg`，两个镜像哈希都与发布文件完全一致 |
| 符号检查 | `System.map` 含 `msm_dsi_host_batch_begin` 和面板驱动 initcall |

### 真机启动（2026-12-06）

两个镜像各用 `fastboot boot` 内存启动一次（不写分区）：

| 镜像 | 结果 |
| --- | --- |
| `nuwa-diag` | init 正常；UFS/DRM 探测；USB 自动枚举为 `high-speed`、`state=configured`；HTTP、`/cgi-bin/diag`、nc shell 可用；无 `-71`、无 over-current、未触发 soft_connect 重连 |
| `nuwa-boot` | initramfs 等到 `/dev/sda33` → `switch_root` 进 Fedora；启动后 UDC `high-speed/configured`，`usb0=192.168.42.1`，USB SSH 直接可达；未触发 soft_connect 重连 |

两个镜像的 USB 恢复逻辑都保留了：若 UDC 在等待窗口内没有 `configured`，init 会做一次 `soft_connect` 断开/重连。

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

- `uefi-dev` 的重建候选还没有真机重启验证；`artifacts/` 中的 EFI 内核仍是此前验证过的版本。
- boot 镜像还没有再执行 `flash boot_b`（当前只做 `fastboot boot`）；确认无误后再写 B 槽。
- 冷启动反复插拔、带 USB 主机/键盘的 over-current 场景仍需继续观察。

真机测试按以下顺序进行：

```sh
fastboot devices
git switch boot-dev && ./build.sh verify
CONFIRM=1 ./build.sh boot
# 确认 rootfs 启动后，再 CONFIRM=1 ./build.sh flash

git switch uefi-dev && ./build.sh verify
CONFIRM=1 ./build.sh boot
# 确认 UniXNU 菜单和 Fedora 启动后，再 ./build.sh deploy
```
