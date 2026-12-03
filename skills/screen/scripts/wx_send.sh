#!/bin/sh
# 根本目的：替用户在微信群「某群聊(6)」里发一条消息，且能全自动跑。
#
# 为什么是这样的流程（都是实测逼出来的，别"优化"掉）：
#   1. 微信输入框不认 a11y 写文本：input text / --node 都报 ACTION_SET_TEXT failed。
#   2. 分享意图（ACTION_SEND）能进微信，但会弹「仅一次/总是」授权，用户不接受。
#   3. 唯一通的路：把文字写进剪贴板 → 微信里点输入法的「剪贴板候选」把文字填进输入框 → 点发送。
#   4. 剪贴板只能在 Minis 处于前台时写（Android 10+ 限制），脚本开头就要写完。
#   5. 输入栏在 y≈2600，不是 2524（2524 那条位置是引用消息，点下去会打开"定位到聊天位置"）。
#
# 用法：sh wx_send.sh "消息文本"
# 退出码：0 已点发送并截图；3 剪贴板没写成（Minis 不在前台）；4 找不到剪贴板候选；5 其它失败
# 验收：从微信前台跑 `sh wx_send.sh "探针"` → 退出码 0，截图里出现该气泡（不跑就别改坐标）
#       反向：把输入栏 y 改成 2524 → 会点开引用消息，脚本退出码 4
# 回退：git checkout HEAD~1 -- skills/screen/scripts/wx_send.sh
set -u
MSG="${1:-}"
[ -n "$MSG" ] || { echo "USAGE wx_send.sh \"文本\""; exit 2; }

A11Y="android-a11y-cli"

# 1. 写剪贴板（只有 Minis 在前台才写得进去）
#    Minis 不在前台时，靠「HOME → 点桌面 Minis 图标」把它拉回来。
#    （android-open 的 intent 会被 MIUI 的后台启动拦截；状态栏那个 Minis 计时节点点了没反应。）
# 写剪贴板并**回读校验**：Android 10+ 在 Minis 不是前台时会静默写不进去，
# 光看退出码会误判（2026-12-02 踩过：返回成功、微信里候选还是上一条）。
clip_ok() {
  android-clipboard set --text "$MSG" >/dev/null 2>&1 || return 1
  got=$(android-clipboard get --quiet 2>/dev/null | head -c 200)
  p8=$(printf '%s' "$MSG" | python3 -c 'import sys;print(sys.stdin.read()[:8])')
  case "$got" in *"$p8"*) return 0;; *) return 1;; esac
}

if ! clip_ok; then
  # 把 Minis 抢回前台：不看 scr open 的退出码（它常在已经打开时报 ✘，见 2026-12-02 实测），
  # 只认 scr state 的前台包名。
  scr open Minis >/dev/null 2>&1
  n=0
  while [ $n -lt 12 ]; do
    case "$(scr state 2>/dev/null | head -1)" in
      *com.openminis.app*) break;;
    esac
    $A11Y input key HOME >/dev/null 2>&1
    sleep 0.5
    $A11Y tap text Minis --compact >/dev/null 2>&1
    n=$((n+1)); sleep 0.8
  done
  sleep 1
  if ! clip_ok; then
    echo "NEED_FOREGROUND: 拉不回 Minis，剪贴板写不进去"
    exit 3
  fi
fi

# 2. 打开微信（会恢复上次会话，即目标群）
scr open 微信 >/dev/null 2>&1
sleep 3

# 3. 确保键盘已弹出（已经弹着就别再点：键盘弹着时 y=2600 落在键盘上，会把键盘收掉）
kb_open() {
  $A11Y ui dump --compact 2>/dev/null | python3 -c '
import json,sys
try: d=json.load(sys.stdin)["data"]["nodes"]
except Exception: sys.exit(1)
sys.exit(0 if any((n.get("text") or "") in ("点击说话","按住 说话") or (n.get("contentDesc") or "")=="点击说话" for n in d) else 1)'
}
kb_open || { $A11Y tap xy 610 2600 >/dev/null 2>&1; sleep 2; }

# 4. 找输入法里的剪贴板候选节点（内容 = 这条消息的开头），点它填入
#    候选是异步出现的，别只看一眼：最多试 6 次，每次 0.6s。
# 注意：不能用 cut -c 取前缀——busybox 的 cut -c 按字节切，中文会被切坏，
# 后面的 startswith 永远匹配不上（2026-12-02 花了两轮才定位）。
PREFIX=$(printf '%s' "$MSG" | python3 -c 'import sys;print(sys.stdin.read()[:8])')
find_candidate() {
  $A11Y ui dump --compact 2>/dev/null | python3 -c '
import json,sys
p=sys.argv[1]
try: d=json.load(sys.stdin)["data"]["nodes"]
except Exception: sys.exit(0)
for n in d:
    t=n.get("text") or ""
    if t and t.startswith(p): print(n["nodeId"]); break
' "$PREFIX"
}

NODE=""
i=0
while [ $i -lt 6 ]; do
  NODE=$(find_candidate)
  [ -n "$NODE" ] && break
  i=$((i+1)); sleep 0.6
done

if [ -n "$NODE" ]; then
  $A11Y tap node "$NODE" --compact >/dev/null 2>&1
  sleep 1
else
  # 退路：长按输入框 → 点"粘贴"
  $A11Y tap xy 610 1516 --long --compact >/dev/null 2>&1
  sleep 1
  PN=$($A11Y ui dump --compact 2>/dev/null | python3 -c '
import json,sys
try: d=json.load(sys.stdin)["data"]["nodes"]
except Exception: sys.exit(0)
for n in d:
    if (n.get("text") or "") in ("粘贴","Paste"): print(n["nodeId"]); break
')
  [ -n "$PN" ] || { echo "NO_CLIPBOARD_CANDIDATE"; exit 4; }
  $A11Y tap node "$PN" --compact >/dev/null 2>&1
  sleep 1
fi

# 5. 点发送（键盘弹出时，输入栏右侧的绿色"发送"）
$A11Y tap xy 1142 1514 --compact >/dev/null 2>&1
sleep 2

# 6. 截图留给调用方确认
scr shot 2>&1 | tail -1
