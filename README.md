# herd-infra

Compose files, scripts and docs for my self-hosted homelab: a Beelink EQR6
(Ryzen 9 6900HX, Linux Mint 27) running Docker, reachable only over Tailscale.

## Layout
- `infra/`   lab tools (Dockge, Backrest)
- `stacks/`  one folder per app, managed in Dockge
- `scripts/` setup, restore and backup scripts
- `data/`    app data — not in git, backed up separately

## Front page
Glance shows what's due, which services are up, known security holes in the versions
running here, and a short daily news list. Topics and apps are set in
`stacks/glance/front-page.json`; `scripts/front-page.py` gathers them each morning.

## Rules
- Every long-running service has a compose file here.
- Container ports bind to 127.0.0.1 and reach the tailnet via `tailscale serve`.
- No secrets in git: `.env` stays local, `.env.example` gets committed.

## Rebuilding
`scripts/setup.sh` and `scripts/restore-data.sh` rebuild the whole box. Steps: [docs/REBUILD.md](docs/REBUILD.md).
