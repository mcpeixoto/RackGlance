#!/bin/sh
# RackGlance collector. Runs on the monitored host via `ssh host sh -s -- <interval> <slow_every>`.
# Prints one framed snapshot per tick on stdout. Read-only: it never changes the host.
# Sections: @@begin <epoch>, @@<name> ..., @@end. Missing tools simply omit their section.
I=${1:-5}
SLOW=${2:-6}
n=0

# Job context from a runner Worker_*.log: the github context sits near the top as pretty-printed
# "k"/"v" pairs (first occurrence wins), the result and the last timestamp near the bottom.
# Input is a stream of "@@file <path>", the log's first 800 lines, and for mode=done "@@tail" and
# its last 100 lines; reading whole logs (hundreds of KB each) cost a quarter second per tick.
# mode=job prints one "job" line (agent/elapsed via -v); mode=done one "done" line per file,
# naming runners from leading "@@map<TAB><base><TAB><agent>" lines.
CI_AWK='
function val(s) { sub(/^[^:]*: */, "", s); sub(/,[ \r]*$/, "", s); sub(/^"/, "", s); sub(/"$/, "", s); return s }
function clean(s) { gsub(/[\t\r\n]/, " ", s); return s }
function iso(d, t) { return d "T" t "Z" }
function flush(   b, f, start, end) {
  if (!started) return
  if (mode == "job") {
    print "job\t" clean(agent) "\t" et "\t" clean(c["repository"]) "\t" clean(c["run_id"]) "\t" clean(c["run_number"]) "\t" clean(c["workflow"]) "\t" clean(c["job"]) "\t" clean(c["event_name"]) "\t" clean(c["ref_name"])
    return
  }
  b = file; sub(/\/_diag\/[^\/]*$/, "", b)
  a = (b in agent_of) ? agent_of[b] : b; sub(/.*\//, "", a)
  f = file; sub(/.*\/Worker_/, "", f)
  start = ""
  if (f ~ /^[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]/)
    start = substr(f, 1, 4) "-" substr(f, 5, 2) "-" substr(f, 7, 2) "T" substr(f, 10, 2) ":" substr(f, 12, 2) ":" substr(f, 14, 2) "Z"
  end = (last == "") ? "" : iso(substr(last, 1, 10), substr(last, 12, 8))
  print "done\t" clean(a) "\t" start "\t" end "\t" clean(result == "" ? "-" : result) "\t" clean(c["repository"]) "\t" clean(c["run_id"]) "\t" clean(c["run_number"]) "\t" clean(c["workflow"]) "\t" clean(c["job"])
}
/^@@map\t/ { split($0, m, "\t"); agent_of[m[2]] = m[3]; next }
/^@@file / { flush(); started = 1; file = substr($0, 8); split("", c); want = ""; result = ""; last = ""; tail = 0; next }
/^@@tail$/ { tail = 1; next }
!tail {
  if (want != "" && $0 ~ /"v":/ && !(want in c)) c[want] = val($0)
  want = ""
  if (match($0, /"k": "(repository|run_id|run_number|workflow|event_name|ref_name)"/)) want = substr($0, RSTART + 6, RLENGTH - 7)
  else if (!("job" in c) && $0 ~ /^ *"jobDisplayName": /) c["job"] = val($0)
  next
}
{
  if (result == "" && index($0, "Job result after all job steps finish:")) { r = $0; sub(/.*finish: */, "", r); sub(/[ \r]*$/, "", r); result = r }
  if ($0 ~ /^\[[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z /) last = substr($0, 2, 19)
}
END { flush() }
'

# GitHub Actions runners, their running jobs and the newest finished ones. Emits nothing on a
# host without runner processes. Only reads files the ssh user can already read.
ci_jobs() {
  ci_procs=$(ps -eo etimes=,args= 2>/dev/null | awk '
    BEGIN { re = "/bin(\\.[^/]*)?/Runner\\.(Listener|Worker)$" }
    $2 ~ re { b = $2; sub(re, "", b); if ($2 ~ /Listener$/) print "L", 0, b; else print "W", $1, b }')
  [ -n "$ci_procs" ] || return 0
  printf '@@ci\n'
  ci_bases=$(printf '%s\n' "$ci_procs" | awk '!seen[$3]++ { print $3 }')
  ci_files=""
  for b in $ci_bases; do ci_files="$ci_files $b/.runner"; done
  # "<base>\t<agentName>\t<gitHubUrl>\t<busy>"; the directory name stands in for an unreadable .runner.
  # shellcheck disable=SC2086 # runner paths never contain spaces
  ci_agents=$({ printf '%s\n' "$ci_procs"; grep -H -e '"agentName"' -e '"gitHubUrl"' $ci_files 2>/dev/null; } | awk '
    function str(line, key,   s) {
      if (!match(line, "\"" key "\": *\"[^\"]*\"")) return ""
      s = substr(line, RSTART, RLENGTH); sub("^\"" key "\": *\"", "", s); sub(/"$/, "", s); return s
    }
    /^[LW] / { if ($1 == "W") busy[$3] = 1; else if (!($3 in seen)) { seen[$3] = 1; order[++n] = $3 }; next }
    {
      i = index($0, ":"); b = substr($0, 1, i - 1); sub(/\/\.runner$/, "", b); line = substr($0, i + 1)
      s = str(line, "agentName"); if (s != "") name[b] = s
      s = str(line, "gitHubUrl"); if (s != "") url[b] = s
    }
    END {
      for (i = 1; i <= n; i++) {
        b = order[i]; a = b; sub(/.*\//, "", a); if (b in name) a = name[b]
        gsub(/\t/, " ", a); u = url[b]; gsub(/\t/, " ", u)
        print b "\t" a "\t" u "\t" ((b in busy) ? 1 : 0)
      }
    }')
  printf '%s\n' "$ci_agents" | awk -F '\t' 'NF >= 4 { d = $1; sub(/.*\//, "", d); print "runner\t" $2 "\t" $3 "\t" $4 "\t" d }'
  ci_running=""
  for w in $(printf '%s\n' "$ci_procs" | awk '$1 == "W" { print $2 "|" $3 }'); do
    et=${w%%|*}; b=${w#*|}
    log=$(ls -t "$b"/_diag/Worker_*.log 2>/dev/null | head -n 1)
    agent=$(printf '%s\n' "$ci_agents" | awk -F '\t' -v b="$b" '$1 == b { print $2; exit }')
    [ -n "$agent" ] || agent=${b##*/}
    if [ -n "$log" ]; then
      ci_running="$ci_running$log
"
      { printf '@@file %s\n' "$log"; head -n 800 "$log" 2>/dev/null; } | awk -v mode=job -v agent="$agent" -v et="$et" "$CI_AWK"
    else
      printf 'job\t%s\t%s\t\t\t\t\t\t\t\n' "$agent" "$et"
    fi
  done
  # Only globs that match: an unmatched one makes BSD ls mis-sort, and no operand at all lists ".".
  # One check per directory; appending every file to "$@" is quadratic in dash.
  ci_globs=""
  for b in $ci_bases; do
    set -- "$b"/_diag/Worker_*.log
    [ -f "$1" ] && ci_globs="$ci_globs $b/_diag/Worker_*.log"
  done
  [ -n "$ci_globs" ] || return 0
  # shellcheck disable=SC2086 # expanded on purpose; runner paths never contain spaces
  ci_done=$(ls -t $ci_globs 2>/dev/null | head -n 40 | grep -vxF "${ci_running:-/}" | head -n 15)
  [ -n "$ci_done" ] || return 0
  {
    printf '%s\n' "$ci_agents" | awk -F '\t' 'NF >= 4 { print "@@map\t" $1 "\t" $2 }'
    for f in $ci_done; do
      printf '@@file %s\n' "$f"; head -n 800 "$f" 2>/dev/null
      printf '@@tail\n'; tail -n 100 "$f" 2>/dev/null
    done
  } | awk -v mode=done "$CI_AWK"
}
# Queue and job history of a ci-dispatcher, only on the host it runs on (where its own config is).
# The token goes through stdin: an argument would show up in ps.
ci_dispatch() {
  d="$HOME/.config/ci-dispatcher"
  [ -r "$d/dispatcher.toml" ] && [ -r "$d/token" ] && command -v curl >/dev/null 2>&1 || return 0
  listen=$(sed -n 's/^listen *= *"\([^"]*\)".*/\1/p' "$d/dispatcher.toml" | head -n 1)
  printf '@@dispatch\n'
  printf 'Authorization: Bearer %s\n' "$(cat "$d/token")" \
    | curl -fsS -m 5 -H @- "http://${listen:-127.0.0.1:8787}/ci" 2>/dev/null
  printf '\n'
}
while :; do
  printf '@@begin %s\n' "$(date +%s)"
  printf '@@host\n'
  uname -snrm
  nproc 2>/dev/null || getconf _NPROCESSORS_ONLN
  cat /proc/uptime 2>/dev/null
  printf '@@stat\n'
  grep '^cpu ' /proc/stat 2>/dev/null
  printf '@@mem\n'
  grep -E '^(MemTotal|MemAvailable|Buffers|Cached|SReclaimable|Shmem|SwapTotal|SwapFree):' /proc/meminfo 2>/dev/null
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
    # Extra columns go after the original seven so older parsers keep reading them. A driver that
    # rejects a field rejects the whole query, hence the fallback to the original one.
    nvidia-smi --query-gpu=index,name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw,power.limit,fan.speed,uuid --format=csv,noheader,nounits 2>/dev/null \
      || nvidia-smi --query-gpu=index,name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw --format=csv,noheader,nounits 2>/dev/null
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
    if command -v nvidia-smi >/dev/null 2>&1; then
      printf '@@gpuproc\n'
      nvidia-smi --query-compute-apps=gpu_uuid,pid,process_name,used_memory --format=csv,noheader,nounits 2>/dev/null
    fi
    # Largest resident sets; sort(1) rather than ps --sort, which busybox ps lacks.
    printf '@@topmem\n'
    # Grouped by command name ("rss count pid name"): eight copies of one tool are one row, not
    # the whole list. pid is the largest member's. RSS sums double-count shared pages.
    ps -eo rss=,pid=,comm= 2>/dev/null | awk '
      { n = $0; sub(/^ *[0-9]+ +[0-9]+ +/, "", n); if (n == "") next
        s[n] += $1; c[n]++; if (!(n in m) || $1 > m[n]) { m[n] = $1; p[n] = $2 } }
      END { for (n in s) print s[n], c[n], p[n], n }' | sort -rn | head -n 8
    ci_jobs
    ci_dispatch
  fi
  printf '@@end\n'
  n=$((n + 1))
  sleep "$I"
done
