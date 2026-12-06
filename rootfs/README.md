# rootfs 小补丁

## USB gadget 重连服务

现象：某些启动/线材组合下，DWC3 gadget 只协商到 full-speed，UDC 状态停在 `default`，主机报：

```
device descriptor read/64, error -71
WARN: invalid context state for evaluate context command
```

手工执行一次 `soft_connect` 断开/重连后恢复，主机重新枚举为 high-speed，`usb0` 正常。

安装到运行中的 Fedora：

```sh
sudo install -m 0755 nuwa-usb-replug /usr/local/sbin/nuwa-usb-replug
sudo install -m 0644 nuwa-usb-replug.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now nuwa-usb-replug.service
```

服务只在 UDC 不是 `configured` 时动作，已正常枚举时直接退出。

注意：如果主机已经触发 over-current，先拔掉手机、确认键盘恢复；不要在过流状态下继续插拔。服务只处理 USB gadget 枚举，不处理充电电流协商。

## PMIC RTC 同步服务

`nuwa-rtc-sync` 在支持时把系统时间写回 PMIC RTC；UEFI 主线内核下 RTC 可能不支持
`RTC_SET_TIME`（返回 EINVAL），脚本会记录一行提示并正常退出，不会让 systemd 进入
degraded 状态，时间由用户态 NTP/networkd 兜底。

安装到运行中的 Fedora：

```sh
sudo install -m 0755 nuwa-rtc-sync /usr/local/sbin/nuwa-rtc-sync
sudo install -m 0644 nuwa-rtc-sync.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now nuwa-rtc-sync.service
```

## UEFI framebuffer console 释放服务

UEFI 路线用 efifb，fbcon 和 orbital 共用同一块 framebuffer。内核每打印一行，
fbcon 就把整屏往上滚一行，orbital 的画面会被顶上去；`keep_bootcon` 还会让
EFI earlycon 一直存活，进一步放大这个问题。

`nuwa-fbcon-release` 在 `Orbital` 进程出现后把 fbcon 从 framebuffer 上解绑，
之后任何 printk 都不会再碰 orbital。脚本只对 `EFI VGA` framebuffer 生效，
boot_b 的 msm DRM 路径会直接退出。

安装：

```sh
sudo install -m 0755 nuwa-fbcon-release /usr/local/sbin/nuwa-fbcon-release
sudo install -m 0644 nuwa-fbcon-release.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable nuwa-fbcon-release.service
```

配套的内核/菜单要求：

- 正常菜单项使用 `loglevel=6`，不要 `keep_bootcon` / `ignore_loglevel`；
- 内核把 fbcon 文本区限制在面板可见的顶部 2000px（`90x62`），
  但 framebuffer 仍是 `1440x3200`，orbital 可以全屏。
