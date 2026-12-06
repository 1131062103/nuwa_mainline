# Rootfs（Fedora 45）

根分区 `sda33` 的 ext4 已经可用；这里只记录让发行版能被 initramfs 正常 `switch_root` 的最低要求，不复制整套 rootfs。

## 基本要求

- `/sbin/init` 存在且可执行（Fedora 为 systemd）。
- `/etc/fstab` 至少包含：

  ```
  LABEL=nuwa-root / ext4 defaults,noatime 0 0
  tmpfs /tmp tmpfs defaults,nosuid,nodev 0 0
  ```

- 内核模块的 `vermagic` 必须是 `7.3.0-sm8550 SMP preempt mod_unload aarch64`。两个方案的内核构建都固定了 `-sm8550` 并关闭 `LOCALVERSION_AUTO`。
- UEFI 启动不依赖 ESP 挂载；如果要在系统里更新 ESP，手动 `mount -t vfat /dev/sda34 /boot`，或加 systemd mount unit。

## 从另一台 Linux 安装 rootfs

只在 `/dev/sda33` 已确认是空/可丢数据时执行：

```sh
sudo mkfs.ext4 -L nuwa-root /dev/sda33
sudo mount /dev/sda33 /mnt
sudo tar --numeric-owner -xpf fedora-45-aarch64-rootfs.tar.gz -C /mnt
sudo mount -t proc proc /mnt/proc
sudo mount -t sysfs sysfs /mnt/sys
sudo mount -t devtmpfs devtmpfs /mnt/dev
sudo chroot /mnt /bin/bash
# 在 chroot 内设置 root 密码、fstab、hostname、网络
```

不要在 Android 运行时格式化 `sda33`；应在 TWRP 或另一个 Linux 环境完成。

## 网络

已验证的 USB NCM 配置：

- 设备 `usb0`：`192.168.42.1/24`
- 主机：`192.168.42.2/24`
- `sshd` 监听所有地址；`root` 使用项目已有的免密公钥或密码。

UEFI 参数中 `iommu.passthrough=0` 是 USB 能枚举的前提。ABL 直启使用 `iommu.passthrough=1`，两者不要混用。

充电-only 启动时没有 USB 主机，`usb0` 永远不会 online。
`rootfs/systemd-networkd-wait-online.service.d/any.conf` 把等待条件改成
`--any`（WiFi 或 USB 任一在线即可），避免 `network-online.target` 一直
挂到超时、`systemctl is-system-running` 停在 `starting`。插回 USB 时行为不变。

## 模块

Fedora 的 `ath12k`、显示、音频等模块必须和运行内核的 vermagic 一致。重编内核后：

```sh
uname -r
modinfo ath12k | grep vermagic
```

不一致时先安装匹配内核的模块，不要靠 `modprobe --force`。

## 已知的用户态缺口

- 音频拓扑、codec、UCM 未完整。
- 传感器、蓝牙、NFC、相机、Modem/GNSS 未接入。
- suspend/resume 未实测。
- 没有 OTA/回滚通道；内核更新等于重刷 `boot_b` 或替换 ESP 内核。

## USB gadget 重连

如果主机能看到设备但停在 `error -71`，或手机侧 `state=default`，安装 `rootfs/nuwa-usb-replug.service`。它会在启动后检查 UDC 状态，必要时做一次 `soft_connect` 断开/重连；实测可让 DWC3 从 full-speed 回到 high-speed 并枚举成 `usb0`。文件和使用方法见 [rootfs/README.md](../rootfs/README.md)。
