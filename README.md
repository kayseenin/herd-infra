# herd-infra

Compose files, scripts and docs for my self-hosted homelab: a Beelink EQR6
(Ryzen 9 6900HX, Linux Mint 27) running Docker, reachable only over Tailscale.

## Layout
- `infra/`   lab tools (Dockge)
- `stacks/`  one folder per app, managed in Dockge
- `scripts/` setup and maintenance scripts
- `data/`    app data — not in git, backed up separately

## Rules
- Every long-running service has a compose file here.
- Container ports bind to 127.0.0.1 and reach the tailnet via `tailscale serve`.
- No secrets in git: `.env` stays local, `.env.example` gets committed.
