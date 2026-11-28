#!/usr/bin/env python3
"""Make a captured collector stream safe to commit: keep N snapshots, replace names.

usage: sanitize_fixture.py RAW OUT --host NAME [--snapshots 3]
Replaces the hostname, home-directory users, runner repo names and container names
with stable placeholders, so fixtures can live in a public repo.
"""
import argparse, re

ap = argparse.ArgumentParser()
ap.add_argument("raw"); ap.add_argument("out")
ap.add_argument("--host", required=True)
ap.add_argument("--snapshots", type=int, default=3)
a = ap.parse_args()

text = open(a.raw).read()
snaps = re.findall(r"@@begin .*?@@end\n", text, re.S)[: a.snapshots]
maps = {"runner": {}, "ctr": {}}

def alias(kind, key):
    m = maps[kind]
    if key not in m:
        m[key] = f"{'repo' if kind == 'runner' else 'app'}{len(m) + 1}"
    return m[key]

out = []
for s in snaps:
    sec = None
    for line in s.splitlines():
        if line.startswith("@@"):
            sec = line[2:].split(" ")[0]; out.append(line); continue
        if sec == "host" and line.startswith("Linux "):
            p = line.split(); p[1] = a.host; line = " ".join(p)
        line = re.sub(r"/(home|media|Users)/[^/\s]+", r"/\1/user", line)
        if sec == "runner":
            line = re.sub(r"/repos/([^/]+)/", lambda m: f"/repos/{alias('runner', m.group(1))}/", line)
        if sec == "docker":
            f = line.split("\t")
            if len(f) >= 2: f[1] = alias("ctr", f[1]); line = "\t".join(f)
        if sec == "units":
            line = re.sub(r"^(\S+?)(@[^.\s]*)?\.service", lambda m: m.group(1) + ".service", line)
        out.append(line)
open(a.out, "w").write("\n".join(out) + "\n")
