# 备选启动项（占位）

当前只维护一条已验证的 UEFI Linux 启动路径：

```
Mu UEFI → UniXNU → ESP 上的 EFI-stub 内核
```

第二个 UEFI 启动方案尚未决定，先保留这个位置。不要再复制一份内核构建脚本；候选方案应当复用 `kernel/` 的补丁和 `uefi/build.sh` 的输出，只增加启动器/菜单层。

可能的候选（未选型、未验证）：

- 把内核打成 UKI，由 systemd-boot 或 UniXNU 直接加载；
- 保留 EFI-stub，但把 initramfs 从内建改为外部 UKI initrd；
- 让 ESP 上多一个可回退的旧内核条目。

约束：

- 不修改 Android A 槽和 `userdata`。
- ESP 写入后必须校验；大镜像不用 fastboot 一次性下载。
- 不把未验证的候选加入 `unixnu.toml` 默认项。
