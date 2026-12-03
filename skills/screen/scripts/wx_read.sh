#!/bin/sh
# 根本目的：解决"看新消息没看完"。
#
# 两条规矩（2026-12-03 用户纠正后的版本）：
#   1. 看到「N 条新消息」浮标**不要点**——点它会直接跳到最新，中间那些全略过。
#      正确做法：一屏一屏往下划，一直划到划不动（到底）。
#   2. 只截一屏会"突兀"（拿全景回一句 30 秒前的话），所以默认多截一屏留上下文。
#
# 用法：
#   sh wx_read.sh            # 读两屏（上一屏 + 当前屏），够回话用
#   sh wx_read.sh --down     # 从当前位置往下滚，直到到底，全序列输出（读到 N 条新消息时用）
# 输出：每行一个 shot 路径，**从上到下按时间顺序**；末行是最后一张（最新）。
# 退出码：3 无障碍没起来；4 不在微信前台；5 截图失败
set -u
MODE="${1:-}"
A11Y="android-a11y-cli"
LOG=/var/minis/workspace/wx_seen.log
MAX=8                      # 往下最多滚 8 屏；再多说明是几小时的历史，不该在"读新消息"里干

case "$($A11Y service status --compact 2>/dev/null)" in
  *'"running":false'*) echo "A11Y_DOWN"; exit 3;;
esac

shot() { scr shot 2>&1 | rg -o '/var/minis/workspace/shots/[^ ]+\.jpg' | tail -1; }

scr open 微信 >/dev/null 2>&1
sleep 2
case "$(scr state 2>/dev/null | head -1)" in
  *com.tencent.mm*) ;;
  *) echo "NOT_WECHAT"; exit 4;;
esac

if [ "$MODE" = "--down" ]; then
  # 一屏一屏往下划：滑到画面上不再变化 = 到底
  i=0; prev=""
  while [ $i -lt $MAX ]; do
    p=$(shot); [ -n "$p" ] || { echo "SHOT_FAIL"; exit 5; }
    echo "$p"
    h=$(md5sum "$p" 2>/dev/null | cut -d' ' -f1)
    [ "$h" = "$prev" ] && break          # 这一屏和上一屏一样 = 已经到底
    prev=$h
    $A11Y gesture swipe 640 1450 640 850 --duration 450 >/dev/null 2>&1
    sleep 2
    i=$((i+1))
  done
else
  # 两屏模式：先往上翻一屏拿上下文，再回到当前屏
  $A11Y gesture swipe 640 900 640 1450 --duration 450 >/dev/null 2>&1
  sleep 2
  shot
  $A11Y gesture swipe 640 1450 640 900 --duration 450 >/dev/null 2>&1
  sleep 2
  shot
fi

printf '%s\t%s\t%s\n' "$(date '+%m-%d %H:%M:%S')" "${MODE:-two}" "read-done" >> "$LOG"
