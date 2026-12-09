# Kernel patch series

`series` is the apply order, and this directory is the **source of truth**.
The former monolithic `0001-nuwa-kernel-support.patch` was split into the
eight subsystem patches below; it remains in git history and can be
regenerated for review with `./build.sh patches-merge`.

| Patch | Contents |
| --- | --- |
| `01-arch.patch` | `NUWA_FORCE_BUILTIN_DTB` 机制、`arch/arm64` 内建 DTB 接线 |
| `02-drm.patch` | msm DSI/PHY、DPU atomic、Samsung AMB673CP01 面板 |
| `03-usb.patch` | DWC3 core/qcom、ep0、gadget |
| `04-soc.patch` | interconnect、arm-smmu-qcom |
| `05-wifi.patch` | ath11k PCI/QMI（WCN7850 实际由 ath12k 驱动） |
| `06-audio.patch` | `sc8280xp` 与 `soc-ops` |
| `07-dts.patch` | `sm8550-xiaomi-nuwa-ufs.dts` 与 DTS Makefile |
| `08-other.patch` | USB2 PHY、WCN pwrseq、`drm_mipi_dsi.h` |
| `09-battmgr-xiaomi-input-suspend.patch` | `qcom_battmgr`：小米属性号位移双向修正、setter 返回真实错误、BC_XM_GET/SET(0x50/0x51) 与 `input_suspend` debugfs（电池保护用） |
| `0002-nuwa-usb-gadget-name.patch` | g_ether 名称 `nuwa` / `nuwa linux`；boot-dev 跳过 |

## 修改流程

1. 在 scheme 分支上 `./build.sh sources`，编辑 `work/linux`；
2. 运行 `./build.sh patches-regen`：它会用固定提交 + scheme 补丁做基线，
   重新生成受影响的子补丁，并在写回前应用验证；
3. `git diff kernel/patches` 审查后提交。

`patches-regen` 不会吸收 `uefi/patches/` 或 `0002` 的改动——这些文件归各自
补丁所有，直接编辑对应补丁。整块补丁只用于审查/上游：

```sh
./build.sh patches-merge          # out/patches-monolithic/0001-nuwa-kernel-support.patch
```

`tools/split-kernel-patches.sh` 仍保留，用于把外部已有的整块补丁拆成同样
的 8 组；它不再有默认输入，必须显式给出整块补丁路径。
