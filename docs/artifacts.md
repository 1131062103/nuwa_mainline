# 二进制产物管理

## 现状

以下大文件目前在 git 历史中：

- `uefi/artifacts/NUWA-Linux-7.3.0-sm8550.efi`（约 44 MB）
- `uefi/firmware/Mu-nuwa-*.img`（约 2.1 MB/个）
- `uefi/config/initramfs-verified.cpio`（约 2 MB）

它们让分支 checkout 和 CI 变慢，也让每次发布持续膨胀历史。

## 目标

- 仓库只保留 `SHA256SUMS`、known-good 指针和生成脚本；
- 二进制放到 Git LFS 或 GitHub Release 附件；
- 已发布产物仍可通过哈希验证和回滚。

## 实测：LFS 对这个仓库反而更大

2026-12-06 在镜像 clone 上用 `git lfs migrate info --everything` 预览：

```text
*.efi   220 MB   5/5 files
*.img   106 MB   8/8 files
```

也就是会把 **326 MB** 的二进制移入 LFS；而当前整个仓库的 pack 只有约
**61 MB**——因为 git 对相似的 EFI/IMG 做 delta 压缩非常有效，LFS 则是按版本
存整份对象，不做跨版本 delta。对这个“同一镜像反复小改”的仓库，LFS 会让
clone/带宽和存储都变大。

**因此默认建议用 GitHub Release 附件**：每个版本只上传当前 EFI/IMG 和
`SHA256SUMS`，仓库历史里已有的二进制保留不动，不再新增。LFS 只作为将来
二进制不再高度相似时的备选。

## LFS 迁移（需要维护窗口）

历史重写会影响所有分支和远端，**不要在未确认时执行**。`tools/lfs-migrate.sh`
默认只做 `git lfs migrate info` 预览：

```sh
# 安装 git-lfs 后
tools/lfs-migrate.sh                 # 预览
tools/lfs-migrate.sh --apply         # 真正重写历史（会要求输入 APPLY）
```

迁移后需要强推所有分支，并通知其他使用该仓库的机器重新 clone。迁移脚本会
添加 `.gitattributes`：

```
*.efi filter=lfs diff=lfs merge=lfs -text
*.img filter=lfs diff=lfs merge=lfs -text
```

## 发布附件方案（不重写历史）

如果不想重写历史：

1. 在 GitHub Release 上传 EFI/IMG，附 `SHA256SUMS`；
2. 仓库里的 `SHA256SUMS` 和 `docs/verification.md` 记录哈希；
3. 部署脚本从 Release 下载并校验，再走 `deploy`/`flash`。

两种方案二选一；在新的二进制入库前先确定。
