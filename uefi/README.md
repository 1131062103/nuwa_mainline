# uefi-dev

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
| `config/unixnu.toml` | 默认 Fedora 项、known-good 回滚项、带 `initcall_debug` 的调试项 |
| `config/nuwa-ufs.dtb` | 已验证的 DTB（sha256 `7f34bd39…`） |
| `firmware/Mu-nuwa-handoff-clear-e752e52a.img` | 当前 Mu UEFI 固件（交接前清屏） |
| `firmware/Mu-nuwa-screenlog-10c3dc92.img` | 原始固件（回退用） |
| `firmware/patches/` | 固件源码的本地改法 |
| `patches/` | UEFI 专用内核补丁（earlycon/fbcon 可见区与 top-down 输出） |
| `artifacts/NUWA-Linux-7.3.0-sm8550.efi` | 已验证内核（sha256 `c24de4c4…`）；`./build.sh all` 只写 `out/`，`release` 才覆盖此文件 |
| `alternatives/` | 第二个 UEFI 启动方案的占位 |

## 构建

```sh
git switch uefi-dev
./build.sh doctor
./build.sh all
./build.sh esp
./build.sh verify
```

- `all` 使用共享内核补丁 + 本分支的 `kernel/patches/0002-uefi-efifb-switchroot.patch`，关闭内建 DTB，产出 `out/uefi/NUWA-Linux-7.3.0-sm8550.efi`。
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

流程：备份 `unixnu.toml` → 复制内核/DTB/菜单到 `/boot` → `sync`。不动分区、槽位和 Android。

写入 `boot_b`（不推荐作为日常）：

```sh
CONFIRM=1 ./build.sh flash
```

## 必需参数

```
earlycon=efifb console=tty0 keep_bootcon ignore_loglevel loglevel=8
allow_mismatched_32bit_el0 clk_ignore_unused pd_ignore_unused regulator_ignore_unused
iommu.passthrough=0 msm.modeset=0
initcall_blacklist=msm_drm_register,disp_cc_sm8550_driver_init
fbcon=font=TER16x32
```

- `iommu.passthrough=0`：UEFI 交接后 USB 能枚举的前提。
- `msm.modeset=0` + blacklist：避免启动中途显示掉电；显示暂由 efifb 提供。
- 不要加 `initcall_debug` 到默认项；它只用于 `debug` 菜单项。

## 验证结果

- `/dev/sda33` ext4 rw；systemd `running`，无失败单元。
- 67 个 Fedora 模块加载；Wi-Fi ath12k 固件加载。
- `usb0` 192.168.42.1；SSH 可用；USB 名称 `nuwa linux`。
- 启动约 50 秒到 SSH。

已知限制和后续工作见 [../docs/status.md](../docs/status.md)。

## 恢复

- 长按电源 15–20 秒断电，重新 `fastboot boot` 固件。
- 回 Android：`fastboot --set-active=a`。
- B 槽重试耗尽：`fastboot --set-active=b`。
- 详细流程见 [../docs/recovery.md](../docs/recovery.md)。
