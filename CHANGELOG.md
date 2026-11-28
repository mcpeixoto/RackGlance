# Changelog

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
