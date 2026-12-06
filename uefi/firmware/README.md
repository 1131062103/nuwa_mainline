# Mu UEFI 固件

## 已知可用镜像

| 文件 | sha256 | 说明 |
| --- | --- | --- |
| `Mu-nuwa-handoff-clear-e752e52a.img` | `e752e52a70d44e82ebb8f2db12e0387f8af14133ef7324215a8ba89fc171344c` | 当前版本：UniXNU 交接前清屏 |
| `Mu-nuwa-screenlog-10c3dc92.img` | `10c3dc9282029deedb782e1068e5fa82174d12ba32b09365cb943c4039a3ddfd` | 原始带屏幕日志版（回退用） |

两者都是 Android bootimg（header v1）格式的 RAM 镜像，正常用：

```sh
fastboot boot Mu-nuwa-handoff-clear-e752e52a.img
```

不要默认写入 `boot_b`；UEFI 只是开发/备用路线，ABL 直启仍是稳定的日常方案。

## 相对 10c3dc92 的改动

`e752e52a` 只改 UniXNU 的交接显示，不动驱动和启动逻辑：

1. 选定条目后立刻清空 GOP 菜单（`UniXNULib` 的 `UniXNUUiClear`）；
2. `StartImage` 前再次 `ConOut->ClearScreen` 并把文本光标复位到左上角，
   `UNIXNU: starting ...` 等 bring-up 输出也不会留在屏幕上。

这样内核从全黑屏幕开始，earlycon/fbcon 的日志从顶部向下增长。

## 源码

- 仓库：`https://github.com/pubglite55/uefi-nuwa`
- 固定提交：`f2e20add976a1736f12817a726fad26956dec8e5`
- 本目录补丁：
  - `patches/0001-nuwa-uefi-local.patch`（构建环境 / SimpleFbDxe，应用到仓库根）
  - `patches/0002-unixnu-clear-before-boot.patch`（UniXNU 清屏，应用到 `UniXNUPkg/` 根）

`0001` 相对上游做三件事：

1. `nuwa.dsc` / `DXE.inc` 无条件使用 `SimpleFbDxe`，不再使用高通 `DisplayDxe`；
2. `DeviceBuild.py` 不强制 openssl 子模块；
3. `build_uefi.py` 去掉 `--update`（NuGet 需要 Mono，构建机上不可用）。

`DXE.inc` 里还保留了 `PILDxe` / `PILProxyDxe` 的注释。它们负责 ADSP/GPU/相机固件加载；当前 UEFI 只用于启动 Linux，所以不启用。

## 构建（x86_64 Linux）

```sh
git clone --depth 1 --recurse-submodules --shallow-submodules \
  https://github.com/pubglite55/uefi-nuwa.git
cd uefi-nuwa
git checkout f2e20add976a1736f12817a726fad26956dec8e5

# 上游缺少 UniXNUPkg：从 UniXNU 仓库的 package/ 下复制
#   将 UniXNU-main/package/UniXNUPkg 放到 uefi-nuwa/UniXNUPkg
git apply --whitespace=nowarn /path/to/patches/0001-nuwa-uefi-local.patch
patch -p1 -d UniXNUPkg < /path/to/patches/0002-unixnu-clear-before-boot.patch

python3 -m pip install --user edk2-pytool-extensions edk2-pytool-library \
  antlr4-python3-runtime regex pefile coloredlogs

python3 build_uefi.py -d nuwa -r RELEASE -c
```

`--update` 会尝试用 NuGet 下载 nasm，在 Linux 上需要 Mono；本项目直接绕过，按上游 `uefi-build.md` 的历史步骤手动放置 `Mu_Basecore/BaseTools/Bin/nasm-1/nasm` 即可。不要求每次都从零构建固件；优先使用上面的已知可用镜像。

## 屏幕日志

`screenlog` 版本的 UniXNU 会把 `entry path`、`initrd published`、`starting` 打印到 UEFI console。出现启动菜单但内核不加载时，先确认这几行，再排查 ESP 路径和 DTB。

注意：正常启动请用 `loglevel=6` 且不要加 `keep_bootcon`（见 `uefi/config/unixnu.toml`）。
`keep_bootcon` 会让 EFI earlycon 一直存活，它每行都会滚动整块 framebuffer，把
orbital 的画面一起顶上去；`debug` 菜单项保留这些参数，仅用于诊断。

## 边界

- 固件只负责 UEFI/BDS/UniXNU，不包含 Linux 内核和 rootfs。
- 不要把 `PILDxe` 当成“音频/相机修复”随手打开；没有匹配的 `uefilpil.cfg` 会直接 panic。
- 改固件后必须重新验证 `fastboot boot`；固件问题不应写进 `boot_b` 影响 ABL 方案。
