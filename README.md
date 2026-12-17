# RackGlance

Your servers in the macOS menu bar: status, load and history over plain SSH.
Nothing to install on the servers.

- CPU, memory, swap, load, network, disk I/O and disk usage, sampled every few seconds
- RAM as used / total GB with the page cache split out, and per-GPU VRAM, utilisation,
  temperature and power for NVIDIA cards
- The processes holding the most RAM, and the ones holding GPU memory
- History for 1 hour, 24 hours, 7 days and 30 days, kept in a local SQLite file
- Docker containers, failed systemd units, NVIDIA GPUs and GitHub Actions self-hosted runners, when the host has them
- GitHub Actions jobs on your self-hosted runners: what is running where, recent results, and
  (optional, through your `gh` CLI) the jobs still waiting for a runner
- With a ci-dispatcher on one of the hosts: the queue by repository and every machine's jobs
- Notifications when a host is unreachable, a disk fills up, load stays high, a unit fails or a container goes down

## Install

Download the latest `RackGlance-<version>.dmg` from [Releases](https://github.com/mcpeixoto/RackGlance/releases),
open it and drag RackGlance to Applications. Or with Homebrew:

```bash
brew tap mcpeixoto/tap
brew trust --cask mcpeixoto/tap/rackglance   # Homebrew asks you to trust third-party casks
brew install --cask mcpeixoto/tap/rackglance
```

Requires macOS 14 or later.

## Add a host

Open Settings → Hosts and click +. The SSH target is whatever you would type after `ssh`:
an alias from `~/.ssh/config` or `user@server`. "Import from ~/.ssh/config" lists your aliases.

RackGlance runs `/usr/bin/ssh` with `BatchMode=yes`, so the host must accept your key
without a password prompt (ssh-agent, a key file, or a `ProxyCommand` such as
`cloudflared access ssh` all work, because your ssh config applies unchanged).

Monitored hosts need a POSIX `sh` and Linux `/proc`. Docker, `systemctl`, `nvidia-smi`
and runners are picked up when present.

If the icon does not appear, the menu bar is probably full: on a MacBook with a notch,
macOS hides the items that do not fit. Quit a few other menu bar apps, or use a tool that
manages menu bar overflow.

## CI jobs

When a host runs GitHub Actions self-hosted runners, the popover gets a "CI" row: jobs
running now (repository, workflow, job, host, elapsed time) and, if you turn the queue on,
jobs GitHub has queued with no runner yet. Click a job to open its run on GitHub. The
detail window's Runners tab lists running jobs, the last 15 finished jobs with their result
and duration, and every runner with the repository it serves.

Running and finished jobs come from the runners themselves: every slow sample the collector
reads each runner's `.runner` file and the newest `_diag/Worker_*.log` files. Nothing is
asked of GitHub for that part.

Queued jobs are only visible through the GitHub API. Turn on Settings → General → "Show
GitHub Actions queue (uses gh CLI)" and RackGlance calls your own
[`gh`](https://cli.github.com) for the repositories your runners are registered to:
`gh api repos/<repo>/actions/runs?status=queued`, then the jobs of each queued run. It
needs `gh auth login` done once, and runs at most four `gh` processes at a time. Runners
registered to an organisation are listed in Settings but their queue is not polled. A queued
job whose labels name a host (or the prefix of its runner names, such as `buildbox` for
`buildbox-2`) shows that host as its likely target.

These calls come out of the same 5,000-requests-an-hour REST limit as everything else you
do with `gh`, so the poll is kept small:

- Busy repositories (a job running or finished in the last two hours, or one queued last
  time) are asked every interval, 60 seconds by default. Idle ones are asked a few at a
  time, so each comes round about every 15 minutes. One cycle makes at most 20 requests.
- Every request carries the ETag of the previous answer. GitHub answers an unchanged list
  with `304 Not Modified`, which does not count against the limit, and an idle repository's
  queue rarely changes.
- RackGlance makes at most 300 counted requests in any hour, and pauses entirely while fewer
  than 1,500 are left on your account, until the limit resets (Settings shows when). It
  reads `gh api rate_limit`, which is free, before its first request and every 10 minutes.
  Retry-After and secondary rate limits (403/429) are honoured.
- Only one RackGlance process per user polls; a second copy shows "Another RackGlance
  instance is polling".

Worst case is therefore 300 counted requests an hour, 6% of the limit. With 60 watched
repositories and a handful busy, a cycle is about 13 runs requests, nearly all of them free
304s, plus one jobs request per queued run.

## How it works

For each host RackGlance opens one long-lived SSH session and pipes
[`collector.sh`](Sources/RackCore/Resources/collector.sh) to `sh -s`. The script only reads
`/proc`, `df`, `ps` and, every sixth sample, `docker ps`, `docker stats` and
`systemctl list-units --failed`, plus the runners' `.runner` files and recent `_diag` logs.
On a host that runs a ci-dispatcher it also asks that daemon, on localhost, for its job queue.
It changes nothing on the server and leaves nothing behind
when the session ends. Read it before you point it at a server, it is short.

## Privacy

No account, no telemetry, no network calls besides your own SSH connections. The one
exception is opt-in and off by default: the GitHub Actions queue calls the GitHub API
through your `gh` CLI, with gh's own login. RackGlance never sees or stores that token.
Configuration lives in `~/Library/Application Support/RackGlance/config.json` and history in
`metrics.sqlite3` next to it. RackGlance never stores passwords or keys: authentication is
entirely your ssh setup.

## Config file

Settings writes `config.json`; you can also edit it while the app is closed.

```json
{
  "hosts": [
    { "id": "8C1A…", "name": "VPS", "sshTarget": "root@203.0.113.10",
      "interval": 5, "slowEvery": 6, "enabled": true }
  ],
  "menuBarStyle": "dotAndWorstCPU",
  "notificationsEnabled": true,
  "launchAtLogin": false,
  "githubQueue": { "enabled": false, "intervalSeconds": 60 },
  "rules": [
    { "id": "…", "metric": "diskUsedMaxPercent", "comparison": "above",
      "threshold": 90, "forSeconds": 300, "enabled": true }
  ]
}
```

`interval` is seconds between samples. Docker and systemd are read every `slowEvery`
samples because `docker stats` is slow on hosts with many containers. `githubQueue` turns the queue poll on and sets its interval for busy repositories (60 s by default and minimum;
shorter values are raised to 60; it backs off up to 15 minutes on errors and rate limits). Omit `hostID` in a
rule to apply it to every host. Metric names are listed in
[`Models.swift`](Sources/RackCore/Models.swift) (`MetricKey`).

## Build

```bash
brew install xcodegen
swift test
xcodegen generate && open RackGlance.xcodeproj
```

`RACKGLANCE_SHOW_POPOVER=1` opens the popover in a normal window as well, and
`RACKGLANCE_SHOW_DETAIL=<host name>` opens that host's detail window. Both help when taking
screenshots. `RACKGLANCE_GITHUB_QUEUE=1` turns the queue on for that run only, without
saving it (the request budget above still applies), `RACKGLANCE_GITHUB_QUEUE=0` keeps it off
for that run whatever the setting says, and `RACKGLANCE_EXPAND_CI=1` opens the CI row expanded.

## Roadmap

- macOS and BSD hosts
- Optional agent and Prometheus / node_exporter sources
- Temperatures and SMART

## License

MIT
