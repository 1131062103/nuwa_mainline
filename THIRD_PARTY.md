# 第三方组件

| 组件 | 来源 | 许可 |
| --- | --- | --- |
| Linux 内核 | `alfaonyt/nuwa-mainline` 7.3，提交见 `config/device.env` | GPL-2.0 |
| 内核补丁 | 本项目，基于上述内核 | GPL-2.0 |
| BusyBox（initramfs） | 原 nuwa 诊断工程中的静态 aarch64 构建 | GPL-2.0 |
| Mu UEFI / EDK2 | `pubglite55/uefi-nuwa`，基于 Project Mu / TianoCore | BSD-2-Clause-Patent（各文件保留原声明） |
| UniXNU | `UniXNU/UniXNU` / `UniXNU-nuwa` | 见上游仓库 |
| Fedora 45 rootfs | 用户设备上的独立安装，不在本仓库 | Fedora 各包许可 |

仓库不包含 Android 原厂镜像、`persist`/`modemst*` 等设备私有数据，也不包含 Fedora rootfs 大包。

`kernel/initramfs/base/bin/busybox` 是预编译二进制，SHA256 记录在 `kernel/README.md`。如果要从源码重建，应使用 BusyBox 的 GPL 源码并保留相同功能集；二进制本身不再单独附带源码副本。
