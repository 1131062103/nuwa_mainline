# battery-guard —— 小米 13 Pro 长期插电电池保护

目标机：`nuwa`（小米 13 Pro，SM8550，Fedora，内核 `7.3.0-sm8550`）。
长期插电时把电量维持在 `UPPER` 以下（默认真实电量 80%），在 `LOWER`（默认 75%）
恢复充电，形成浅充浅放；温度过高时暂停，低电时无条件恢复。

> `UPPER`/`LOWER` 按真实电量（`charge_counter/charge_full`）计算；小米的显示值
> `capacity` 约高 5 个点，所以桌面显示 85% 时真实约 80%，属正常现象。

## 控制机制（2026-12-09 实测）

| 项目 | 结论 |
|---|---|
| 电池 | `/sys/class/power_supply/qcom-battmgr-bat`；`capacity` 是小米的显示 SoC（ui_soc），实测比电荷计高约 5 个百分点；真实 SoC 用 `charge_counter*1000/charge_full` 换算（batt_soc） |
| 唯一可靠开关 | ADSP Xiaomi 私有属性 `BC_XM_SET(0x51)` / `INPUT_SUSPEND(42)`，经补丁 `qcom_battmgr` 暴露为 `/sys/kernel/debug/qcom_battmgr/input_suspend` |
| 写 1 | 立即暂停充电输入：`online=0`、`current_now=0`，整机转电池供电 |
| 写 0 | 立即恢复充电（电脑 SDP 实测约 450 mA 输入） |
| 回读 | 同一属性 GET 返回实际状态，写入后必须回读校验 |
| 不可用 | 上游 `charge_control_end_threshold(0x48)` 在这台固件上只 ACK 不执行；SMART_CHG(112) 也只 ACK 不生效 |

> 必需的内核补丁：`qcom_battmgr` 增加 Xiaomi 属性号位移修正、XM SET/GET
> （0x51/0x50）、`input_suspend` debugfs 接口，以及 setter 返回真实错误。
> 没有补丁模块时，服务会明确报 “input_suspend 不存在”，不会假装成功。

## 策略

| 条件 | 输入 |
|---|---|
| 电量 ≥ `UPPER` | 暂停 |
| 电量 ≤ `LOWER` | 恢复 |
| `LOWER`..`UPPER` 之间 | 保持当前状态（迟滞） |
| 温度 ≥ `TEMP_MAX` | 暂停（锁存） |
| 温度 ≤ `TEMP_RESUME` | 解除温度锁存 |
| 电量 ≤ `FAILSAFE` | 恢复（最高优先级的安全保底） |
| `battery-guard charge N` | 临时恢复 N 分钟 |
| 开机首次运行、电量 < UPPER | 强制恢复，清除重启前可能残留的暂停 |

服务每分钟检查一次；另外在充电器插拔（udev）、模块 probe、系统唤醒后立即检查。

## 安全

- 写失败会重试 5 次并报错，状态以固件回读为准。
- `uninstall`、`clear` 和关机服务都会写 `0`，避免“暂停状态残留导致关机后不充电”。
- 关机服务调用 `shutdown-clear`：先在 `/run/battery-guard/shutdown` 放标记再写 `0`。
  关机过程中 udev/定时器即使再次触发检查，看到标记也只会保持输入打开；标记在
  `/run`（tmpfs），重启自动消失。显式 `clear` 会同时删掉该标记。
- `FAILSAFE` 与温度解除优先于上限；服务停止时输入保持最后一次状态，但定时器/关机服务会兜底。
- 如果长时间看到 `电量 ≤ LOWER` 却仍 `暂停=1`，执行 `sudo battery-guard clear`。

## 文件与权限

| 路径 | 说明 |
|---|---|
| `/opt/phone/battery/battery-guard.sh` | 主脚本，root 所有 |
| `/etc/systemd/system/battery-guard.{service,timer,shutdown.service}` | 软链接到本目录 |
| `/etc/udev/rules.d/99-battery-guard.rules` | 插拔事件触发 |
| `/usr/lib/systemd/system-sleep/battery-guard` | 唤醒钩子 |
| `/usr/local/bin/battery-guard` | 命令入口 |
| `/etc/default/battery-guard` | 阈值配置（root:用户 0664，可直接编辑） |
| `/var/lib/battery-guard/` | 临时解除/温度锁存标记 |
| `/run/battery-guard/` | 日志去重、开机标记、关机标记（tmpfs，重启即清） |

## 安装

1. 安装补丁模块（必须，内核版本精确匹配）：
   ```sh
   sudo cp qcom_battmgr.ko /lib/modules/$(uname -r)/kernel/drivers/power/supply/qcom_battmgr.ko
   sudo depmod -a
   sudo modprobe -r qcom_battmgr && sudo modprobe qcom_battmgr
   ls /sys/kernel/debug/qcom_battmgr/input_suspend
   ```
2. 安装服务：
   ```sh
   sudo /opt/phone/battery/battery-guard.sh install
   ```
3. 查看：
   ```sh
   battery-guard status
   journalctl -t battery-guard -n 50
   ```

## 使用

```sh
battery-guard status          # 普通用户可看（固件原始状态需要 root，普通用户显示服务缓存值）
battery-guard charge 120      # 临时恢复 120 分钟充满
battery-guard auto            # 取消临时恢复
sudo battery-guard clear      # 强制恢复充电输入（安全兜底；电量仍 >= UPPER 时会被定时器/udev 再次暂停）
                              # 要在高电量下持续充电，请用 battery-guard charge N
sudo battery-guard uninstall  # 卸载并恢复充电
```

`/sys/kernel/debug` 整个目录默认是 `0700 root:root`，所以普通用户的 `status`
读不到 `input_suspend` 原始值，会退回显示 `/run/battery-guard/last-state`
里服务最后一次成功写入的状态（标注“缓存”）。服务本身以 root 运行，写入和
回读校验不受影响。

配置改 `/etc/default/battery-guard`，下一次检查（≤60s）生效。

## 已知限制

- 暂停输入时整机由电池供电，电量会在 `UPPER` 与 `LOWER` 之间循环（这是设计目标）。
- 两个电量不是同一套刻度（2026-12-09 实测）：`capacity` 是显示值（ui_soc），
  `charge_counter/charge_full` 是真实电荷（batt_soc）。20 分钟采样里两者以 1%
  为单位同步跳变、恒定相差 5 个点（显示 92 % 时真实 87 %）；小米的 ui_soc 会
  平滑/补偿显示值。服务按真实值控制，所以桌面显示 80–85 % 时，实际在 75–80 %。
  `battery-guard status` 会同时显示这两个数。
- 固件 `charge_counter` 按 mAh 上报（上游驱动未 ×1000），且以满容量的 1%
  （约 45 mAh）为步进；脚本会自动识别 mAh/µAh。
- 暂停状态下 `qcom-battmgr-usb` 的 `online` 也是 0，不能用它判断“是否插着充电器”；
  服务因此不使用 `online` 决定恢复，只用 SoC/温度/保底策略。
- USB 数据连接在暂停输入时可能一并断开；需要持续 SSH 时请优先用 Wi-Fi。
- 固件属性表以本机 ADSP 为准（`INPUT_SUSPEND=42`）；换固件版本后先用
  `battery-guard status` 和 `echo "g 42" > /sys/kernel/debug/qcom_battmgr/xm_set`
  复核。
