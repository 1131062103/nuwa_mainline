# ADR 0001：UEFI 路线继续使用 efifb 控制台

- 状态：接受（2026-12-06）；2026-12-06 晚 msm DRM 验证通过，默认已切到 msm，efifb 保留为回退。
- 相关：`docs/adr/0002-console-visible-area.md`、`docs/adr/0003-fbcon-release.md`

## 背景

Mu UEFI 通过 GOP 交接一块 framebuffer。Linux 在 UEFI 路线下用
`msm.modeset=0` + `initcall_blacklist=msm_drm_register,disp_cc_sm8550_driver_init`
启动，内核控制台是 `earlycon=efifb` + `console=tty0`（efifb）。

同时 Orbital 使用 Qt EGLFS（`eglfs_kms`，msm DRM card0）。所以当前是
“efifb 控制台 + msm DRM 用户态显示”并存的混合路径。这条路径已经能完整启动，
但 console 与 Orbital 会争用同一块或被一起滚动的 framebuffer，催生了
top-down、2000px 文本区和 fbcon 释放这几个补丁。

## 决策

在 msm DRM 能在 UEFI 交接后稳定接管面板之前，保留 efifb 控制台，并用
最小补丁让控制台行为可预测：

- EFI earlycon 从顶部开始写，只在可见的 2000px 内滚动；
- fbcon 行数限制在 2000px；
- 正常菜单项去掉 `keep_bootcon`/`ignore_loglevel`；
- Orbital 启动后释放 fbcon。

## 后果

- 控制台行为稳定，Orbital 不再被日志顶起；代价是控制台相关补丁必须随内核维护。
- 这不是最终形态。P0 工作项是让 msm DRM 在 UEFI 下完整接管显示；届时可以移除
  这些控制台补丁和 `fbcon-release` 服务。评估入口是菜单里的 `msm-drm` 测试项。

## 更新（2026-12-06 22:20）

菜单 4 的 msm 测试（去掉 `msm.modeset=0` 和 `initcall_blacklist`）正常进入系统，
Orbital 侧边栏不透明，和 boot_b 一致。因此 fedora 默认项改为 msm 参数，
`efifb-fallback` 保留旧参数；控制台补丁继续服务 earlycon 和 efifb 回退路径。
