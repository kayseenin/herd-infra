# Rebuilding moose-eq from nothing

Target: a working Beelink in about 30 minutes after a fresh Linux Mint 27 install.

## 1. Install Mint 27 Cinnamon
- Boot menu on the Beelink: **F7** (on the RK61 keyboard, switch to USB-wired mode; F7 is Fn+7).
- Username `moose`, hostname `Moose-EQ`.
- Open Timeshift, set it up, and take a "clean install" snapshot.

## 2. Run the setup script
```bash
git clone https://github.com/kayseenin/herd-infra.git ~/homelab
cd ~/homelab && ./scripts/setup.sh
```
The repo is public, so cloning over HTTPS needs no key. The script installs Tailscale (you sign in via a link), the firewall, Docker and Dockge. It's safe to rerun.

Afterwards, log out and back in so `moose` can run `docker` without sudo.

Check it worked:
```bash
tailscale status
sudo ufw status verbose
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
tailscale serve status
```

## 3. By hand (not in the script)

### GitHub push access (deploy key)
Only needed if this machine pushes commits.
```bash
ssh-keygen -t ed25519 -f ~/.ssh/herd-infra-deploy -N "" -C "moose-eq deploy key"
cat ~/.ssh/herd-infra-deploy.pub
```
Add it on GitHub: herd-infra → Settings → Deploy keys → Add, tick **Allow write access**. Then add this to `~/.ssh/config`:
```
Host github.com
  IdentityFile ~/.ssh/herd-infra-deploy
  IdentitiesOnly yes
```
Then switch the repo from HTTPS to SSH and set the commit identity:
```bash
cd ~/homelab
git remote set-url origin git@github.com:kayseenin/herd-infra.git
git config --global user.name "kayseenin"
git config --global user.email "222299922+kayseenin@users.noreply.github.com"
```

### Headless remote desktop (RustDesk + EDID fix)
1. Install the RustDesk **x86_64** `.deb` (not arm64), and enable the service at boot.
2. In RustDesk: Direct IP access on, set a permanent password. Connect from the Mac using the Beelink's Tailscale IP.
3. EDID fix, so it works with no monitor plugged in:
   - With a monitor plugged in, copy `/sys/class/drm/card0-HDMI-A-x/edid` to `/usr/lib/firmware/edid/beelink.bin` (the far HDMI port).
   - Add an initramfs hook at `/etc/initramfs-tools/hooks/edid` that copies the file in, then run `sudo update-initramfs -u`.
   - Add `drm.edid_firmware=HDMI-A-x:edid/beelink.bin video=HDMI-A-x:e` to the GRUB line, then run `sudo update-grub`.
   - Undo: remove those two GRUB additions, then run `update-grub`.
4. The HDMI dummy plug in the parts bin is the fallback.

### Restore app data
Once Backrest is set up: restore `~/homelab/data` from the Mac Mini, then start each stack.

## Escape hatches
- Locked out by the firewall (at the keyboard): `sudo ufw disable`
- Anything else: restore the latest Timeshift snapshot.
