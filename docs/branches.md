# 开发工作流

## 单主干

`main` 是唯一长期分支，同时包含共享工程和两个启动方案：

| 目录 | 方案 |
| --- | --- |
| `boot/` | ABL 直启方案（Android boot.img） |
| `uefi/` | UEFI 方案（Mu UEFI + UniXNU + ESP） |

方案用 `./build.sh` 前面的 scheme 参数选择，默认 `uefi`：

```sh
./build.sh uefi kernel      # 或直接 ./build.sh kernel
./build.sh boot all
```

也可以设置 `NUWA_SCHEME=boot` 环境变量；直接运行 `./uefi/build.sh` 或
`./boot/build.sh` 时脚本会使用各自方案作为默认值。

`boot/` 和 `uefi/` 各自保存补丁、配置、菜单和 `artifacts/`；共享的内核补丁、
initramfs 基础树、rootfs、工具和文档统一在顶层维护。

## 产物

- `uefi/artifacts/`、`boot/artifacts/` 只保存**已验证**的产物；`out/` 是临时构建。
- 二进制通过 Git LFS/发布附件管理（见 `docs/artifacts.md` 的计划）；
  仓库内至少保留 `SHA256SUMS` 和 known-good 指针。
- `./build.sh <scheme> release` 才覆盖 artifacts；`all`/`image` 只写 `out/`。

## CI

`.github/workflows/ci.yml` 在 push/PR 上运行：

- shellcheck 和菜单 TOML 解析；
- 两个方案的产物 `./build.sh uefi verify`、`./build.sh boot verify`；
- 用固定内核 commit 材质化并应用补丁系列（matrix: uefi / boot）；
- 交叉编译内核（matrix: uefi / boot）。

硬件启动验证不在 CI 内，部署后运行：

```sh
tools/verify-live.sh root@192.168.42.1
```

## 推送

```sh
git push origin main
```

远端只保留 `main`；旧的 `boot-dev` / `uefi-dev` 分支已合并进 `main`，可在远端删除。
