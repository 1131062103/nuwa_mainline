# 恢复

## 先判断现在在哪一层

| 现象 | 大概率位置 | 先做什么 |
| --- | --- | --- |
| 能进 fastboot，`fastboot devices` 有设备 | ABL | 按下面的槽位/刷写流程处理 |
| 卡在 UEFI 菜单或黑屏 | Mu UEFI / UniXNU | 长按电源 15–20 秒断电，再正常开机 |
| 能 SSH 到 `192.168.42.1` | Linux 已启动 | 不需要刷机，先看 `dmesg` / `systemctl --failed` |
| 只有 fastboot，B 槽一直回 fastboot | B 槽 unbootable | `fastboot --set-active=b` 重置重试 |
| 连 Android 都进不去 | A 槽/GPT 异常 | 停止刷写，先恢复 GPT 备份 |

## 回 Android

```sh
fastboot devices
fastboot --set-active=a
fastboot reboot
```

A 槽的 `boot_a`、`super`、`persist` 在正常方案中从未被写入。如果 A 槽也起不来，先检查 GPT 是否是预期布局，不要盲目清 `userdata`。

## B 槽重试计数

ABL 连续启动失败约 7 次会标记 B 槽 unbootable，表现为刷写成功但一直回 fastboot：

```sh
fastboot --set-active=b
fastboot reboot
```

这条命令把 `slot-retry-count:b` 重置为 7，不改分区内容。

## boot-dev 故障

### 启动失败但 fastboot 可用

```sh
# 临时启动，不写 boot_b；用于验证镜像
fastboot boot out/boot/nuwa-boot-*.img

# 确认可用后再写
fastboot flash boot_b out/boot/nuwa-boot-*.img
fastboot --set-active=b
fastboot reboot
```

如果 `fastboot boot` 能起、`flash` 后不能起，优先检查：

- 镜像头是不是 v4（`unpack_bootimg` 查看）。
- 写入后分区哈希是否和主机文件一致。
- B 槽重试计数是否已耗尽。

### 回到可用的 boot_b 备份

仓库/归档中的 `nuwa-diag-ufs-auto-working.img` 是已验证的 ABL 直启镜像：

```sh
fastboot flash boot_b nuwa-diag-ufs-auto-working.img
fastboot --set-active=b
fastboot reboot
```

### 根分区挂不上

initramfs 会等待 `/dev/sda33` 最多 200 秒，然后回 rescue shell。通过 USB 网络：

```sh
ssh root@192.168.42.1          # 正常系统
telnet 192.168.42.1            # rescue / initramfs
```

在 rescue 里检查：

```sh
dmesg | grep -i ufs
ls -l /dev/sda*
cat /proc/cmdline
```

## uefi-dev 故障

### UEFI 启动方式

已发布固件是 2.1 MB 的 RAM 镜像，正常用法是：

```sh
fastboot boot uefi/firmware/Mu-nuwa-*.img
```

不写 `boot_b`，所以 UEFI 本身出问题不会影响 ABL 直启方案。若已经 `flash boot_b` 写入了 Mu 固件，恢复 ABL 方案就是重新把 Linux boot.img 写入 `boot_b`。

### UEFI 进不了菜单

- 长按电源断电，重新 `fastboot boot`。
- 确认 fastboot 会话没有在之前失败后拒绝后续镜像；必要时 `fastboot reboot bootloader`。
- 确认 ESP 上的 `/EFI/UniXNU/unixnu.toml` 和 `/EFI/Linux/NUWA-Linux-*.efi` 存在。

### 内核更新后回退

每次 `./build.sh deploy` 会先把 ESP 上当前内核复制为
`/EFI/Linux/NUWA-Linux-previous.efi`，菜单里有独立的 `previous` 项。
回退顺序：

1. UniXNU 菜单选 `previous`（上一次部署的内核，参数与默认项相同）；
2. 选 `known-good efi7`（更老的 efifb 回退镜像）；
3. 菜单本身坏了：长按电源进 fastboot，`fastboot boot` Mu 固件再进 UniXNU。

### UEFI 内核起来了但没到 systemd

在 UniXNU 菜单选 `debug` 条目（带 `initcall_debug` / `efi=debug`），或在
`unixnu.toml` 的 `args` 里临时加上：

```
initcall_debug efi=debug
```

默认 msm 路径只需要：

```
iommu.passthrough=0
```

`efifb-fallback` 才额外需要：

```
msm.modeset=0
initcall_blacklist=msm_drm_register,disp_cc_sm8550_driver_init
```

`iommu.passthrough=1` 在 UEFI 交接后会导致 USB 枚举失败；`msm` 显示驱动会让启动中途掉显示。

### ESP 写坏了

优先在仍能启动的 Fedora 里修：

```sh
mount -t vfat /dev/sda34 /boot
# 从项目 artifacts/esp 或备份恢复 EFI/ 目录
sync
```

如果 Fedora 也起不来，进 TWRP 用 `dd` 写回 ESP 镜像，或在 fastboot 下重新走 ABL 直启镜像恢复访问。

## 禁止操作

- `fastboot flash all`、`flash_all`、`clean all`
- 刷 `persist`、`modemst1/2`、`fsg`、`fsc`、`userdata`、`super`
- 在 Android 运行时对 `/dev/block/sda` 写 GPT
- 用 512 B 扇区格式化 ESP

## 需要保留的证据

出问题时保留：

```sh
fastboot getvar all
adb shell 'dd if=/dev/block/sda of=/tmp/gpt.bin bs=4096 skip=1 count=5'
adb pull /tmp/gpt.bin
```

以及串口/屏幕日志、`dmesg`、`journalctl -b`。没有证据时不要连续重刷同一镜像。
