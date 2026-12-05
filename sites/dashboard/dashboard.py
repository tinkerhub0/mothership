"""Render a standalone dashboard from a local checkout or upstream main."""

import argparse
import datetime
import html
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
from string import Template

HERE = Path(__file__).resolve().parent
UPSTREAM = "https://github.com/tinkerhub0/mothership.git"
# Physical memory reported by the operator on 2026-11-29.
PHYSICAL_RAM_MIB = 62 * 1024
STANDARD_TIERS = ("small", "medium", "large")
TIERS = (*STANDARD_TIERS, "god")


def run(args):
    return subprocess.run(args, check=True, capture_output=True, text=True, timeout=180).stdout


def snapshot(repo, revision):
    if revision is None:
        # The offline preview needs only the evaluator, even on a machine without a Nix store.
        expr = """{ root, evaluator }: import (builtins.toPath evaluator) {
          root = builtins.toPath root;
        }"""
        return json.loads(run([
            "nix-instantiate", "--store", "dummy://", "--eval", "--strict", "--json", "--expr", expr,
            "--argstr", "root", str(repo),
            "--argstr", "evaluator", str(HERE / "snapshot.nix"),
        ]))
    ref = f"git+{UPSTREAM}?ref=main&rev={revision}"
    expr = """let flake = builtins.getFlake (builtins.getEnv "DASHBOARD_FLAKE");
      in import (builtins.toPath (builtins.getEnv "DASHBOARD_EVALUATOR")) {
        root = flake.outPath;
      }"""
    result = subprocess.run(
        ["nix", "--extra-experimental-features", "nix-command flakes", "eval",
         "--impure", "--json", "--expr", expr],
        env={**os.environ, "DASHBOARD_FLAKE": ref, "DASHBOARD_EVALUATOR": str(HERE / "snapshot.nix")},
        check=True, capture_output=True, text=True, timeout=300,
    )
    return json.loads(result.stdout)


def render_roster(members):
    groups = {tier: [] for tier in TIERS}
    for member in sorted(members, key=lambda member: member["name"]):
        state = "Enabled" if member["enabled"] else "Parked"
        groups.setdefault(member["tier"], []).append(
            f'<tr><th scope="row">{html.escape(member["name"])}</th>'
            f'<td><span class="state {state.lower()}">{state}</span></td></tr>'
        )

    tables = []
    for tier, rows in groups.items():
        label = html.escape(tier.title() if tier in STANDARD_TIERS else tier)
        count = len(rows)
        body = "".join(rows) or '<tr><td colspan="2">No members in this tier.</td></tr>'
        tables.append(
            f'<table id="tier-{html.escape(tier, quote=True)}"><caption>{label} <span>({count})</span></caption>'
            '<thead><tr><th scope="col">Username</th><th scope="col">Seat status</th></tr></thead>'
            f'<tbody>{body}</tbody></table>'
        )
    return "".join(tables)


def render(data, source, checked):
    members = data["members"]
    ram = data["tierRam"]
    enabled = [member for member in members if member["enabled"]]
    used = sum(ram[member["tier"]] for member in enabled)
    limit = PHYSICAL_RAM_MIB
    available = max(0, limit - used)
    warning = ""
    if used > limit:
        excess = (used - limit) / 1024
        warning = (f'<p class="warning" role="alert"><strong>Warning:</strong> '
                   f'You have over-allocated RAM by {excess:g} GiB. This is risky.</p>')
    capacity_note = (
        "Cannot add VMs. Server RAM is full or over-allocated."
        if available == 0 else "Estimated from remaining RAM if every new VM uses the same tier."
    )
    cards = []
    for tier in TIERS:
        detail = f"{ram[tier] / 1024:g} GiB per VM"
        if tier == "god" and available < ram[tier]:
            detail = f"Needs {ram[tier] / 1024:g} GiB. Only {available / 1024:g} GiB remains for allocation."
        cards.append(f'<div class="tier"><h3>{tier.title()}</h3><strong>{available // ram[tier]}</strong>'
                     f'<span>{detail}</span></div>')
    template = Template((HERE / "page.html").read_text())
    return template.substitute(
        source=html.escape(source), checked=checked, count=len(members), enabled=len(enabled),
        parked=len(members) - len(enabled), used=f"{used / 1024:g}", limit=f"{limit / 1024:g}",
        warning=warning, capacity_note=capacity_note, bar_used=f"{min(used, limit) / 1024:g}",
        available=f"{available / 1024:g}", cards="".join(cards),
        roster=render_roster(members),
    )


def save(output, page):
    output.parent.mkdir(parents=True, exist_ok=True)
    temp = tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=output.parent, delete=False)
    try:
        with temp:
            temp.write(page)
        os.replace(temp.name, output)
    finally:
        Path(temp.name).unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--repo", type=Path, help="local checkout (default: this repository)")
    group.add_argument("--follow-main", action="store_true", help="read the public upstream main branch")
    parser.add_argument("--output", required=True, type=Path, help="destination index.html")
    parser.add_argument("--watch", action="store_true", help="refresh every minute")
    args = parser.parse_args()
    repo = (args.repo or HERE.parents[1]).resolve()
    previous = None
    data = None
    while True:
        try:
            revision = None
            source = "Local checkout"
            if args.follow_main:
                head = run(["git", "ls-remote", "--exit-code", UPSTREAM, "refs/heads/main"])
                match = re.fullmatch(r"([0-9a-f]{40})\s+refs/heads/main\s*", head)
                if match is None:
                    raise ValueError("Unexpected upstream revision")
                revision = match[1]
                source = f"main · {revision[:10]}"
            if revision is None or revision != previous or data is None:
                data = snapshot(repo, revision)
                previous = revision
            checked = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
            save(args.output, render(data, source, checked))
        except (OSError, subprocess.SubprocessError, ValueError, KeyError) as error:
            print(getattr(error, "stderr", None) or str(error), file=sys.stderr)
            if not args.watch:
                return 1
        if not args.watch:
            return 0
        time.sleep(60)


if __name__ == "__main__":
    sys.exit(main())
