# 上游化清单

本地补丁已按子系统拆成 `kernel/patches/01-arch.patch` … `08-other.patch`
（`series` 为应用顺序），另有独立的 `0002-nuwa-usb-gadget-name.patch`。
审查时可以合成整块补丁：

```sh
./build.sh patches-merge   # out/patches-monolithic/0001-nuwa-kernel-support.patch
```

按子系统的上游目标和阻塞点如下。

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

拆分的 8 个补丁就是仓库里的正式序列，不再需要每次从整块补丁拆。修改
`work/linux` 后用 `./build.sh patches-regen` 回写；`--check` 可先预览。
如果拿到外部整块补丁，仍可用 `tools/split-kernel-patches.sh MONOLITH OUT --check`
拆成同样的 8 组（现在必须显式给出整块补丁路径）。

当前 29 个文件拆分后可以完全还原同一棵树；后续给每个补丁补
commit message / `Signed-off-by` 即可进入上游审查。
