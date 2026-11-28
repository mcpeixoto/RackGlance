# Changelog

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
