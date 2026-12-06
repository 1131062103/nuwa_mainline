# 内核模块 ABI 与重编流程

## 约束

- 内核版本是 `7.3.0-sm8550`，配置**没有** `CONFIG_MODVERSIONS`；
- 模块的 vermagic 必须与运行内核完全一致：
  `7.3.0-sm8550 SMP preempt mod_unload aarch64`；
- 内核一改（包括只改配置或补丁），所有本地模块必须一起重编；
  不要混用旧内核构建的 `.ko`。

Fedora 自带的 67 个模块能加载，是因为 vermagic 匹配；升级内核后它们也需要
对应的模块包。本地/树外模块按下面的流程构建。

## 构建与暂存

先构建内核（同配置、同 scheme）：

```sh
./build.sh kernel
tools/build-modules.sh
```

脚本会：

1. 用 `prepare-kernel-tree` 的同一棵树/配置，`make modules`；
2. `make modules_install INSTALL_MOD_PATH=out/modules-7.3.0-sm8550`；
3. 删掉宿主机的 `build`/`source` 符号链接，运行 `depmod -b`；
4. 生成 `modules.manifest`（模块列表 + 版本说明）。

安装到设备：

```sh
# 完整暂存树有 962 个模块；设备当前只保留约 70 个精选模块。
# 整树覆盖会启用大量未使用驱动，通常只安装需要的单个模块：
scp out/modules-7.3.0-sm8550/lib/modules/7.3.0-sm8550/kernel/path/foo.ko.zst \
	root@192.168.42.1:/lib/modules/7.3.0-sm8550/extra/
ssh root@192.168.42.1 depmod -a 7.3.0-sm8550

# 确实需要整树时（先备份）：
# ssh root@192.168.42.1 'cp -a /lib/modules/7.3.0-sm8550 /root/modules-backup'
# rsync -a out/modules-7.3.0-sm8550/ root@192.168.42.1:/
# ssh root@192.168.42.1 depmod -a 7.3.0-sm8550
```

## 注意

- `tools/build-modules.sh` 默认使用 `work/<scheme>-kernel`；用
  `NUWA_MODULE_KDIR` 指定其他构建目录；`JOBS=` 可覆盖并行度；
- 不要把宿主机 `build`/`source` 链接带到设备；
- 如果以后启用 `CONFIG_MODVERSIONS`，这套流程可以放宽，但需要同时处理
  符号 CRC 和模块签名。
