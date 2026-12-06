# ADR 0002：控制台文本区限制在可见的 2000px

- 状态：接受（2026-12-06）
- 相关：`uefi/patches/0001-nuwa-console-topdown.patch`

## 背景

面板是 1440x3200，但下部约 1200px 不显示（早期调试时确认）。UEFI 路线的
framebuffer 是 1440x3200：

- earlycon 默认从屏幕底部开始写并向上滚动，日志落进不可见区域；
- fbcon 使用完整 3200 高度，滚动时整屏 `memmove`，既慢又会顶动 Orbital；
- 之前的做法是把 `lfb_height` 截到 2000，但这会让所有用户态（包括 Orbital）
  都只剩 2000px。

## 决策

只限制 **控制台文本区**，不改变 framebuffer：

- `earlycon=efifb` 从 `y=0` 开始，滚动范围上限 2000px；
- fbcon 的行数按 `2000 / font_height` 截断（`TER16x32` 下是 62 行）；
- `fb0` 仍是 `1440x3200`，Orbital 可以全屏。

## 后果

- 启动日志从顶部向下增长，`Console: switching ... 90x62`；
- 面板下部不再被控制台写入；
- 如果以后修复/更换面板，需要同时修改 earlycon 和 fbcon 的 2000 常量
  （或改成可配置参数）。

## 更新（2026-12-06 22:20）

msm 成为默认显示路径后，2000px 限制只影响 earlycon/efifb 回退的文本区；
msm 下 Orbital 使用完整 1440x3200。若确认面板下部可用，可在后续评估移除
2000 常量（保留 efifb 回退）。
