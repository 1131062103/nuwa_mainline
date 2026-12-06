# 分区

## 最终布局

磁盘为 4 KiB 逻辑扇区，`124,331,008` 个扇区（474.29 GiB）。下表是 2026-12-04 实机可用布局。

| 分区 | LBA 起 | LBA 止 | 扇区数 | 大小 | 文件系统 | 用途 |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| `userdata` | 3,110,976 | 36,665,407 | 33,554,432 | 128 GiB | f2fs | Android `/data` |
| `linux` | 36,665,408 | 124,068,607 | 87,403,200 | 333.417 GiB | ext4 `nuwa-root` | Linux 根 |
| `ESP` | 124,068,608 | 124,331,002 | 262,395 | 1.001 GiB | FAT32 | UEFI 系统分区 |

- `linux` 的 ext4 实际为 `87,400,000` 个 4 KiB 块；分区尾部留约 13 MiB 给元数据余量。
- ESP 从原 `linux` 分区尾部切出，因此它位于整块 UFS 的最后，而不是 Android 前面。
- 其余 Android 分区（`super`、`boot_a`、`persist`、`modemst*`、`frp`、`misc` 等）不变。
- GPT 条目仍为 128 项；主表 LBA 2–5，备份表 LBA 124,331,003–006，备份头 LBA 124,331,007。

机器可读定义在 [`tools/partition/layout.json`](../tools/partition/layout.json)。

## 先备份，再改

所有修改 GPT 的操作都应在 TWRP 或已知可回退的环境中完成。先只读转储：

```sh
adb shell 'dd if=/dev/block/sda of=/tmp/gpt-primary.bin bs=4096 skip=1 count=5'
adb shell 'dd if=/dev/block/sda of=/tmp/gpt-backup.bin  bs=4096 skip=124331003 count=5'
adb pull /tmp/gpt-primary.bin
adb pull /tmp/gpt-backup.bin
sha256sum gpt-primary.bin gpt-backup.bin
```

离线校验：

```sh
python3 tools/partition/verify-gpt.py gpt-primary.bin
```

校验器会检查 GPT 头和条目 CRC，并确认 `userdata` / `linux` / `ESP` 的边界与 `layout.json` 一致。备份 GPT 头位于文件偏移 `4 * 4096`，校验器也支持。

### 恢复 GPT（仅 TWRP）

```sh
adb push gpt-primary.bin /tmp/gpt-primary.bin
adb push gpt-backup.bin  /tmp/gpt-backup.bin
adb shell 'dd if=/tmp/gpt-primary.bin of=/dev/block/sda bs=4096 seek=1          count=5'
adb shell 'dd if=/tmp/gpt-backup.bin  of=/dev/block/sda bs=4096 seek=124331003 count=5'
adb shell sync
```

恢复 GPT 只恢复分区表，不恢复文件系统内容。不要在 Android 运行时写 GPT。

## 调整 ext4 与创建 ESP

只在确认 `linux` 分区已备份或数据可丢时执行。全程在 TWRP / 离线环境，不要挂载 `sda33`：

```sh
e2fsck -f /dev/block/sda33
resize2fs /dev/block/sda33 87400000
mkfs.vfat -F 32 -S 4096 -n ESP /dev/block/sda34
```

`mkfs.vfat -S 4096` 是关键：UFS 逻辑块是 4 KiB，512 B 扇区的 FAT 在这个设备上不能可靠挂载。ESP 建好后可以用 `fsck.fat -n` 只读检查。

## 在 Linux 中访问 ESP

Fedora 正常启动时，ESP 通常挂在 `/boot`。确认：

```sh
findmnt /boot
ls /boot/EFI/UniXNU /boot/EFI/Linux
```

如果 `/boot` 没有自动挂载，手动挂载：

```sh
mount -t vfat /dev/sda34 /boot
```

UEFI 方案只写 ESP 和正常的根分区挂载，不写 Android 分区，也不改槽位。

## 大镜像写入规则

fastboot 的 `max-download-size` 小于 ESP 镜像时，客户端会切成 sparse，实际落盘可能和主机文件不一致。规则：

1. 大于 256 MiB 的 ESP/rootfs 镜像，优先在运行中的 Linux 里 `scp` + `dd` / 文件复制。
2. 写入后必须 `sha256sum` 校验；ESP 镜像按分区范围比较哈希。
3. 小内核和 UEFI 固件（< 64 MiB）可以用 `fastboot boot` / `fastboot flash`。

## 槽位

- Android 在 A 槽；Linux 开发在 B 槽。
- B 槽连续失败约 7 次会被 ABL 标记 unbootable 并停在 fastboot。
- 恢复：`fastboot --set-active=b` 重置重试计数，再 `fastboot reboot`。
- 回 Android：`fastboot --set-active=a`，再 `fastboot reboot`。

不要通过改 GPT 或 `misc` 来“修复”槽位；优先用 fastboot 的槽位命令。
