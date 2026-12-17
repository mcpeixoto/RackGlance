# Changelog

## 0.5.0

- CI Jobs window, opened from the popover's CI row: the queue grouped by repository with how
  long each job has waited, and one card per machine with its running and last finished jobs.
  Running jobs show their usual duration and turn orange at twice that.
- The popover's CI row lists the queue by repository and the running jobs by machine.
- The host window's Runners tab shows jobs of single-use (JIT) runners, which leave no logs
  behind on the host.
- All three need a ci-dispatcher on one of the hosts. Without one, the CI row and the Runners
  tab work as before.
- Fixed: hosts behind a `ProxyCommand` that calls a Homebrew tool such as `cloudflared` were
  unreachable when the app was opened from Finder, because `ssh` got a PATH without Homebrew.
- Collector: new slow-tick section `@@dispatch`, only on the host whose
  `~/.config/ci-dispatcher/dispatcher.toml` exists.

## 0.4.1

- Fixed: the GitHub queue could exhaust your GitHub API rate limit. It asked about every
  repository a runner serves every minute, one request per repository plus one per queued run,
  which with ~60 repositories used all 5,000 requests an hour and broke `gh` for everything
  else. Now:
  - conditional requests with ETags, so an unchanged answer is a free `304 Not Modified`;
  - at most 300 counted requests in any hour, and a full pause while fewer than 1,500 are left
    on your account, until the limit resets ("Paused: GitHub API budget low, resumes 17:03" in
    Settings, "queue paused" on the popover's CI row);
  - busy repositories every interval, idle ones a few per cycle (each about every 15 minutes),
    at most 20 requests per cycle;
  - Retry-After and secondary rate limits (403/429) are honoured;
  - only one RackGlance process per user polls (a lock file in Application Support);
    `RACKGLANCE_GITHUB_QUEUE=0` forces the queue off for one run.
- The queue polls at most every 60 s; shorter values in `config.json`
  load unchanged and are raised to 60 s.

## 0.4.0

- Memory in GB: host cards show "used / total GB" (percentage in the tooltip) and a swap line
  when swap is in use; the detail header and the Memory chart are in GB, with the page cache
  as a second series. Older history still shows, scaled from the stored percentage.
- GPUs: one row per card on the host card (name, VRAM bar, utilisation, temperature, power;
  fields an old driver reports as N/A are left out) instead of the GPU chip. The detail
  header shows VRAM, and Overview has a GPU memory chart in GB.
- Processes tab: used / cache / free breakdown, the eight largest commands by memory (processes with the same name summed, with a count) and the
  processes holding GPU memory.
- Collector: `@@mem` adds Buffers, Cached, SReclaimable and Shmem; `@@gpu` appends
  power.limit, fan.speed and uuid after the original seven columns (falling back to the old
  query on drivers that reject a field); new slow-tick sections `@@gpuproc` and `@@topmem`.
  Old captures parse unchanged.
- Alert rules no longer offer the new byte-count metrics; percentages cover them.

## 0.3.0

- CI jobs: a collapsible "CI" row in the popover with running jobs per host and, opt-in,
  jobs queued on GitHub (via your `gh` CLI) with how long they have waited and the host
  they will likely run on. Click a job to open its run.
- Runners tab: running jobs, the last 15 finished jobs with result and duration, and the
  repository each runner serves. The runners chip on a host card lists its running jobs.
- Collector: new `@@ci` section on slow ticks, read from each runner's `.runner` file and
  `_diag/Worker_*.log`; the `@@runner` section is unchanged.
- Config: `githubQueue { enabled, intervalSeconds }`, off by default; older config files
  load unchanged.

## 0.2.0

UI/UX pass.

- Popover: one collapsible alerts row, "N of M hosts up · updated" header, friendly ssh
  errors with last seen and Retry now, last metrics dimmed while reconnecting, CPU
  sparkline on a fixed 0–100 % scale, load per core, labelled chips with tooltips.
- Detail window: host header with live CPU/Mem/Load, charts that break at data gaps,
  hover readout, Disk I/O and GPU charts, empty states, sortable Runners and Disks tables,
  container filter.

## 0.1.0

First release. Menu bar status, per-host cards, history charts (1 h to 30 d), Docker,
systemd, GPU and runner views, alert rules with notifications, import from `~/.ssh/config`.
