#!/bin/sh
# RackGlance collector. Runs on the monitored host via `ssh host sh -s -- <interval> <slow_every>`.
# Prints one framed snapshot per tick on stdout. Read-only: it never changes the host.
# Sections: @@begin <epoch>, @@<name> ..., @@end. Missing tools simply omit their section.
I=${1:-5}
SLOW=${2:-6}
n=0
while :; do
  printf '@@begin %s\n' "$(date +%s)"
  printf '@@host\n'
  uname -snrm
  nproc 2>/dev/null || getconf _NPROCESSORS_ONLN
  cat /proc/uptime 2>/dev/null
  printf '@@stat\n'
  grep '^cpu ' /proc/stat 2>/dev/null
  printf '@@mem\n'
  grep -E '^(MemTotal|MemAvailable|SwapTotal|SwapFree):' /proc/meminfo 2>/dev/null
  printf '@@load\n'
  cat /proc/loadavg 2>/dev/null
  printf '@@net\n'
  tail -n +3 /proc/net/dev 2>/dev/null
  printf '@@diskio\n'
  awk '$3 ~ /^(sd[a-z]+|nvme[0-9]+n[0-9]+|vd[a-z]+|xvd[a-z]+|mmcblk[0-9]+|md[0-9]+)$/ {print $3, $6, $10}' /proc/diskstats 2>/dev/null
  printf '@@df\n'
  df -kP -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs 2>/dev/null | tail -n +2
  if command -v nvidia-smi >/dev/null 2>&1; then
    printf '@@gpu\n'
    nvidia-smi --query-gpu=index,name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw --format=csv,noheader,nounits 2>/dev/null
  fi
  printf '@@runner\n'
  ps -eo etimes=,args= 2>/dev/null | awk '/Runner\.(Listener|Worker)/ && !/awk/ {print $1, $2}'
  if [ $((n % SLOW)) -eq 0 ]; then
    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
      printf '@@docker\n'
      docker ps -a --format '{{.ID}}\t{{.Names}}\t{{.State}}\t{{.Status}}' 2>/dev/null
      printf '@@dockerstats\n'
      docker stats --no-stream --format '{{.ID}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}' 2>/dev/null
    fi
    if command -v systemctl >/dev/null 2>&1; then
      printf '@@units\n'
      systemctl list-units --failed --plain --no-legend --no-pager 2>/dev/null
    fi
  fi
  printf '@@end\n'
  n=$((n + 1))
  sleep "$I"
done
