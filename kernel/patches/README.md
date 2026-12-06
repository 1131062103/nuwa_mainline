# Kernel patch series

`tools/prepare-kernel.sh` applies these in `series` order (falling back to a
sorted glob when no series file is present).

| Patch | Purpose | Upstream |
| --- | --- | --- |
| `0001-nuwa-kernel-support.patch` | Xiaomi 13 Pro/sm8550 support: built-in DTB, UFS DTS, panel/DSI/DPU, DWC3/PHY, interconnect/SMMU, ath11k, audio | local, not submitted |
| `0002-nuwa-usb-gadget-name.patch` | g_ether manufacturer/product strings `nuwa` / `nuwa linux` | local; boot-dev skips it |

The UEFI-only console patch lives in `uefi/patches/` (see its `series`).
