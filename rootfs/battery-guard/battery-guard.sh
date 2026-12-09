#!/usr/bin/env bash
#
# battery-guard —— 小米 13 Pro (nuwa / SM8550) 长期插电电池保护
#
# 控制机制（2026-12-09 实测，内核 7.3.0-sm8550 + 补丁 qcom_battmgr）：
#   ADSP 充电固件接受 Xiaomi 私有属性 BC_XM_SET(0x51) / INPUT_SUSPEND(42)：
#     写 1 -> 立即暂停充电输入（USB 在线 0、输入电流 0、整机转电池供电）
#     写 0 -> 立即恢复充电
#   固件回读同一属性得到实际状态，因此每次写入都回读校验。
#
#   注：上游 charge_control_end_threshold(0x48) 在这台固件上只 ACK 不执行
#   （soc max 会写进去，但 SMART_CHG 不启用；属性回读被小米属性号位移破坏），
#   所以不再使用。控制入口是 /sys/kernel/debug/qcom_battmgr/input_suspend。
#
# 策略（迟滞）：
#   正常：电量 >= UPPER 暂停输入；降到 <= LOWER 恢复
#   UPPER/LOWER 之间保持当前状态，避免边界抖动
#   温度 >= TEMP_MAX 暂停；<= TEMP_RESUME 解除（锁存）
#   电量 <= FAILSAFE 无条件恢复（安全保底）
#   `battery-guard charge N` 临时恢复 N 分钟
#   开机首次运行：若电量 < UPPER，强制恢复输入，清掉重启前可能残留的暂停状态
#
# 安全：
#   - 写失败会重试并报错；状态以固件回读为准
#   - uninstall / clear / 关机服务都会写 0，避免关机后无法充电
#
set -u

BAT=/sys/class/power_supply/qcom-battmgr-bat
USB=/sys/class/power_supply/qcom-battmgr-usb
SUSPEND=/sys/kernel/debug/qcom_battmgr/input_suspend
CONF=${BATTERY_GUARD_CONF:-/etc/default/battery-guard}
RUN_DIR="${RUNTIME_DIRECTORY:-/run/battery-guard}"
STATE_DIR=${STATE_DIRECTORY:-/var/lib/battery-guard}
OVERRIDE_FILE="$STATE_DIR/override-until"   # 临时解除的截止 epoch
TEMP_LATCH_FILE="$STATE_DIR/temp-cutout"    # 温度停充锁存
FIRST_RUN_FILE="$RUN_DIR/booted"            # 本次启动的首次运行标记
LAST_FILE="$RUN_DIR/last-state"             # 上次判定，仅用于日志去重
SHUTDOWN_FILE="$RUN_DIR/shutdown"           # 关机中：强制保持输入打开（/run 重启即清）

# ---- 默认配置，可被 /etc/default/battery-guard 覆盖 ----
UPPER=80        # 充到该电量(%)就暂停输入
LOWER=75        # 降到该电量(%)恢复充电
TEMP_MAX=45     # 电池温度上限(°C)，达到就暂停输入
TEMP_RESUME=42  # 温度降回该值(°C)以下才解除
FAILSAFE=25     # 硬保底：低于该电量(%)无条件充电

log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >&2; }
rd()  { cat "$1" 2>/dev/null; }

# 解析配置：白名单键 + 纯整数校验。绝不能 source（文件允许普通用户修改）。
load_config() {
  [ -r "$CONF" ] || return 0
  local line key val
  while IFS= read -r line; do
    line=${line%%#*}
    case "$line" in *=*) ;; *) continue ;; esac
    key=${line%%=*}; val=${line#*=}
    key=${key//[[:space:]]/}; val=${val//[[:space:]]/}
    case "$key" in
      UPPER|LOWER|TEMP_MAX|TEMP_RESUME|FAILSAFE) ;;
      *) continue ;;
    esac
    case "$val" in
      ''|*[!0-9]*) log "配置 $key=$val 不是整数，忽略该项"; continue ;;
    esac
    printf -v "$key" '%s' "$val"
  done < "$CONF"

  # 合理性修正
  if [ "$UPPER" -lt 50 ] || [ "$UPPER" -gt 100 ]; then UPPER=80; fi
  if [ "$LOWER" -ge "$UPPER" ]; then LOWER=$(( UPPER - 5 )); fi
  if [ "$LOWER" -lt 5 ]; then LOWER=5; fi
  if [ "$FAILSAFE" -ge "$LOWER" ]; then FAILSAFE=$(( LOWER / 3 )); fi
  if [ "$TEMP_RESUME" -ge "$TEMP_MAX" ]; then TEMP_RESUME=$(( TEMP_MAX - 3 )); fi
}

need_control() {
  if [ ! -e "$SUSPEND" ]; then
    # 尝试挂载 debugfs；失败就直接报错
    if [ -d /sys/kernel/debug ]; then
      mount -t debugfs debugfs /sys/kernel/debug 2>/dev/null || true
    fi
  fi
  if [ ! -e "$SUSPEND" ]; then
    log "错误：$SUSPEND 不存在（qcom_battmgr 补丁模块未加载？）"
    exit 1
  fi
  if [ ! -r "$BAT/capacity" ] || [ ! -r "$BAT/charge_counter" ]; then
    log "错误：电池 sysfs 不可读（驱动/内核变了？）"
    exit 1
  fi
}

# 有效 SoC（整数百分比）。本机固件 capacity 在顶部很粗，用 charge_counter 换算。
read_soc() {
  local cc full cap soc
  cc=$(rd "$BAT/charge_counter"); full=$(rd "$BAT/charge_full")
  cap=$(rd "$BAT/capacity")
  case "$cc" in ''|*[!0-9]*) cc="" ;; esac
  case "$full" in ''|*[!0-9]*) full="" ;; esac
  if [ -n "$cc" ] && [ -n "$full" ] && [ "$full" -gt 0 ]; then
    if [ "$cc" -lt $(( full / 100 )) ]; then
      soc=$(( (cc * 1000 * 100 + full / 2) / full ))   # cc 是 mAh，四舍五入
    else
      soc=$(( (cc * 100 + full / 2) / full ))          # cc 已经是 µAh
    fi
    if [ "$soc" -ge 0 ] && [ "$soc" -le 100 ]; then
      printf '%s\n' "$soc"; return 0
    fi
  fi
  case "$cap" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s\n' "$cap"
}

read_suspend() {
  local v
  v=$(rd "$SUSPEND")
  case "$v" in
    0|1) printf '%s\n' "$v"; return 0 ;;
  esac
  return 1
}

# 临时解除是否仍在有效期；已过期则清理并返回假
override_active() {
  [ -f "$OVERRIDE_FILE" ] || return 1
  local until now
  until=$(rd "$OVERRIDE_FILE"); now=$(date +%s)
  case "$until" in ''|*[!0-9]*) rm -f "$OVERRIDE_FILE" 2>/dev/null; return 1 ;; esac
  [ "$now" -lt "$until" ] && return 0
  rm -f "$OVERRIDE_FILE" 2>/dev/null
  log "临时解除保护已到期，恢复自动保护"
  return 1
}

# 写并回读校验；固件 QMI 偶尔忙，最多重试 5 次
apply_suspend() {
  local want=$1 cur i
  cur=$(read_suspend) || cur=""
  [ "$cur" = "$want" ] && return 0
  for i in 1 2 3 4 5; do
    printf '%s\n' "$want" > "$SUSPEND" 2>/dev/null
    sleep 0.2
    cur=$(read_suspend) || cur=""
    [ "$cur" = "$want" ] && return 0
  done
  log "错误：input_suspend 写入 ${want} 未生效（当前 ${cur:-读不到}）"
  return 1
}

# 单次保护检查（systemd timer / udev / resume 调用，需要 root）
cmd_enforce() {
  need_control
  load_config
  mkdir -p "$RUN_DIR" 2>/dev/null

  local soc temp usb_online vbus usb_type cur desired reason first=0
  soc=$(read_soc) || soc=""
  temp=$(rd "$BAT/temp"); temp=$(( ${temp:-0} / 10 ))
  usb_online=$(rd "$USB/online")
  usb_type=$(rd "$USB/usb_type")
  vbus=$(rd "$USB/voltage_now")
  if [ -z "$soc" ]; then
    log "读不到电量，跳过本次检查"
    exit 1
  fi

  # 温度锁存：>= TEMP_MAX 置位，<= TEMP_RESUME 清除
  if [ "$temp" -ge "$TEMP_MAX" ]; then
    : > "$TEMP_LATCH_FILE" 2>/dev/null
  elif [ "$temp" -le "$TEMP_RESUME" ]; then
    rm -f "$TEMP_LATCH_FILE" 2>/dev/null
  fi

  cur=$(read_suspend) || cur=""
  if [ ! -e "$FIRST_RUN_FILE" ]; then
    first=1
    : > "$FIRST_RUN_FILE" 2>/dev/null
  fi

  if [ -f "$SHUTDOWN_FILE" ]; then
    # 关机流程已开始：任何后续触发的检查都不得再把输入关掉
    desired=0; reason="关机"
  elif override_active; then
    desired=0; reason="临时解除"
  elif [ "$soc" -le "$FAILSAFE" ]; then
    desired=0; reason="硬保底"
  elif [ -f "$TEMP_LATCH_FILE" ]; then
    desired=1; reason="温度停充"
  elif [ "$soc" -ge "$UPPER" ]; then
    desired=1; reason="达到上限"
  elif [ "$soc" -le "$LOWER" ]; then
    desired=0; reason="回充"
  elif [ "$first" -eq 1 ]; then
    # 刚启动：输入暂停状态很可能是重启前的残留，电量未到上限就恢复
    desired=0; reason="开机复位"
  elif [ -n "$cur" ]; then
    desired=$cur; reason="保持"
  else
    desired=0; reason="默认放行"
  fi

  if ! apply_suspend "$desired"; then
    log "电量 ${soc}% 温度 ${temp}°C → 输入${desired}（${reason}）写入失败"
    exit 1
  fi

  local state="$desired/$reason"
  if [ "$(rd "$LAST_FILE")" != "$state" ]; then
    printf '%s\n' "$state" > "$LAST_FILE" 2>/dev/null
    log "电量 ${soc}% 温度 ${temp}°C USB在线 ${usb_online:-?} 类型 ${usb_type:-?} → 输入${desired}（${reason}）"
  fi
}

cmd_status() {
  load_config
  local soc cap_ui temp vbat ibat usb_online usb_type vbus cur want reason last
  soc=$(read_soc) || soc="?"
  cap_ui=$(rd "$BAT/capacity")
  temp=$(rd "$BAT/temp"); temp=$(( ${temp:-0} / 10 ))
  vbat=$(rd "$BAT/voltage_now"); ibat=$(rd "$BAT/current_now")
  usb_online=$(rd "$USB/online"); usb_type=$(rd "$USB/usb_type")
  vbus=$(rd "$USB/voltage_now")
  cur=$(read_suspend) || cur=""
  if [ -z "$cur" ]; then
    # 普通用户进不了 /sys/kernel/debug（目录 0700），退回服务缓存的上次判定
    cur=$(rd "$LAST_FILE"); cur=${cur%%/*}
    case "$cur" in 0|1) cur="$cur（缓存）" ;; *) cur="读不到（需要 root）" ;; esac
  fi
  local curraw=${cur%%（*}
  case "$curraw" in 0|1) ;; *) curraw="" ;; esac
  last=$(rd "$LAST_FILE")

  if override_active; then
    want=0; reason="临时解除"
  elif [ "$soc" != "?" ] && [ "$soc" -le "$FAILSAFE" ]; then
    want=0; reason="硬保底"
  elif [ -f "$TEMP_LATCH_FILE" ]; then
    want=1; reason="温度停充"
  elif [ "$soc" != "?" ] && [ "$soc" -ge "$UPPER" ]; then
    want=1; reason="达到上限"
  elif [ "$soc" != "?" ] && [ "$soc" -le "$LOWER" ]; then
    want=0; reason="回充"
  elif [ -n "$curraw" ]; then
    want=$curraw; reason="保持"
  else
    want="?"; reason="未知"
  fi

  cat <<EOF
电池        库仑电量 ${soc}%   固件显示 ${cap_ui:-?}%   温度 ${temp}°C   电压 $(( ${vbat:-0} / 1000 )) mV   电流 ${ibat:-?} uA
输入        暂停=${cur}（1=已暂停充电，0=允许充电）
充电器      USB 在线 ${usb_online:-?}   类型 ${usb_type:-?}   VBUS $(( ${vbus:-0} / 1000 )) mV
期望判定    暂停=${want}（${reason}）   （上次 ${last:-无}）
策略        上限 ${UPPER}% / 回充 ${LOWER}%   温度 ${TEMP_MAX}°C / 解除 ${TEMP_RESUME}°C   保底 ${FAILSAFE}%
配置        $CONF（可直接编辑，只解析 UPPER/LOWER/TEMP_MAX/TEMP_RESUME/FAILSAFE 的整数）
EOF
  if [ -f "$OVERRIDE_FILE" ]; then
    local until; until=$(rd "$OVERRIDE_FILE")
    if [ -n "$until" ]; then
      echo "临时解除    到 $(date -d "@$until" '+%F %T') 为止（battery-guard auto 可立即取消）"
    fi
  fi
}

apply_or_note() {
  if [ "$(id -u)" = 0 ]; then
    cmd_enforce
  else
    echo "已记录，systemd 定时器会在 1 分钟内生效"
  fi
}

cmd_charge() {
  local minutes=${1:-60}
  case "$minutes" in ''|*[!0-9]*) echo "用法: $0 charge [分钟数]" >&2; exit 2 ;; esac
  mkdir -p "$STATE_DIR" 2>/dev/null
  local until=$(( $(date +%s) + minutes * 60 ))
  if ! printf '%s\n' "$until" > "$OVERRIDE_FILE" 2>/dev/null; then
    echo "无法写入 $OVERRIDE_FILE（目录不存在或没有权限，用 sudo 再试）" >&2
    exit 1
  fi
  rm -f "$LAST_FILE" 2>/dev/null
  log "临时解除保护 ${minutes} 分钟，到 $(date -d "@$until" '+%F %T')"
  apply_or_note
}

cmd_auto() {
  rm -f "$OVERRIDE_FILE" "$LAST_FILE" 2>/dev/null
  log "已取消临时解除，恢复自动保护"
  apply_or_note
}

do_clear() {
  # 内部实现：强制恢复充电输入，不动关机标记
  need_control
  if apply_suspend 0; then
    rm -f "$TEMP_LATCH_FILE" "$OVERRIDE_FILE" "$LAST_FILE" 2>/dev/null
    log "已强制恢复充电输入（input_suspend=0）；若电量仍 >= UPPER，定时器/udev 会重新暂停，要充满请用 charge N"
  else
    exit 1
  fi
}

cmd_clear() {
  # 安全兜底：强制恢复充电输入；显式 clear 同时结束关机标记
  if [ "$(id -u)" != 0 ]; then echo "请用 sudo 运行" >&2; exit 1; fi
  rm -f "$SHUTDOWN_FILE" 2>/dev/null
  do_clear
}

cmd_shutdown_clear() {
  # 关机专用：先放标记，之后任何 udev/timer 触发的检查都会保持输入打开
  mkdir -p "$RUN_DIR" 2>/dev/null
  : > "$SHUTDOWN_FILE" 2>/dev/null
  do_clear
}

cmd_install() {
  [ "$(id -u)" = 0 ] || { echo "请用 sudo 运行" >&2; exit 1; }
  local self dir owner
  self=$(readlink -f "$0"); dir=$(cd "$(dirname "$self")" && pwd)
  owner=${SUDO_USER:-yah}
  if [ "$owner" = root ]; then owner=yah; fi

  chown -R root:root "$dir"
  chmod 0755 "$dir"
  chmod 0755 "$dir/battery-guard.sh"
  chmod 0644 "$dir"/*.service "$dir"/*.timer "$dir"/*.md \
             "$dir"/*.default "$dir"/*.conf "$dir"/*.rules "$dir"/battery-guard-sleep 2>/dev/null

  ln -sfn "$dir/battery-guard.service" /etc/systemd/system/battery-guard.service
  ln -sfn "$dir/battery-guard.timer"   /etc/systemd/system/battery-guard.timer
  ln -sfn "$dir/battery-guard-shutdown.service" /etc/systemd/system/battery-guard-shutdown.service
  ln -sfn "$dir/battery-guard.sh"      /usr/local/bin/battery-guard

  if [ ! -f "$dir/battery-guard.conf" ]; then
    install -m 0644 -o root -g root "$dir/battery-guard.default" "$dir/battery-guard.conf"
  fi
  [ "$CONF" = /etc/default/battery-guard ] && ln -sfn "$dir/battery-guard.conf" "$CONF"
  if [ "$CONF" = "$dir/battery-guard.conf" ] || [ -f "$CONF" ]; then
    chown root:"$owner" "$CONF"; chmod 0664 "$CONF"
  fi

  mkdir -p "$STATE_DIR"
  chown root:"$owner" "$STATE_DIR"; chmod 0775 "$STATE_DIR"

  install -m 0644 "$dir/99-battery-guard.rules" /etc/udev/rules.d/99-battery-guard.rules
  install -m 0755 "$dir/battery-guard-sleep" /usr/lib/systemd/system-sleep/battery-guard

  systemctl daemon-reload
  # 注意：不要 --now，否则 install 时会立即执行一次 clear
  systemctl enable battery-guard-shutdown.service 2>/dev/null || true
  systemctl enable --now battery-guard.timer
  systemctl start battery-guard.service || true
  udevadm control --reload-rules 2>/dev/null || true

  echo
  if [ ! -e "$SUSPEND" ]; then
    echo "警告：$SUSPEND 不存在。请先安装带 input_suspend 补丁的 qcom_battmgr 模块。"
  fi
  echo "已安装并启动。查看状态: battery-guard status"
  echo "阈值配置: $CONF （属主 root:$owner，可直接编辑）"
}

cmd_uninstall() {
  [ "$(id -u)" = 0 ] || { echo "请用 sudo 运行" >&2; exit 1; }
  systemctl disable --now battery-guard.timer 2>/dev/null
  systemctl disable --now battery-guard-shutdown.service 2>/dev/null
  rm -f /etc/systemd/system/battery-guard.{service,timer} \
        /etc/systemd/system/battery-guard-shutdown.service \
        /etc/udev/rules.d/99-battery-guard.rules \
        /usr/lib/systemd/system-sleep/battery-guard \
        /usr/local/bin/battery-guard
  systemctl daemon-reload
  udevadm control --reload-rules 2>/dev/null || true

  if [ -e "$SUSPEND" ] && apply_suspend 0; then
    echo "已卸载（配置 $CONF 保留），充电输入已恢复。"
  else
    echo "已卸载（配置 $CONF 保留），但恢复 input_suspend=0 失败，请手动检查。"
  fi
}

case "${1:-}" in
  enforce)   cmd_enforce ;;
  status)    cmd_status ;;
  charge)    shift; cmd_charge "$@" ;;
  auto)      cmd_auto ;;
  clear)     cmd_clear ;;
  shutdown-clear) cmd_shutdown_clear ;;
  install)   cmd_install ;;
  uninstall) cmd_uninstall ;;
  *) cat <<EOF
用法: $0 <命令>

  status          查看当前电池/充电状态和判定结果（普通用户即可）
  enforce         执行一次保护检查（systemd timer / udev 调用，需要 root）
  charge [分钟]   临时恢复充电，默认 60 分钟后自动恢复（普通用户即可）
  auto            取消临时恢复，立即回到自动保护（普通用户即可）
  clear           强制恢复充电输入（安全兜底；电量仍 >= UPPER 时会被定时器/udev 再次暂停）
  install         安装并启用 systemd 服务（需要 sudo）
  uninstall       卸载服务并恢复充电（需要 sudo）
EOF
     exit 2 ;;
esac
