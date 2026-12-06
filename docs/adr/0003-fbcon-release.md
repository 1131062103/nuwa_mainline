# ADR 0003：Orbital 启动后释放 fbcon

- 状态：接受（2026-12-06）
- 相关：`rootfs/nuwa-fbcon-release`、`rootfs/nuwa-fbcon-release.service`

## 背景

fbcon 的滚动实现是 `memmove` framebuffer 的文本区；UEFI 路线里 Orbital 也画在
同一块显示内存上。任何 printk 都会让 Orbital 的画面整体上移。`keep_bootcon`
还会让 EFI earlycon 一直存活，进一步放大这个问题。

## 决策

- 正常菜单项：`loglevel=6`，不使用 `keep_bootcon`/`ignore_loglevel`；
- `nuwa-fbcon-release` 等 `Orbital` 进程出现后：
  1. 解绑 `vtcon*` 中 name 为 `frame buffer device` 的控制台；
  2. 把 `kernel.printk` 的 console level 设为 1（只保留 emergency）；
- 脚本只对 `EFI VGA` framebuffer 生效，boot_b 的 msm DRM 路径直接退出。

第二步是必要的兜底：后续 VT/DRM 操作可能把 fbcon 重新绑回去，但 console
loglevel=1 保证普通日志不会再上屏。

## 后果

- Orbital 不再被日志顶动，屏幕无 console 干扰；
- 系统异常时只有 emergency 级别会显示，完整日志仍在 dmesg/journal；
- 调试时使用菜单的 `debug` 项（保留 verbose 参数）。

## 更新（2026-12-06 22:20）

msm 成为默认后，脚本去掉了 `EFI VGA` 限制，在 Orbital 启动后对任何
framebuffer console 生效；如果 Orbital 没出现（rescue/headless）则不动控制台。
