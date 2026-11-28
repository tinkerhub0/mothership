# Member dashboard

> **Source of truth:** `sites/dashboard/` · `user-vms/` · `lib/tiers.nix` · `modules/microvms/default.nix`

The dashboard reads the roster from Git. Each member file counts as one seat, including parked seats. The roster groups usernames alphabetically within each VM tier (Small, Medium, Large and god) and shows the member count for each group. Only enabled seats count toward assigned RAM. The capacity estimates for Small, Medium, Large and God each use the same remaining RAM budget. The dashboard uses the 62 GiB of physical RAM reported by the operator on 2026-11-29. It subtracts the RAM assigned to enabled seats and shows a warning at the top of the page when that allocation exceeds physical RAM. When assignments reach or exceed physical RAM, all tiers show zero slots and the capacity section explains why. Linux’s available memory reading tracks current usage and can vary while VM assignments stay the same.

Use the dashboard navigation to jump to VM capacity or the member roster. On wide screens, the sidebar also links directly to each tier.

## Preview on your computer

From the repository root, use Python and Nix to generate a page:

```sh
python3 sites/dashboard/dashboard.py --output /tmp/tharavad-member-dashboard/index.html
```

Open the generated HTML file in your browser. The local preview reads member files and tier sizes offline. Use `--repo PATH` to read a separate test checkout.

## Follow membership changes

Run the following in an ordinary VM or on a development computer with Git, Python and a flake-capable Nix compatible with this repository. The directory given to the web server should contain only the generated page. Run both commands as the same user, in separate terminals:

```sh
python3 sites/dashboard/dashboard.py --follow-main --watch --output ./dashboard-public/index.html
python3 -m http.server --bind 127.0.0.1 --directory ./dashboard-public 8000
```

Open `http://127.0.0.1:8000/` on that machine. As of 2026-11-29 the watcher checks the public upstream main branch every minute. When the revision changes, it reads the roster and tier sizes from that revision. A successful check replaces the page in one step. On failure the previous page and timestamp stay visible. An open browser refreshes the page automatically.

## Serve it from Aju

On Aju, the dashboard runs as two user services. One refreshes the page from Git, and the other serves the generated directory on port 8000 at Aju's [mesh](glossary.md) address. User lingering starts the services at boot and keeps them running after logout.

The intended public address is `dashboard.tharavad.xyz`. The route in `user-vms/aju.nix` takes effect after the member change is merged and deployed. See [Put a website online](join.md#put-a-website-online).
