# 状态（2026-12-06）

## 已验证

### 存储、分区、rootfs

- GPT 改造后 Android A 槽可正常启动，`userdata` 128 GiB。
- `linux` 分区 ext4 可读写；`switch_root` 到 Fedora 45 成功。
- ESP 为 4 KiB 扇区 FAT32，UniXNU 能读取菜单和内核。
- `boot_b` 直启 Fedora 已连续验证多次；B 槽重试计数可用 fastboot 重置。

### boot-dev

- header v4 的 `Image.gz` 能被 MIUI 14 的 ABL 启动。
- 内建主线 DTB；UFS、ext4、USB NCM、telnet/HTTP、SSH 可用。
- USB gadget 全速卡死（`state=default`、主机 `-71`）的自动恢复已加入两个 init 并实机验证：UDC 未 `configured` 时自动做一次 `soft_connect` 重连。
- 原生 DRM 面板、触控、GPU/Orbital 有阶段性成果；冷启动和长期稳定性仍需验证。
- Wi-Fi 是 WCN7850 / ath12k（不是 ath11k），5 GHz、WPA、DHCP、固定 MAC 已验证。

### uefi-dev

- 完整链路已验证：ABL → Mu UEFI → UniXNU → ESP 内核 → Fedora 45。
- 项目构建产物 `170d1506…` 已上机验证（2026-12-06 20:40），启动约 60 s 到 SSH；
  控制台显示修复后的 `c24de4c4…` 于 2026-12-06 21:40 复验：菜单清屏、日志从顶部向下、
  orbital 不再被 fbcon 顶起。22:05 复测 systemd 启动 21.4s（graphical 6.7s），
  SSH 约 25s 可用。
- systemd `running`，无失败单元；67 个 Fedora 模块加载；Wi-Fi ath12k 固件加载。
- USB NCM `usb0` = 192.168.42.1，SSH 可用；USB 设备名为 `nuwa linux`。
- 默认（msm）参数：`iommu.passthrough=0`、`fbcon=font:TER16x32`，不加
  `msm.modeset=0`；`efifb-fallback` 才需要 `msm.modeset=0` +
  `initcall_blacklist=msm_drm_register,disp_cc_sm8550_driver_init`。
- UEFI initramfs 默认使用组合树（base + init/rescue + diag-init），2026-12-06
  上机验证；`uefi/config/initramfs-verified.cpio` 保留为
  `USE_VERIFIED_INITRAMFS=1` 的回退。
- 显示默认走 msm DRM（2026-12-06 验证，Orbital 侧边栏不透明）；菜单
  `efifb-fallback` 保留旧参数。efifb 回退路径下 fbcon 文本区仍限制在
  顶部 2000px（`90x62`），`nuwa-fbcon-release` 在 Orbital 启动后释放 fbcon
  并把 console loglevel 设为 1。
- `nuwa-audio.service` 改为 `Type=simple`，音频模块在后台加载，不再阻塞
  `multi-user.target`（原先要等 ~60 秒）。
- `nuwa-boot-success` 每次启动执行 `qbootctl -m b`，b 槽保持 `Successful: 1`。
- 2026-12-06 已将 Mu UEFI 写入 `boot_b` 并设为 slot b：ABL 默认直接进入
  UniXNU，不再需要 `fastboot boot`。boot_b 原内容备份在
  `/tmp/nuwa-backup/boot_b-20261206-221054.img`（`33f279c7…`）。
- `deploy` 已版本化：替换当前内核前先保留 `NUWA-Linux-previous.efi`，
  UniXNU 菜单新增 `previous` 项；2026-12-06 23:30 部署验证
  （current/previous 均为 `b424b0fd…`，known-good 不变）。

## 已知缺口

按对日常使用的影响排序：

1. **音频**：ADSP/topology/codec 还没完整打通。
2. **suspend**：`deep` 从未实测；唤醒后的显示、触摸、Wi-Fi、充电都未知。
3. **RTC/时间**：休眠/重启后的时间同步仍需系统服务兜底。
4. **传感器**：`lsm6dso` 在 `spi1.0` 未绑定；没有自动亮度/旋转。
5. **蓝牙**：没有 hci 节点，固件和 DT 未配齐。
6. **振动、NFC**：驱动未绑定。
7. **相机**：CAMSS、CCI、sensor 驱动缺失。
8. **Modem/GNSS**：不能通话、短信、移动数据、定位；这是最大的剩余工程。
9. **Type-C/充电稳定性**：UEFI 默认（msm）下实测 `qcom-battmgr-bat`
    Charging/Fast、约 846mA，`qcom-battmgr-usb` online，typec 日志只有
    boot 时的 DT 依赖环 warning（内核已 fixed），没有此前的刷屏循环；
    不同充电器/PD 协商仍需更多实测。
10. **B 槽重试计数**：已由 `nuwa-boot-success`（`qbootctl -m b`）在每次启动后
    标记成功，ABL 不再扣减 `slot-retry-count:b`。
11. **模块 ABI**：无 `CONFIG_MODVERSIONS`/`CONFIG_MODULE_SIG`，模块与精确内核
    版本绑定；`tools/build-modules.sh` 已完整构建 962 个模块并暂存，vermagic
    与设备一致；换内核后必须重跑。
12. **UEFI 显示**：msm DRM 已接管（默认）；efifb 保留为回退。侧边栏透明问题
    在 msm 下消失。
13. **上游化**：面板、DSI、UFS DTS 和 USB PHY 调参仍是本地补丁；
    `tools/split-kernel-patches.sh` 已按子系统拆分。
14. **重启/关机**：`systemctl reboot` 有时只关机不重启（设备/UEFI 复位路径），
    需要长按电源；待查。

## 未验证/不在本仓库范围

- Windows on ARM、macOS/XNU。
- Android 与 Linux 同时运行的虚拟化方案。
- 完整的发行版安装器/OTA/回滚通道。

## 上机检查清单

手机连接后先确认状态，再刷写：

```sh
adb devices
fastboot devices
fastboot getvar current-slot
fastboot getvar slot-retry-count:b
fastboot getvar partition-size:linux
fastboot getvar partition-size:boot_b
```

### boot-dev 检查

```sh
./build.sh verify
fastboot boot out/boot/nuwa-boot-*.img     # 只内存启动
# 看到内核日志并进入 Fedora 后，再决定是否 flash boot_b
```

判定：

- 屏幕出现 `NUWA rootfs: waiting for /dev/sda33`，随后 `switch_root`。
- `ssh root@192.168.42.1` 可登录，`uname -r` 为 `7.3.0-sm8550`。
- `systemctl --failed` 为空，`ip addr show usb0` 为 192.168.42.1。

### uefi-dev 检查

```sh
fastboot boot uefi/firmware/Mu-nuwa-*.img
# UniXNU 菜单 10 秒后默认进 Fedora；或选 plain 诊断项
```

判定：

- 屏幕有 UniXNU 菜单，内核启动参数包含 `iommu.passthrough=0`。
- `ssh root@192.168.42.1` 可登录，`cat /proc/cmdline` 与 `uefi/config/unixnu.toml` 一致。
- `systemctl --failed` 为空；`dmesg | grep -i ath12k` 无固件加载失败。

## 实机证据（归档）

- UEFI Fedora 快照：原工程 `uefi-dev/artifacts/uefi-fedora-20261206/`。
- 面板/GPU/Wi-Fi/USB 调试记录：原工程 `boot方案归档/`。
- 分区改造和 B 槽验证：原工程 `分区改造/`。

本仓库只保留可维护的结论、配置和补丁，不复制整段历史日志。
