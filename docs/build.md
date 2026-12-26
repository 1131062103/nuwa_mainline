# 构建

## 依赖（Fedora 主机）

```sh
sudo dnf install \
  gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu make bc bison flex \
  elfutils-libelf-devel openssl-devel perl python3 dtc mtools dosfstools \
  android-tools
```

另外需要 `mkbootimg` / `unpack_bootimg`（Android tools 包提供）。UEFI 固件从源码重建时还需要 EDK2 的 Python 依赖，见 `uefi/firmware/README.md`。

当前验证过的交叉编译器：

```
aarch64-linux-gnu-gcc (GCC) 16.2.1 20260819
GNU ld 2.46.1
```

换编译器可以构建出可启动内核，但不保证和已发布镜像逐字节一致。

## 源码

仓库不保存整棵内核源码树；源码位置、原因和导出方式见
[source.md](source.md)。以下是最常用的命令。

内核基线固定为 `config/device.env` 中的 `KERNEL_COMMIT`（`alfaonyt/nuwa-mainline` 7.3）。默认会使用本机参考仓库：

```
/run/media/yah/HDD/server/xiaomi13pro/mainline/参考/nuwa-mainline
```

在其他机器上：

```sh
export NUWA_LINUX_SRC=/path/to/nuwa-mainline
./build.sh sources
```

`tools/prepare-kernel.sh` 用 `git archive` 把固定提交导出到 `work/linux`，然后按顺序应用 `kernel/patches/`。源码树**故意不是 git 仓库**，避免 `LOCALVERSION_AUTO` 产生 `-g<sha>` 后缀，导致 Fedora 模块 vermagic 不匹配。补丁和提交的哈希写入 `work/linux.stamp`；补丁变化后会自动重新导出。

## 通用命令

```sh
./build.sh doctor          # 检查工具链、源码和产物
./build.sh sources         # 导出固定内核源码并打补丁
./build.sh source-path     # 打印 work/linux 路径
./build.sh source-archive  # 导出完整已打补丁源码包（对应 GPL 源码）
./build.sh patches-merge   # 把拆分子补丁合成整块，供审查
./build.sh patches-regen   # 从 work/linux 修改回写拆分子补丁
./build.sh clean           # 删除 work/ 和 out/，不动 artifacts/
```

所有方案共用同一个 `main`，用 scheme 参数选择（默认 `uefi`）：

```sh
./build.sh all             # uefi 方案：内核 + DTB + initramfs + EFI
./build.sh kernel          # 只构建内核/DTB
./build.sh image           # 只打包
./build.sh verify          # 校验构建产物
./build.sh release         # 校验 out/ 并复制到 uefi/artifacts/
./build.sh boot all        # boot 方案：内核 + DTB + initramfs + boot.img
```

## boot/（ABL 直启）

```sh
./build.sh boot all
ls -l out/boot/
```

流程：

1. 用 `boot/config/boot.config` 作为完整 kconfig。
2. 打开 `CONFIG_NUWA_FORCE_BUILTIN_DTB=y`，设置 `INITRAMFS_SOURCE` 为生成的 initramfs 目录。
3. 编译 `qcom/sm8550-xiaomi-nuwa-ufs.dtb`，再以 `NUWA_DTB_NAME` 把它嵌入 `Image.gz`。
4. 以 Android header v4、空 ramdisk 打包 `Image.gz`。

关键点：DTB 是编进内核的；boot.img 的 ramdisk 为空。ABL 传进来的厂商 FDT 会被内核忽略。

## uefi/（Mu UEFI + ESP）

```sh
./build.sh all
./build.sh esp
```

流程：

1. 用 `uefi/config/uefi.config`，关闭内建 DTB。
2. 编译 `Image`（EFI-stub PE）和 `nuwa-ufs.dtb`。
3. initramfs 等待 UFS 根分区并 switch_root。
4. 生成 ESP staging 目录和可选的 FAT32 ESP 镜像。

已发布的内核使用固定的 UEFI 参数，见 `uefi/config/unixnu.toml`。不要在没有实测的情况下改 `iommu.passthrough` 或移除显示 blacklist。

## 可复现性

构建统一设置：

- `KBUILD_BUILD_TIMESTAMP='Thu Jan  1 00:00:00 UTC 1970'`
- `KBUILD_BUILD_USER=nuwa`、`KBUILD_BUILD_HOST=nuwa-build`、`KBUILD_BUILD_VERSION=1`
- `CONFIG_LOCALVERSION='-sm8550'`，关闭 `LOCALVERSION_AUTO`
- initramfs 文件 mtime 归零、权限归一
- 同一源码提交、同一补丁序列、同一 kconfig、同一工具链

镜像的 SHA256 记录在各方案目录的 `artifacts/SHA256SUMS`。复现检查：

```sh
./build.sh all
sha256sum out/boot/*.img out/uefi/*.efi
```

如果哈希不同，先比较 `work/linux.stamp`、`aarch64-linux-gnu-gcc --version` 和 kconfig；不要直接把差异归因于“内核不可复现”。

## work/ 与 artifacts/

- `work/`：临时源码树和构建目录，可删除，不提交。
- `out/`：本次构建输出，可删除。
- `artifacts/`：经过验证、带 SHA256 的发布产物，随分支提交。只放最终镜像和清单，不放构建中间文件。
