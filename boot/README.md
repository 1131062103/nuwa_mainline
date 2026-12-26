# boot/（ABL 直启）

ABL 直启：`boot_b` 中放 Android boot.img（header v4），内核内建主线 DTB，initramfs 等 UFS 根分区后 `switch_root` 到 Fedora。

```
ABL → boot.img (header v4)
      ├─ Image.gz（内建 sm8550-xiaomi-nuwa-ufs.dtb）
      └─ initramfs（内建）
          └─ /dev/sda33 → switch_root → Fedora 45
```

## 内容

| 路径 | 说明 |
| --- | --- |
| `config/boot.config` | 已验证的完整 kconfig（内建 DTB、UFS、USB、DRM） |
| `config/boot.cmdline` | 已验证的 boot.img cmdline |
| `initramfs/diag/init` | 诊断 init：USB 网络、telnet、HTTP、dmesg |
| `combined/` | 合体 BOOT：原厂 A 槽内核 + selector + Mu UEFI（实验，仅 RAM 测试） |
| `artifacts/nuwa-boot-7.3.0-sm8550.img` | 自动进入 rootfs 的启动镜像 |
| `artifacts/nuwa-diag-7.3.0-sm8550.img` | 诊断镜像，不执行 switch_root |

已发布镜像（同样记录在 `artifacts/SHA256SUMS`）：

| 镜像 | SHA256 |
| --- | --- |
| `nuwa-boot-7.3.0-sm8550.img` | `def634a14fee28fd18fcc0bfdf1c647ba2c964ab8ec6f97d857d7b236a11a7d2` |
| `nuwa-diag-7.3.0-sm8550.img` | `8467b6eef7b1bed8bcc7da3f72570146e32e703e7b931b728a1e2de6550ed490` |

两者都是 16,990,208 字节，header v4，空 ramdisk，内建 DTB。rootfs 镜像的内建 initramfs 中 `/init` 是 `NUWA rootfs` 脚本；诊断镜像中 `/init` 是 `NUWA DRM DIAG` 脚本。两个 init 都会等 UDC 进入 `configured`，若 10–25 秒内仍停在 `default` 则自动做一次 `soft_connect` 断开/重连（DWC3 全速卡死恢复，2026-12-06 实机验证）。

## 构建

```sh
./build.sh boot doctor
./build.sh boot all
./build.sh boot verify
./build.sh boot release  # 校验并复制到 boot/artifacts
```

`all` 会：

1. 导出固定内核提交并应用共享补丁；
2. 用 `init-rootfs` 生成 initramfs，编译 `Image.gz` + `sm8550-xiaomi-nuwa-ufs.dtb`，DTB 嵌入内核；
3. 用 header v4、空 ramdisk 打包 `nuwa-boot-*.img`；
4. 用诊断 init 重建同一个 build 目录的 initramfs，打包 `nuwa-diag-*.img`。

内核版本固定为 `7.3.0-sm8550`，不能带 `+` 或 `-dirty` 后缀，否则 Fedora 模块的 vermagic 不匹配。

## 合体 BOOT（实验）

`combined/` 在原厂 A 槽内核入口前插入 selector：开机 5 秒菜单选择 Android 原厂启动或 UEFI（BootShim + Mu UEFI）。当前只用 `fastboot boot` 做 RAM 测试，不写分区。

原有单 Linux 镜像（`boot/artifacts/nuwa-boot-7.3.0-sm8550.img`，写 boot_b）仍由 `./build.sh all` 构建，不受影响；`combined/` 是额外的 A 槽入口。Android 侧以原厂 `boot.img` 为输入，MIUI 和 HyperOS 都可以构建，前提是与活动槽的 `vendor_boot`/`init_boot` 匹配；MIUI14 已实机验证，HyperOS3 待系统装上后验证。

```sh
STOCK_BOOT=/path/to/boot_a.img \
UEFI_FD=/path/to/SILICIUM_UEFI.fd \
BOOTSHIM=/path/to/BootShim.bin \
./build.sh combined all
CONFIRM=1 ./build.sh boot combined test
```

详见 [combined/README.md](combined/README.md)。

## 上机

只内存启动，不写分区：

```sh
CONFIRM=1 ./build.sh boot boot
```

确认可用后写入 B 槽：

```sh
CONFIRM=1 ./build.sh flash
```

`flash` 会写入 `boot_b`、执行 `fastboot --set-active=b` 并重启。A 槽和 Android 数据不动。

## 判定

- 屏幕出现 `=== NUWA rootfs: waiting for /dev/sda33 ===`，随后 `switch_root`。
- USB 网出现：`192.168.42.1`，可 `ssh root@192.168.42.1` 或 `telnet 192.168.42.1`。
- `uname -r` = `7.3.0-sm8550`；`systemctl --failed` 为空。

失败时会回 rescue shell；若根分区不存在，先检查 GPT 和 ext4，不要反复刷同一镜像。

## 恢复

- `fastboot --set-active=a` 回 Android。
- B 槽重试耗尽：`fastboot --set-active=b` 重置。
- 详细命令见 [../docs/recovery.md](../docs/recovery.md)。
