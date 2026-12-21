#!/bin/zsh
# uu_session_probe.sh — UU远程被控会话特征采集器 v2
# 用途：在被控过程中运行，采集多维特征（进程/连接明细/句柄/日志差分/网络流量），
#       与空闲基线对比，寻找可靠的"被控信号"。
# 用法: ./tools/uu_session_probe.sh [采样秒数，默认60]
set -e
DUR="${1:-60}"
OUT="$HOME/.local/state/uu_probe_$(date +%Y%m%d_%H%M%S).txt"
STREAMER_DIR_GLOB="/Users/Shared/UURemote/*/com.netease.uuremote.server/Logs/Streamer"

echo "=== UU远程会话特征采集 v2 $(date) ===" | tee "$OUT"
echo "采样时长: ${DUR}s（会话保持中）" | tee -a "$OUT"

# 日志大小快照（用于差分）
snap_logs() {
    for f in $STREAMER_DIR_GLOB/*.slog(N); do
        echo "$(stat -f%z "$f") $f"
    done
}

sample() {
    local tag="$1"
    echo "" | tee -a "$OUT"
    echo "--- [$tag] $(date '+%H:%M:%S') ---" | tee -a "$OUT"

    echo "[进程]" | tee -a "$OUT"
    pgrep -il -f UURemote | tee -a "$OUT"
    SPID=$(pgrep -x UURemoteServer | head -1)
    echo "server($SPID) 子进程数: $(pgrep -P $SPID 2>/dev/null | wc -l | tr -d ' ')" | tee -a "$OUT"

    echo "[外部连接明细]" | tee -a "$OUT"
    lsof -p "$SPID" 2>/dev/null | grep ESTABLISHED | grep -v "127.0.0.1\|localhost" | awk '{print $8, $9}' | sort -u | tee -a "$OUT"
    local cnt=$(lsof -p "$SPID" 2>/dev/null | grep ESTABLISHED | grep -cv "127.0.0.1\|localhost")
    echo "外部连接数: $cnt" | tee -a "$OUT"

    echo "句柄数: $(lsof -p "$SPID" 2>/dev/null | wc -l | tr -d ' ')" | tee -a "$OUT"

    echo "[日志大小与20s差分]" | tee -a "$OUT"
    snap_logs > /tmp/uu_probe_t0.txt
    sleep 20
    snap_logs > /tmp/uu_probe_t20.txt
    join -j2 -o 0,1.1,2.1 <(sort -k2 /tmp/uu_probe_t0.txt | awk '{print $2, $1}' | sort) \
                          <(sort -k2 /tmp/uu_probe_t20.txt | awk '{print $2, $1}' | sort) 2>/dev/null \
        | awk -v OFS='\t' '{delta=$2-$1; printf "%s  %d→%d  Δ%d %s\n", $1, $1, $2, delta, (delta>1024?"<<< 显著增长":"")}' | tee -a "$OUT"

    echo "[主程序 UURemote 连接（非 server）]" | tee -a "$OUT"
    MPID=$(pgrep -x UURemote | head -1)
    lsof -p "$MPID" 2>/dev/null | grep ESTABLISHED | grep -v "127.0.0.1\|localhost" | awk '{print $9}' | sort -u | tee -a "$OUT"
}

echo "" | tee -a "$OUT"
echo ">>> 3 秒后开始采样（共 5 批，每批约 25s，含 20s 日志差分）<<<" | tee -a "$OUT"
echo ">>> 请确保整个采样期间处于被控状态 <<<" | tee -a "$OUT"
sleep 3

STEP=$(( DUR / 5 ))
for i in 1 2 3 4 5; do
    sample "采样$i/5"
    [[ $i -lt 5 ]] && sleep "$STEP"
done

echo "" | tee -a "$OUT"
echo "=== 采集完成: $OUT ===" | tee -a "$OUT"
echo "对比方法：空闲基线 vs 本文件，重点关注 [外部连接明细] 数量与 [日志差分] 增长率" | tee -a "$OUT"
