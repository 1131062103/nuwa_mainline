# 上游化清单

本地补丁集中在 `kernel/patches/0001-nuwa-kernel-support.patch`（约 4900 行）。
目前是一整块，便于设备 bring-up，但不适合直接上游。按子系统拆分和提交顺序如下。

| 区域 | 文件/内容 | 上游目标 | 阻塞点 |
| --- | --- | --- | --- |
| DTS | `sm8550-xiaomi-nuwa-ufs.dts`（UFS、面板、USB、音频） | `linux-arm-msm` / qcom DTS | 需要 binding 对齐、节点顺序/命名审查 |
| 面板/DSI | `panel-samsung-amb673cp01-m2.c`、DSI host/PHY 调参 | `dri-devel` | 面板 binding、时序/PHY 参数来源 |
| DPU | `msm_dpu` 相关改动 | `dri-devel` | 需要与 msm 维护者确认 UEFI/efifb 场景 |
| USB | DWC3/PHY、g_ether 名称 | `linux-usb` | PHY 调参需要实测数据；名称改动可单独提交 |
| interconnect/SMMU | `icc`、`arm-smmu-qcom` | `linux-arm-msm` | 需要稳定的 DT 描述 |
| ath11k | PCI/QMI 改动 | `ath11k` | 依赖固件/板级数据 |
| 音频 | `sc8280xp`/`soc-ops` | `alsa-devel` | topology 和 codec 还没打通 |
| EFI console | earlycon/fbcon 2000px 限制 | 不建议上游 | 设备特定；保持本地 |

## 提交计划

1. 先拆 DTS（独立、可编译、可启动）；
2. 再拆面板/DSI（驱动 + binding）；
3. USB/interconnect/SMMU 按子系统分别提交；
4. 每个补丁加 commit message、`Signed-off-by`、`Fixes:`/依赖说明；
5. 用 `scripts/checkpatch.pl` 和 `make dtbs_check` 自检；
6. 维护 `kernel/patches/series` 与上游提交的对应关系。

## 固件

`uefi/firmware/patches/0002-unixnu-clear-before-boot.patch` 是通用的
UniXNU 改进，应向 UniXNU 项目提交 PR；被接受后从本仓库移除。

## 拆分工具

`tools/split-kernel-patches.sh` 可以按子系统把 `0001` 拆成 8 个补丁：

```sh
tools/split-kernel-patches.sh kernel/patches/0001-nuwa-kernel-support.patch \
	out/patches-split --check
```

`--check` 会从固定 base commit 提取被修改的文件、按 `series` 顺序应用拆分后的
补丁，并逐文件与当前 patched tree 比对。当前 29 个 diff 段拆分后可以完全还原
同一棵树；后续给每个补丁补 commit message / `Signed-off-by` 即可进入上游审查。
