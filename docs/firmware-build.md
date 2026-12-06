# Mu UEFI 固件构建与可复现性

固件的详细步骤在 `uefi/firmware/README.md`；本文记录可复现性所需的固定项。

## 固定输入

| 项 | 值 |
| --- | --- |
| 上游仓库 | `https://github.com/pubglite55/uefi-nuwa` |
| 上游 commit | `f2e20add976a1736f12817a726fad26956dec8e5` |
| UniXNUPkg 来源 | UniXNU 仓库 `package/UniXNUPkg`（未随上游仓库发布） |
| 本地补丁 | `uefi/firmware/patches/0001-nuwa-uefi-local.patch`、`0002-unixnu-clear-before-boot.patch` |
| 当前镜像 | `Mu-nuwa-handoff-clear-e752e52a.img` |

`UniXNUPkg` 不在上游仓库里，必须从 UniXNU 源码复制到 `uefi-nuwa/UniXNUPkg`。
它的目录哈希、补丁哈希、最终镜像哈希和主机工具版本记录在
`uefi/firmware/manifest.txt`：

```sh
uefi/firmware/make-manifest.sh /path/to/uefi-nuwa
```

构建机上重跑后对比 `manifest.txt`；`unixnu_pkg_sha256` 或补丁哈希变化时，
必须重新做一次 `fastboot boot` 验证。

## 构建环境

- x86_64 Linux，clang/ld.lld（记录在 manifest）
- `edk2-pytool-extensions` / `edk2-pytool-library`
- `antlr4-python3-runtime regex pefile coloredlogs`
- nasm 放在 `Mu_Basecore/BaseTools/Bin/nasm-1`（绕过 NuGet/Mono）
- `build_uefi.py` 去掉 `--update`（见 0001 补丁）

```sh
python3 build_uefi.py -d nuwa -r RELEASE -c
```

## 补丁顺序

1. `0001-nuwa-uefi-local.patch`：仓库根的构建/SimpleFbDxe 改动；
2. `patch -p1 -d UniXNUPkg < 0002-unixnu-clear-before-boot.patch`：
   选完清屏 + `StartImage` 前 `ClearScreen`/光标复位。

## 上游化

`0002` 是通用的 UniXNU 行为改进（交接前清屏），应向 UniXNU 项目提交；
在提交被接受前，本仓库固定该补丁。上游仓库的 `--update`/nasm 问题是构建环境
问题，不向上游提交。
