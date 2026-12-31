# Rebuilding moose-eq from nothing

Target: a working Beelink, with all its data, after a fresh Linux Mint 27 install. You need the Mac Mini switched on, and Apple Passwords for the restic password.

## 1. Install Mint 27 Cinnamon
- Boot menu on the Beelink: **F7** (on the RK61 keyboard, switch to USB-wired mode; F7 is Fn+7).
- In the BIOS, make it start by itself after a power cut: **Del** at startup (Fn+Backspace on the RK61), then Advanced → AMD CBS → FCH Common Options → AC Power Loss Options → **Always On**. Save with F4. From Linux, `sudo systemctl reboot --firmware-setup` opens the BIOS directly.
- Username `moose`, hostname `Moose-EQ`.
- Open Timeshift, set it up, and take a "clean install" snapshot.

## 2. Run the setup script (first time)
**First, remove the old `moose-eq` from the Tailscale admin page.** Otherwise the new machine gets the name `moose-eq-1`, and the Vaultwarden and ntfy addresses stop matching.
```bash
sudo apt install -y git
git clone https://github.com/kayseenin/herd-infra.git ~/homelab
cd ~/homelab && ./scripts/setup.sh
```
The repo is public, so cloning needs no key. This run installs Tailscale (you sign in via a link), the firewall and Docker. Then it **stops on purpose**, because there's no app data yet.

Log out and back in so `moose` can run `docker` without sudo.

## 3. Set up the key for the Mac Mini
```bash
ssh-keygen -t ed25519 -f ~/.ssh/backup-to-mini -N "" -C "moose-eq backups"
ssh-copy-id -i ~/.ssh/backup-to-mini.pub backup@100.115.30.18
ssh -i ~/.ssh/backup-to-mini -o BatchMode=yes backup@100.115.30.18 "ls ~/Backups/moose-eq"
```
The second command asks you to trust the Mini (`yes`) and for the Mini's `backup` user password (Apple Passwords). The third should list folders including `snapshots`, with no password.

The key logs in as `backup`, a standard user that can only reach the backups, not the main account. To limit the new key further, put `restrict ` in front of its line in `/Users/backup/.ssh/authorized_keys` on the Mini.

## 4. Restore the app data
```bash
cd ~/homelab && ./scripts/restore-data.sh
```
It asks for the restic repo password (Apple Passwords). It brings back every app's data, including Backrest's own settings and schedule.

**The restic password matters most.** Without it, the backups can't be opened by anyone.

**If the Mini is gone too:** run `./scripts/setup.sh --fresh`, make a new Vaultwarden account (see the notes in `stacks/vaultwarden/compose.yaml`), and import the encrypted export from iCloud. Then set up Backrest and Uptime Kuma again by hand.

## 5. Run the setup script again
```bash
cd ~/homelab && ./scripts/setup.sh
```
This time it finds the data, starts every service and adds the scheduled jobs.

## 6. Check it worked
```bash
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
tailscale serve status
crontab -l
sudo ufw status verbose
scripts/backup-health.sh
```
- Twelve containers: dockge, vaultwarden, uptime-kuma, ntfy, glance, open-webui, beszel, beszel-agent, syncthing, my-2027, kiwix (once its files are downloaded), backrest. Every port starts with `127.0.0.1`.
- Eleven web addresses in `tailscale serve status`: 443, 2586, 3001, 5001, 8027, 8082, 8083, 8084, 8085, 8384, 9898. Plus Syncthing's sync port, 22000, as TCP.
- Six cron jobs: two database copies, the front page's news, app checks and machine stats, and the hourly backup check.
- Log in to Vaultwarden, then click **Backup Now** in Backrest and watch it finish.
- The Timeshift check says `down` until step 7 is done.

## 7. By hand (not in the scripts)

### Timeshift
Daily snapshots, then one now: `sudo timeshift --create --comments "rebuilt"`

### Uptime Kuma push addresses (only if they weren't restored)
`data/backup-health.env` holds two lines, `BACKUP_URL='...'` and `TIMESHIFT_URL='...'`, from the two Push monitors in Uptime Kuma. Run `chmod 600` on it, then rerun `setup.sh`.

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

## Practice the restore
Safe any time. It restores into a separate folder and never touches the real data:
```bash
cd ~/homelab && ./scripts/restore-data.sh --drill
```

## Restoring one app on a working machine
Use this when one app breaks, not for a rebuild. Example: Vaultwarden.
1. In Backrest, check that the backup contains the app's folder, then restore that folder to a new location (not over the live one).
2. Stop the app: `docker compose -f ~/homelab/stacks/vaultwarden/compose.yaml down`
3. Move the broken data aside (don't delete it), and move the restored folder into `~/homelab/data/`. Backrest restores as root into a locked folder, so use `sudo`.
4. Start it again with `up -d` in place of `down`, and log in.

## Setting up the backup user on a new Mini
Run these on the Mini, one at a time. SSH is limited to admins by default, so `backup` needs to be added to the SSH group.
```bash
sudo sysadminctl -addUser backup -fullName "Backup" -home /Users/backup -password -
sudo createhomedir -c -u backup
sudo dseditgroup -o edit -a backup -t user com.apple.access_ssh
sudo mkdir -p /Users/backup/Backups
sudo chown backup:staff /Users/backup/Backups
sudo chmod 700 /Users/backup /Users/backup/Backups
chmod 700 ~
```
The last line stops `backup` from reading the main account's home folder. Existing backups go in `/Users/backup/Backups/moose-eq`, owned by `backup`.

## Setting up the Beelink watcher on a new Mini
The Mini checks the Beelink every 5 minutes and alerts through the public ntfy.sh, because the Beelink can't report its own outage. From the Mac:
```bash
cd ~/code/herd-infra
ssh christopher@100.115.30.18 "mkdir -p ~/beelink-watch"
scp scripts/mini/*.sh christopher@100.115.30.18:beelink-watch/
```
Then on the Mini: `bash ~/beelink-watch/install.sh`, and subscribe to the topic it prints in the phone's ntfy app (server: ntfy.sh). The topic name is private, so it isn't in this repo.

To stop it: `sudo launchctl bootout system/local.beelink-watch`

## Setting up the Beszel agent on a new Mini
Puts the Mini on the Machines page. Run `setup.sh` on the Beelink first, then on the Mini:
```
ssh moose@moose-eq cat homelab/scripts/mini/install-beszel-agent.sh > ~/install-beszel-agent.sh
bash ~/install-beszel-agent.sh
```
If this is a different Mini, Beszel still remembers the old one: on the
Beszel website open Settings, Tokens & Fingerprints, and delete the Mac Mini's fingerprint first.

To update Beszel, change the version in `stacks/beszel/compose.yaml` and in the installer
(with its new checksum), then run the installer on the Mini again.

To stop it: `sudo launchctl bootout system/local.beszel-agent`

## Making a new Mini survive a power cut
The Mini runs with no screen or keyboard, so it has to start, log in and join Tailscale by itself.
1. System Settings: FileVault **off**, "Automatically log in as" set to the main account, "Start up automatically after a power failure" on, automatic sleep off.
2. Tailscale's own settings: **Launch at login** on. Ollama also needs to be in Login Items.
3. Install the job that reconnects Tailscale, which opens switched off after a power cut. From the Mac:
```bash
cd ~/code/herd-infra
scp scripts/mini/install-tailscale-keepalive.sh christopher@100.115.30.18:
```
Then on the Mini: `bash ~/install-tailscale-keepalive.sh`

To see when it stepped in: `cat ~/tailscale-keepalive/keepalive.log`

To stop it: `launchctl bootout gui/$(id -u)/local.tailscale-keepalive`

**Tested Dec 27, 2026:** wall plug pulled, then plugged back in. Both machines and every service came back untouched.

## Copying the My 2027 board to a new Mini
Claude's Sunday review can't reach the Beelink, so the Mini keeps a copy of the board for it to read. It fetches a new one every hour, and never changes the board. From the Mac:
```bash
cd ~/code/herd-infra
scp scripts/mini/install-board-copy.sh christopher@100.115.30.18:
```
Then on the Mini: `bash ~/install-board-copy.sh`

The copy is `~/claude-tasks/my-2027-board.json`, and `fetchedAt` inside it says how old it is. If a fetch fails, the last good copy stays and the reason goes in `~/board-copy/board-copy.log`.

To stop it: `launchctl bootout gui/$(id -u)/local.board-copy`

## Setting up local AI on a new Mini
Install the Ollama app, then download the models:
```bash
ollama pull gemma4:12b
ollama pull huihui_ai/gemma-4-abliterated:12b
```
Leave Ollama's "expose to the network" setting **off** (it would open to every network, hotels included). Share it with the tailnet only:
```bash
/Applications/Tailscale.app/Contents/MacOS/Tailscale serve --bg --tcp=11434 tcp://127.0.0.1:11434
```
Open WebUI on the Beelink connects to `http://100.115.30.18:11434`. If the Mini gets a new Tailscale IP, change it in `stacks/open-webui/compose.yaml`.

## Downloading the Kiwix library
The files live in `~/zim` and aren't backed up. This gets the newest version of each (well over 100GB in total, so allow a night, and keep it clear of the 3 AM backup). It's safe to rerun: finished files are skipped and partial ones resume, unless a newer version has come out.
```bash
mkdir -p ~/zim && cd ~/zim
root=https://download.kiwix.org/zim
while read -r dir name; do
  f=$(curl -sL "$root/$dir/" | grep -oE "${name}_[0-9]{4}-[0-9]{2}\.zim" | sort -u | tail -1)
  if [ -n "$f" ]; then echo "Getting $f"; wget -b -c -nv -o "$name.log" "$root/$dir/$f"; else echo "No file found for $name"; fi
done <<'EOF'
wikipedia wikipedia_en_all_maxi
wikipedia wikipedia_en_medicine_maxi
ifixit ifixit_en_all
wikivoyage wikivoyage_en_all_maxi
wiktionary wiktionary_en_all_nopic
wikibooks wikibooks_en_all_maxi
stack_exchange askubuntu.com_en_all
stack_exchange unix.stackexchange.com_en_all
stack_exchange superuser.com_en_all
EOF
```
Then rerun `setup.sh`, or `docker restart kiwix` if it's already running. After an update, delete the older file by hand.

## Lessons
- **Docker ports bypass the firewall.** Always bind to `127.0.0.1` and share with `tailscale serve`.
- **Docker creates missing folders as root.** Make data folders as `moose` first.
- **Chain risky steps with `&&`** so one failure stops the rest. Move data aside instead of deleting it.
- **Don't reboot while `/tmp` holds the only copy of something.**
- **Uptime Kuma uses `http`, not `https`,** for `127.0.0.1` addresses.
- **A failed backup can leave a lock.** In Backrest, open the repo, choose Run Command, and run `unlock`.
- **Keep big downloads away from 3 AM.** On Dec 26, 2026 the connection to the Mini dropped during the nightly backup while a large download was running (likely cause, not proven).

## Escape hatches
- Locked out by the firewall (at the keyboard): `sudo ufw disable`
- Anything else: restore the latest Timeshift snapshot.
