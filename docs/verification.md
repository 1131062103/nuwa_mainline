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
| 已发布 EFI 内核 | `NUWA-Linux-7.3.0-sm8550.efi`，44,030,464 B，`c24de4c4740fcece6640fcbf5be16971aaf27bd0337572abba9affe5c6565f64`（2026-12-06 21:40 起；此前为 `170d1506…`） |
| 已发布 DTB | `nuwa-ufs.dtb`，144,393 B，`7f34bd398dddbeebba579b58c9cf7bbb17c3a7973a437eeec2b58c6ff6fa5f69` |
| Mu UEFI 固件 | 2,136,064 B，`e752e52a70d44e82ebb8f2db12e0387f8af14133ef7324215a8ba89fc171344c`（交接前清屏；原始 `10c3dc92…` 保留） |
| 重建候选 EFI | 44,030,464 B，`2d6d3e6ffa0d6be4c2f9e6260ed01921625d0f759bc2beaec927ef0e3272b0ff` |
| 内建 init | 重建候选的 `/init` 为 `NUWA rootfs`，带 `/rescue` 回退 |
| ESP 测试镜像 | 320 MiB，FAT32 4K 扇区，`fsck.fat -n` 通过，7 个文件 |

说明：

- `artifacts/` 里保留 **已验证** 的 EFI 内核；`./build.sh all` 只写 `out/`，`release` 才会覆盖发布文件。
- 重建候选与已发布文件的哈希不同，原因是构建时间戳、用户/主机和 initramfs 组合不同；两者版本字符串都是 `7.3.0-sm8550`。
- 重建候选后来在真机上挂起，已于同日定位并修复；见下节。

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

## 2026-12-06 重建挂起定位与修复（已上机验证）

现象：重建的 EFI 内核经 Mu UEFI 启动后约 33 s 日志停止，USB gadget 能枚举但 usb0 不 up；
同一环境下归档的 efi7（`a4d44428…`）可正常启动。

定位过程：

1. 运行中 efi7 的 `/proc/config.gz` 与重建配置只差 `INITRAMFS_SOURCE`、`LOCALVERSION_AUTO`；
2. `drivers/`、`arch/arm64/`、`init/`、`kernel/`、`fs/`、`block/`、`sound/` 等源码逐文件一致，
   DTB 也一致（`7f34bd39…`）；
3. 用同一重建内核，仅把 initramfs 换成从 efi7 镜像提取的原始 cpio → 正常启动
   （构建元数据仍是 `#1 1970`）。

结论：触发点是 **initramfs 的组合**。失败版本的 cpio 比 efi7 少 `/diag-init` 等文件，
解包足迹差一页；Mu UEFI 交接后的某个驱动 initcall 对这点内存布局差异敏感而挂住。
与内核源码/配置无关。

修复：

- 固定 `uefi/config/initramfs-verified.cpio`（1,999,360 B，
  sha256 `81db44309372e7a17303de9722ee6257facfada6fdcb0bd400cd32f62469dea6`），
  当时 `uefi/build.sh` 默认使用它；22:20 验证组合 initramfs 后改为默认组合树，
  pinned cpio 仅作为 `USE_VERIFIED_INITRAMFS=1` 的回退；
- `tools/mkinitramfs.sh` 重建 git 丢失的空目录（dev/proc/run/sys/tmp）并断言；
- `init-rootfs` / `rescue` 挂载前自建目录，`exec >/dev/tty0` 加存在性保护；
- `uefi/build.sh` 部署/打包时把 DTB 同时放到 `/EFI/UniXNU/`（菜单相对路径目录）和 ESP 根。

上机验证（2026-12-06 20:40）：

| 项 | 结果 |
| --- | --- |
| 项目构建产物 | `170d1506450003bc7a8bd9d786b563c827276695e4b8aef6acb5146251bc93bb`（44,030,464 B） |
| 启动 | Mu UEFI → UniXNU 默认 `fedora`，约 60 s 到 SSH |
| 内核 | `7.3.0-sm8550 #1 ... 1970`，cmdline 与 `uefi/config/unixnu.toml` 一致 |
| 系统 | systemd running、无失败单元、67 模块、WiFi ath12k 固件、usb0 192.168.42.1、SSH |

`uefi/artifacts/` 已更新为该产物；历史 known-good efi7（`a4d44428…`）保留在 ESP 的
`known-good` 菜单项和归档中。

## 2026-12-06 21:40 UEFI 控制台显示修复（已上机验证）

现象：

1. 内核日志从屏幕底部开始、往上滚动，菜单残留在上方；
2. 进入系统后，任何内核日志都会让 orbital 画面整体往上顶；
3. 3200 高的文本区会画进面板不显示的底部区域。

根因：

- UEFI 路线是 `efifb`，fbcon 与 orbital 共用同一块 framebuffer；
  fbcon/EFI earlycon 每次滚动都会 `memmove` 整块 framebuffer。
- 正常菜单项带着 `keep_bootcon`，EFI earlycon 一直存活，持续滚动整屏。
- `earlycon=efifb` 默认从屏幕底部开始写并向上滚动。
- 3200 的 console 不受面板可见区域限制。

修复：

- `uefi/patches/0001-nuwa-console-topdown.patch`：
  EFI earlycon 从顶部开始、滚动范围限制在 2000px；fbcon 的 rows 限制在
  2000px（framebuffer 本身仍是 3200，orbital 可全屏）。
- `uefi/config/unixnu.toml`：fedora/known-good 使用 `loglevel=6`，去掉
  `keep_bootcon`/`ignore_loglevel`；`debug` 项保留 verbose 参数。
- `rootfs/nuwa-fbcon-release`：`Orbital` 启动后解绑 fbcon（msm/efifb 两条路径都适用）。
- 固件 `Mu-nuwa-handoff-clear-e752e52a.img`：选完清屏，`StartImage` 前再次
  `ClearScreen` 并复位光标，UEFI bring-up 输出不再留在屏幕上。

验证（2026-12-06 21:40，真机）：

| 项 | 结果 |
| --- | --- |
| 内核 | `c24de4c4740fcece6640fcbf5be16971aaf27bd0337572abba9affe5c6565f64` |
| 固件 | `e752e52a70d44e82ebb8f2db12e0387f8af14133ef7324215a8ba89fc171344c` |
| efifb | `mode is 1440x3200x32`，`Console: switching ... 90x62` |
| fb0 | `1440,3200` |
| `vtcon1` | orbital 启动后 `bind=0`（fbcon 已释放） |
| cmdline | `earlycon=efifb console=tty0 loglevel=6 ...`，无 `keep_bootcon` |
| 用户观察 | 菜单清屏后日志从顶部向下增长；orbital 不再被顶起；启动明显变快 |

回退：菜单 `known-good efi7`（`a4d44428…`）；ESP 只保留主内核与 known-good，
两个中间测试镜像（`prev`、`test-noclamp`）已删除。

## 2026-12-06 21:50 userspace 启动与 A/B 重试计数

- `nuwa-audio.service` 从 `Type=oneshot` 改为 `Type=simple`：ADSP/声卡模块
  在后台加载，`multi-user.target`/`graphical.target` 不再等它（原先
  `nuwa-audio.service` 在 critical chain 上占 59.3 s）。
- 安装 Fedora 的 `qbootctl`，`qbootctl -m b` 已把 b 槽标记为
  `Successful: 1`；`nuwa-boot-success.service` 每次启动自动执行，
  ABL 不再扣减 `slot-retry-count:b`。

验证：

```text
$ qbootctl -n b
SLOT _b: is marked successful
$ systemctl show -p Type nuwa-audio.service
Type=simple
```

实测（2026-12-06 22:05，重启后）：

```text
Startup finished in 511ms (kernel) + 20.903s (userspace) = 21.415s
graphical.target reached after 6.674s in userspace
critical-chain: multi-user -> nuwa-usb-replug 5.065s；无 nuwa-audio
```

对比修复前的 `9.280s (kernel) + 1min 4.590s (userspace) = 1min 13.870s`。
kernel 时间大幅下降也来自 fbcon 不再把整屏滚动刷到 framebuffer。

## 2026-12-06 22:20 msm DRM 与组合 initramfs 验证

| 测试 | 菜单项 | 结果 |
| --- | --- | --- |
| 组合 initramfs | `initramfs-test`（5） | 正常启动；`CONFIG_INITRAMFS_SOURCE` 指向组合树；SSH 25s；无失败单元 |
| msm DRM | `msm-drm`（4） | 正常进入系统；Orbital 侧边栏不透明，和 boot_b 一致 |

msm 测试的 SSH 短暂可见后断开，是用户主动关机，不是崩溃。

结论：

- 组合 initramfs（含 `/diag-init`）可以作为默认，不再需要 pinned cpio；
- 去掉 `msm.modeset=0` 和 `initcall_blacklist` 后，msm DRM 可以正常接管显示。

据此默认改为：

- `fedora` = msm 参数；
- `efifb-fallback` = 旧参数（`msm.modeset=0` + blacklist）；
- 主内核 = `b424b0fd2fa6652a445cf2ece4c61b6d63a39c73257cae1700455a1569e20d6b`（组合 initramfs）；
- `nuwa-fbcon-release` 去掉 `EFI VGA` 限制，msm/efifb 两条路径都适用。

## 2026-12-06 22:40 写入 boot_b（UEFI 默认启动，已上机验证）

```sh
fastboot flash boot_b uefi/firmware/Mu-nuwa-handoff-clear-e752e52a.img
fastboot --set-active=b
fastboot reboot
```

结果：ABL 直接进入 UniXNU；默认 `fedora`（msm + 组合 initramfs）启动，
SSH 约 30 秒，`systemd running`，0 失败单元，`fb0=msmdrmfb 1440x3200`，
`qbootctl -n b` 为 successful，`printk=1`、`vtcon1=0`。

boot_b 原内容备份：`/tmp/nuwa-backup/boot_b-20261206-221054.img`
（sha256 `33f279c7f82b2b4bcfa56dfea8a49143ebd3e9f3f237f8c3cdcdc46372fc09fd`）。

## 2026-12-06 22:45 Type-C/充电状态

在 UEFI 默认（msm + 组合 initramfs）下：

```text
qcom-battmgr-bat:  STATUS=Charging  CHARGE_TYPE=Fast  CURRENT_NOW=-846000
qcom-battmgr-usb:  ONLINE=1         VOLTAGE_NOW=4719000  CURRENT_NOW=353000
ucsi-source-psy:   ONLINE=1         VOLTAGE_NOW=5000000
typec/ucsi/fsa4480 dmesg lines: 3（均为 boot 时 DT 依赖环 warning）
```

之前的 typec/power_supply 刷屏没有复现；`typec-mux@42` 与
`pmic-glink/connector@0` 的依赖环由内核修复，留作后续 DT 清理。

## 2026-12-06 22:50 模块 ABI 验证

`tools/build-modules.sh` 在 uefi-dev 的 msm + 组合 initramfs 配置上完整构建并暂存：

- 962 个模块（`CONFIG_MODULE_COMPRESS_ZSTD`），`out/modules-7.3.0-sm8550/` 共 58 MB；
- `depmod -b` 成功，`modules.dep`/`modules.alias` 已生成，`build`/`source`
  宿主链接已删除；
- 抽样 `usbnet.ko.zst` 的 vermagic 为
  `7.3.0-sm8550 SMP preempt mod_unload aarch64`，与设备 `/lib/modules/7.3.0-sm8550`
  中 ath12k 的 vermagic 完全一致；
- `CONFIG_MODVERSIONS` 和 `CONFIG_MODULE_SIG` 均未启用，模块只受精确 vermagic
  约束；构建警告仅来自本地触摸/音频驱动，没有符号错误。

首次构建是串行的，约 17 分钟；`tools/build-modules.sh` 已改为
`make -j$(nproc)`（可用 `JOBS=` 覆盖）。安装到设备仍按 `docs/modules.md` 的
rsync 流程，建议先备份设备上的 `/lib/modules/7.3.0-sm8550`。

## 2026-12-06 22:55 源码导出与 CI lint

- `./build.sh source-path` 返回 `work/linux`；`./build.sh source-archive`
  生成 `out/nuwa-linux-7.3.0-sm8550-uefi-source.tar.zst`，
  243,169,885 B，sha256 `517cac8f…`；
- 包内 `nuwa-linux-7.3.0-sm8550-uefi/` 含完整已打补丁源码、最终 DTS 和
  `SOURCE.txt`（提交 + 3 个补丁的 SHA256）；
- 按 CI 的 lint 步骤在本地运行 `shellcheck -S error`（build.sh、tools/*.sh、
  rootfs/*），通过；
- LFS 预览：5 个 EFI + 8 个 IMG 共 326 MB，而当前仓库 pack 约 61 MB，
  结论见 `docs/artifacts.md`：默认改用 Release 附件，不做 LFS 历史重写。

## 2026-12-06 23:30 拆分补丁序列成为 source of truth

- `kernel/patches/` 现在是 `01-arch` … `08-other` + `0002`，
  `series` 为应用顺序；整块 `0001` 已从工作树删除（仍在 git 历史中）。
- `tools/regen-kernel-patches.sh` 以“固定提交 + scheme 补丁 + 0002”为基线，
  对比编辑后的 `work/linux`，重新生成 8 个子补丁；写回前会用新序列
  重新应用并逐文件比较。临时树默认放 `/var/tmp`，避免耗尽 `/tmp` 的 inode。
- 无编辑时重生成 29 个文件、8 个补丁，验证通过。
- `./build.sh sources --force` 能按 `series` 应用新补丁（uefi 含 0002，
  boot 跳过 0002）；`./build.sh kernel` 重建的 `Image` 为
  `b424b0fd2fa6652a445cf2ece4c61b6d63a39c73257cae1700455a1569e20d6b`，
  与当前部署/已验证内核**逐字节一致**。
- 整块补丁仍可生成：`./build.sh patches-merge`。上游审查时按子系统补
  commit message / `Signed-off-by` 即可。

## 2026-12-06 23:30 版本化 deploy

- `uefi/config/unixnu.toml` 增加 `previous` 项；菜单共 5 项：
  `fedora`、`previous`、`efifb-fallback`、`known-good`、`debug`。
- `./build.sh deploy` 在替换当前内核前，把 ESP 上的旧内核复制为
  `NUWA-Linux-previous.efi`（`cp` + `cmp` + `mv`），最后才原子替换当前内核。
- 已部署验证：
  - `/EFI/Linux/NUWA-Linux-7.3.0-sm8550.efi` = `b424b0fd…`
  - `/EFI/Linux/NUWA-Linux-previous.efi` = `b424b0fd…`（首次部署即当前内核）
  - `/EFI/Linux/NUWA-Linux-efi7-known-good.efi` = `a4d44428…`（未变）
  - `/EFI/UniXNU/unixnu.toml` = `3e6b8c2a…`，5 个 entry id 无重复
- 回退：UniXNU 选 `previous`；更老的回退仍是 `known-good`。
