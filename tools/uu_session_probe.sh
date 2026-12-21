#!/bin/zsh
# uu_session_probe.sh — UU远程被控会话特征采集器
# 用途：在被控开始前运行，采集 60 秒内进程/网络/文件的多维特征，
#       与空闲基线对比，寻找可靠的"被控信号"（当前日志大小路线已证实不可行）。
# 用法: ./tools/uu_session_probe.sh [采样秒数，默认60]
set -e
DUR="${1:-60}"
OUT="$HOME/.local/state/uu_probe_$(date +%Y%m%d_%H%M%S).txt"
mkdir -p "$(dirname "$OUT")"

echo "=== UU远程会话特征采集 $(date) ===" | tee "$OUT"
echo "采样时长: ${DUR}s" | tee -a "$OUT"

sample() {
    local tag="$1"
    echo "" | tee -a "$OUT"
    echo "--- [$tag] $(date '+%H:%M:%S') ---" | tee -a "$OUT"
    # 进程树
    echo "[进程]" | tee -a "$OUT"
    pgrep -il -f UURemote | tee -a "$OUT"
    # server 子进程数
    SPID=$(pgrep -x UURemoteServer | head -1)
    echo "server($SPID) 子进程数: $(pgrep -P $SPID 2>/dev/null | wc -l | tr -d ' ')" | tee -a "$OUT"
    # 网络连接（外部非本地）
    echo "[外部连接]" | tee -a "$OUT"
    lsof -p "$SPID" 2>/dev/null | grep ESTABLISHED | grep -v "127.0.0.1\|localhost" | awk '{print $9}' | sort -u | tee -a "$OUT"
    echo "外部连接数: $(lsof -p "$SPID" 2>/dev/null | grep ESTABLISHED | grep -cv "127.0.0.1\|localhost")" | tee -a "$OUT"
    # 打开句柄总数
    echo "句柄数: $(lsof -p "$SPID" 2>/dev/null | wc -l | tr -d ' ')" | tee -a "$OUT"
    # slog 大小
    echo "[日志大小]" | tee -a "$OUT"
    ls -la /Users/Shared/UURemote/*/com.netease.uuremote.server/Logs/Streamer/*.slog 2>/dev/null | awk '{print $5, $NF}' | tee -a "$OUT"
}

echo "" | tee -a "$OUT"
echo ">>> 3 秒后开始采样，请在采样期间保持被控状态 <<<" | tee -a "$OUT"
sleep 3

# 采样 5 次，间隔 DUR/5
STEP=$(( DUR / 5 ))
for i in 1 2 3 4 5; do
    sample "采样$i/$5"
    [[ $i -lt 5 ]] && sleep "$STEP"
done

echo "" | tee -a "$OUT"
echo "=== 采集完成: $OUT ===" | tee -a "$OUT"
echo "提示: 空闲时也跑一次（./tools/uu_session_probe.sh），对比两份数据的差异即可找到可靠信号"
