# 分支工作流

## 分支职责

| 分支 | 内容 |
| --- | --- |
| `main` | 共享基线：`tools/`、`rootfs/`、`config/`、`kernel/patches/`、`docs/` |
| `boot-dev` | ABL 直启方案（`boot/`） |
| `uefi-dev` | UEFI 方案（`uefi/`） |

共享文件必须先在 `main` 修改，再合并到两个 scheme 分支；不要在 scheme 分支上
直接改 `tools/`/`rootfs/`，否则会漂移。

## 同步流程

```sh
# 在 main 的 worktree 修改共享文件
git switch main
$EDITOR tools/...
git commit -m "..."
git push origin main

# 合并到两个方案分支
for b in boot-dev uefi-dev; do
	git switch "$b"
	git merge main
done
```

检查漂移：

```sh
tools/check-branches.sh          # 默认对比 main
tools/check-branches.sh origin/main
```

## 推送

三个分支一起原子推送（要么全成功，要么全不变）：

```sh
git push --atomic origin main boot-dev uefi-dev
```

远端目前只有 `boot-dev`；这次会创建 `main` 和 `uefi-dev`，并触发 CI。
HTTPS 远端需要 token/credential helper，或改用 SSH URL；本机没有保存凭据时
`git push` 会提示输入。

## 产物

- `uefi/artifacts/`、`boot/artifacts/` 只保存**已验证**的产物；`out/` 是临时构建。
- 二进制通过 Git LFS/发布附件管理（见 `docs/artifacts.md` 的计划）；
  仓库内至少保留 `SHA256SUMS` 和 known-good 指针。
- `./build.sh release` 才覆盖 artifacts；`all`/`image` 只写 `out/`。

## CI

`.github/workflows/ci.yml` 在 push/PR 上运行：

- shellcheck 和菜单 TOML 解析；
- 产物 `./build.sh verify`；
- 用固定内核 commit 材质化并应用补丁系列；
- 方案分支上的交叉编译（`./build.sh kernel`）。

硬件启动验证不在 CI 内，部署后运行：

```sh
tools/verify-live.sh root@192.168.42.1
```
