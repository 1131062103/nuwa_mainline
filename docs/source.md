# 内核源码在哪里

## 结论

本仓库**不保存整棵内核源码树**。内核基线是外部的
[`alfaonyt/nuwa-mainline`](https://github.com/alfaonyt/nuwa-mainline) 7.3 分支，
固定提交写在 `config/device.env` 的 `KERNEL_COMMIT`；本地改动全部在
`kernel/patches/`（以及方案分支的 `uefi/patches/`）。

这是刻意的选择，不是漏放：

- 上游树约 1.8 GB、8 万个文件，整树入库会让 clone、diff 和 CI checkout 都很重；
- 补丁能直接看出我们对上游改了什么，也是以后按子系统上游化的单位；
- `commit + 补丁 SHA256` 可精确复现，比复制一棵会漂移的树更可靠；
- 导出的源码树故意不是 git 仓库，避免 `LOCALVERSION_AUTO` 生成 `-g<sha>`
  后缀，破坏 Fedora 模块的 vermagic；
- GPL 合规只需要“对应源码可获得”：固定提交 + 本仓库补丁即可，发布时也可以
  直接用下面的源码包。

## 查看/使用源码

在 `main` 上（方案用 scheme 参数选择，默认 `uefi`）：

```sh
./build.sh sources          # 导出 KERNEL_COMMIT 并应用 uefi 补丁
./build.sh boot sources     # 导出并应用 boot 补丁
ls work/linux               # 完整源码树
ls work/linux/arch/arm64/boot/dts/qcom/sm8550-xiaomi-nuwa-ufs.dts
```

`work/linux` 是普通目录，不是 git 仓库；要带历史浏览，直接 clone 上游：

```sh
git clone --branch 7.3 https://github.com/alfaonyt/nuwa-mainline.git
git -C nuwa-mainline checkout e61d48846ef61abb72dcaec421a24d07f499b7ed
```

## 导出可分发的源码包

```sh
./build.sh source-archive
# out/nuwa-linux-7.3.0-sm8550-uefi-source.tar.zst
```

包里是已打补丁的完整源码，`nuwa-linux-<release>-<scheme>/SOURCE.txt` 记录
仓库、提交、方案和每个补丁的 SHA256。发布 EFI/镜像时把这个包作为对应源码即可。

2026-12-06 实测（uefi 方案）：243,169,885 B，sha256
`517cac8f04018a033ab0b4b9c62fea31bd2567228bc4ac68f1af0dbe03b7536d`；解包后
包含 `arch/arm64/boot/dts/qcom/sm8550-xiaomi-nuwa-ufs.dts`。`boot` 方案的包
会少一个 `0002` 补丁，哈希不同。

## 关于单文件 DTS

最终 DTS 不是仓库里的独立文件，而是在
`kernel/patches/0001-nuwa-kernel-support.patch` 里。执行 `./build.sh sources`
后位于：

```
work/linux/arch/arm64/boot/dts/qcom/sm8550-xiaomi-nuwa-ufs.dts
```

不要把导出的 DTS 再复制回仓库，否则会和补丁产生第二份会漂移的真相。

## 如果确实要“在 GitHub 上直接看到源码”

推荐的做法仍然是：上游仓库 + 补丁系列。若一定要在项目仓库内浏览，可以给
内核仓库加 submodule（只存一个指针），但需要 `git clone --recursive` 并额外
处理 `LOCALVERSION_AUTO`；本项目目前不采用。
