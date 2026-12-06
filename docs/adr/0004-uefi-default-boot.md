# ADR 0004：UEFI 作为 ABL 默认启动路径

- 状态：计划（2026-12-06 决定，尚未写入 boot_b）
- 相关：`uefi/build.sh flash`、`rootfs/nuwa-boot-success`、`docs/status.md`

## 背景

现状是 boot_b 放 ABL 直启的 Linux boot.img，UEFI 通过
`fastboot boot Mu-*.img` 临时加载。用户决定以后默认走 UEFI：

```
ABL → boot_b 中的 Mu UEFI → UniXNU → ESP /EFI/Linux/NUWA-Linux-*.efi → Fedora
```

ESP 以后会放两个镜像：Linux 和 Android（后者是后续工作）。

## 决策

- 在 msm DRM/initramfs 的 P0 工作完成后，把 Mu 固件写入 `boot_b`，
  并由 ABL 默认启动；
- ESP 保留 `NUWA-Linux-7.3.0-sm8550.efi` 与 `known-good efi7` 两个 Linux 回滚项；
- `nuwa-boot-success` 每次启动执行 `qbootctl -m b`，防止 ABL 扣减
  `slot-retry-count:b` 回退到 slot A；
- 写 boot_b 前必须备份（脚本会通过运行中的 Linux 自动备份，或要求
  `ALLOW_NO_BACKUP=1`）。

## 后果

- boot_b 不再是 ABL 直启的 Linux；回滚需要备份的 boot.img 或 fastboot；
- 如果 Mu/ESP 损坏，恢复路径是 fastboot（`bootonce-bootloader`/按键）+
  ESP 的 known-good 菜单项；
- Android 的 slot A 完全不动。
