#!/bin/sh
# launchd から1分ごとに呼ばれ、メモリ・CPU・ディスク・ネットワークの使用状況を iCloud Drive 上の CSV に1行追記する。
# 取得できなかった値は空欄にする(0 とは区別する)。エラーは標準エラー出力(launchd のログ)に出す。
set -u
PATH=/usr/bin:/bin:/usr/sbin:/sbin

icloud="$HOME/Library/Mobile Documents/com~apple~CloudDocs"
now=$(date +%Y-%m-%dT%H:%M:%S%z | sed 's/\(..\)$/:\1/')

if [ ! -d "$icloud" ]; then
  echo "$now iCloud Drive が見つかりません: $icloud" >&2
  exit 1
fi
host=$(scutil --get LocalHostName 2>/dev/null) || host=$(hostname -s)
dir="$icloud/mac-system-monitor/$host"
file="$dir/${now%%T*}.csv"
mkdir -p "$dir" || exit 1

# メモリ: アクティビティモニタと同じく「使用済み = App メモリ + 確保されているメモリ + 圧縮」とする。
# App メモリ = Anonymous pages - Pages purgeable。ページサイズは vm_stat が示す値を使う。
vm=$(vm_stat 2>/dev/null)
mem=$(printf '%s\n' "$vm" | awk -v total="$(sysctl -n hw.memsize 2>/dev/null)" '
  /page size of/ { ps = $8 }
  /^Anonymous pages:/ { anon = $3 }
  /^Pages purgeable:/ { purg = $3 }
  /^Pages wired down:/ { wired = $4 }
  /^Pages occupied by compressor:/ { comp = $5 }
  END {
    if (ps == "" || anon == "" || purg == "" || wired == "" || comp == "") { printf "%s,,,", total; exit }
    used = (anon - purg + wired + comp) * ps
    pct = (total > 0) ? sprintf("%.1f", used * 100 / total) : ""
    printf "%s,%.0f,%s,%.0f", total, used, pct, comp * ps
  }')
[ -n "$mem" ] || mem=",,,"

# スワップイン・アウトは起動からの累計(バイト)。1分あたりの量はビューアが前の行との差から出す。
swapio=$(printf '%s\n' "$vm" | awk '
  /page size of/ { ps = $8 }
  /^Swapins:/ { i = $2 }
  /^Swapouts:/ { o = $2 }
  END { if (ps != "" && i != "" && o != "") printf "%.0f,%.0f", i * ps, o * ps }')
[ -n "$swapio" ] || swapio=","

# スワップ: "total = 0.00M  used = 0.00M  free = 0.00M" の used をバイトに換算する。
swap=$(sysctl -n vm.swapusage 2>/dev/null | awk '{
  v = $6; u = substr(v, length(v)); n = substr(v, 1, length(v) - 1)
  m = (u == "K") ? 1024 : (u == "M") ? 1048576 : (u == "G") ? 1073741824 : 0
  if (m) printf "%.0f", n * m
}')

# メモリプレッシャー: 1=normal, 2=warn, 4=critical。空きメモリ率は memory_pressure コマンドと同じ値。
case $(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null) in
  1) pressure=normal ;;
  2) pressure=warn ;;
  4) pressure=critical ;;
  *) pressure= ;;
esac
free_pct=$(sysctl -n kern.memorystatus_level 2>/dev/null)

# CPU とディスクI/O: iostat の2行目は1秒間の実測値。
# 列は内蔵ディスク(disk0)の KB/t,tps,MB/s(1MB=1048576バイト、読み書きの合計)、CPU の user,sys,idle(%)、load average(1,5,15分)。
set -- $(iostat -c 2 -w 1 disk0 2>/dev/null | awk 'NR == 4 && NF == 9')
if [ $# -eq 9 ]; then
  cpu="$4,$5,$6,$7,$8,$9"
  diskio="$2,$3"
else
  cpu=",,,,,"
  diskio=","
fi

# ディスク: APFS はコンテナ内でボリュームが空き容量を共有するため、使用量 = 総容量 - 空き容量 とする。
disk=$(df -k /System/Volumes/Data 2>/dev/null | awk 'NR == 2 {
  total = $2 * 1024; avail = $4 * 1024
  printf "%.0f,%.0f,%.1f,%.0f", total, total - avail, (total - avail) * 100 / total, avail
}')
[ -n "$disk" ] || disk=",,,"

# ネットワーク: 物理インターフェース(en*)の受信・送信の起動からの累計(バイト)。
# lo0・utun*(VPN)・bridge0 は en* と二重に数えることになるので除く。
net=$(netstat -ibn 2>/dev/null | awk '$1 ~ /^en[0-9]+$/ && $3 ~ /^<Link/ && NF == 11 { i += $7; o += $10; n++ }
  END { if (n) printf "%.0f,%.0f", i, o }')
[ -n "$net" ] || net=","

# 列を変えた日も読めるように、ファイル内の最後のヘッダーと今の列が違えばヘッダー行を追記する。
# ビューアはヘッダー行が出てくるたびに列名を切り替える。
header="timestamp,mem_total_bytes,mem_used_bytes,mem_used_pct,mem_compressed_bytes,swap_used_bytes,memory_pressure,memory_free_pct,cpu_user_pct,cpu_sys_pct,cpu_idle_pct,load_avg_1m,load_avg_5m,load_avg_15m,disk_total_bytes,disk_used_bytes,disk_used_pct,disk_free_bytes,disk_io_tps,disk_io_mb_per_s,swapin_bytes_total,swapout_bytes_total,net_in_bytes_total,net_out_bytes_total"
[ "$(grep '^timestamp,' "$file" 2>/dev/null | tail -1)" = "$header" ] || echo "$header" >>"$file" || exit 1
echo "$now,$mem,$swap,$pressure,$free_pct,$cpu,$disk,$diskio,$swapio,$net" >>"$file"
