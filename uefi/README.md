# uefi/（Mu UEFI + UniXNU + ESP）

Mu UEFI → UniXNU → ESP 上的 EFI-stub 内核 → Fedora 45。已验证可用。

```
ABL
 └─ fastboot boot uefi/firmware/Mu-nuwa-handoff-clear-*.img
     └─ BDS → UniXNU
         └─ ESP /EFI/UniXNU/unixnu.toml
             ├─ /EFI/Linux/NUWA-Linux-7.3.0-sm8550.efi
             └─ /nuwa-ufs.dtb
                 └─ initramfs → /dev/sda33 → switch_root → Fedora
```

## 内容

| 路径 | 说明 |
| --- | --- |
| `config/uefi.config` | 已验证的完整 kconfig（EFI stub、efifb、UFS、g_ether） |
| `config/unixnu.toml` | 默认 Fedora（msm）、previous（上次部署）、efifb 回退、known-good、debug |
| `config/nuwa-ufs.dtb` | 已验证的 DTB（sha256 `7f34bd39…`） |
| `firmware/Mu-nuwa-handoff-clear-e752e52a.img` | 当前 Mu UEFI 固件（交接前清屏） |
| `firmware/Mu-nuwa-screenlog-10c3dc92.img` | 原始固件（回退用） |
| `firmware/patches/` | 固件源码的本地改法 |
| `patches/` | UEFI 专用内核补丁（earlycon/fbcon 可见区与 top-down 输出） |
| `artifacts/NUWA-Linux-7.3.0-sm8550.efi` | 已验证内核（sha256 `b424b0fd…`）；`./build.sh all` 只写 `out/`，`release` 才覆盖此文件 |
| `alternatives/` | 第二个 UEFI 启动方案的占位 |

## 构建

```sh
./build.sh doctor
./build.sh all
./build.sh esp
./build.sh verify
```

- `all` 使用共享内核补丁 + 本分支的 `uefi/patches/0001-nuwa-console-topdown.patch`，关闭内建 DTB，产出 `out/uefi/NUWA-Linux-7.3.0-sm8550.efi`。
- `esp` 生成 320 MiB 的 FAT32 4K 扇区测试镜像；真正的 ESP（`sda34`，1.001 GiB）不需要这个镜像，直接用 `deploy`。
- 默认使用 `config/nuwa-ufs.dtb`（已验证）。`REBUILD_DTB=1 ./build.sh image` 才会用本次编译的 DTB；两者目前只差 ramoops 保留内存窗口。

## 上机

只临时启动，不写槽位：

```sh
CONFIRM=1 ./build.sh boot
```

部署到正在运行的 Fedora 的 ESP：

```sh
./build.sh deploy
# 或指定地址
LINUX_HOST=192.168.42.1 LINUX_USER=root ./build.sh deploy
```

流程：备份 `unixnu.toml` → 把 ESP 上当前内核复制为
`NUWA-Linux-previous.efi` → 更新 DTB/菜单 → 最后原子替换当前内核 → `sync`。
不动分区、槽位和 Android。

回退：UniXNU 菜单选 `previous`（上一次 deploy 的内核）；再不行选
`known-good efi7`；菜单本身坏了则 fastboot boot Mu 固件后重试。

安装为 ABL 默认启动（写入 `boot_b`，2026-12-06 起）：

```sh
CONFIRM=1 ./build.sh flash
```

脚本会先尝试通过运行中的 Linux 备份 `boot_b`（fastboot 模式下用
`ALLOW_NO_BACKUP=1`，前提是已有备份），然后 `fastboot flash boot_b` +
`--set-active=b`。原 ABL 直启镜像可用备份恢复。

## 必需参数

默认（msm）：

```
earlycon=efifb console=tty0 loglevel=6
allow_mismatched_32bit_el0 clk_ignore_unused pd_ignore_unused regulator_ignore_unused
iommu.passthrough=0 fbcon=font:TER16x32
```

`efifb-fallback` 菜单项额外加：

```
msm.modeset=0 initcall_blacklist=msm_drm_register,disp_cc_sm8550_driver_init
```

- `iommu.passthrough=0`：UEFI 交接后 USB 能枚举的前提。
- msm 是默认显示路径（2026-12-06 验证，Orbital 侧边栏正常）；efifb 回退项用于
  显示异常时排查。
- `pcie_aspm.policy=performance`：ath12k/WCN7850 在该平台启用 ASPM L1/L1SS 时会产生大量可纠正 PCIe AER（Timeout / BadTLP，约 5–8 次/小时）；performance 保留 L0s、关闭 L1 系，实测 4 小时 0 错误（2026-12-26）。
- 不要加 `initcall_debug` 到默认项；它只用于 `debug` 菜单项。

## 验证结果

- `/dev/sda33` ext4 rw；systemd `running`，无失败单元。
- 67 个 Fedora 模块加载；Wi-Fi ath12k 固件加载。
- `usb0` 192.168.42.1；SSH 可用；USB 名称 `nuwa linux`。
- 冷启动约 30 秒到 SSH（boot_b 安装的 Mu，默认 fedora）。

已知限制和后续工作见 [../docs/status.md](../docs/status.md)。

## 恢复

- 长按电源 15–20 秒断电，重新 `fastboot boot` 固件。
- 回 Android：`fastboot --set-active=a`。
- B 槽重试耗尽：`fastboot --set-active=b`。
- 详细流程见 [../docs/recovery.md](../docs/recovery.md)。
