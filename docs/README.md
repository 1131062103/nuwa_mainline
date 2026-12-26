# 文档索引

| 文档 | 什么时候看 |
| --- | --- |
| [reproduce.md](reproduce.md) | 想从头复现构建、找外部输入和已验证哈希时先看这里 |
| [architecture.md](architecture.md) | 先理解两个方案的启动链和共同层 |
| [partitions.md](partitions.md) | 改分区、校验 GPT、处理 ESP 之前 |
| [build.md](build.md) | 第一次构建、复现镜像、换机器 |
| [source.md](source.md) | 内核源码在哪、为什么不在仓库、如何导出源码包 |
| [recovery.md](recovery.md) | 进不了系统、回 Android、槽位异常 |
| [rootfs.md](rootfs.md) | 安装/迁移 Fedora rootfs、fstab、网络、模块 |
| [verification.md](verification.md) | 本次构建的哈希、重复打包和 ESP 校验结果 |
| [status.md](status.md) | 当前已验能力、已知缺口、上机检查清单 |
| [branches.md](branches.md) | 单主干开发、scheme 选择和 CI 规则 |
| [firmware-build.md](firmware-build.md) | Mu 固件的固定输入、manifest、构建环境 |
| [modules.md](modules.md) | 模块 ABI、重编和安装 |
| [artifacts.md](artifacts.md) | 二进制产物、LFS 迁移和发布附件策略 |
| [upstreaming.md](upstreaming.md) | 本地补丁的上游拆分计划 |
| [adr/](adr/) | 已接受的架构决策（efifb、2000px、fbcon 释放、UEFI 默认启动） |

方案细节在对应分支的 `boot/README.md` 和 `uefi/README.md`。
