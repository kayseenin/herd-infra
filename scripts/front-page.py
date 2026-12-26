#!/usr/bin/env python3
"""
front-page.py: gathers what the Glance front page shows.

  front-page.py news       picks three stories per topic
  front-page.py services   checks every app for updates and known security holes
  front-page.py machines   how busy each machine is, and its traffic (from Beszel)

Runs from moose's crontab: news and services each morning, machines every
minute. It writes news.json, services.json and machines.json into data/front-page/, and Glance reads them from there.

What to change, and where: topics, news sites and apps are all in
stacks/glance/front-page.json. You shouldn't need to edit this file.

No passwords or keys are used. It reads public feeds and GitHub's public API.
"""
import html
import json
import os
import re
import sqlite3
import subprocess
import sys
import time
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta, timezone
from email.utils import parsedate_to_datetime

REPO = os.path.realpath(os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
CONFIG = os.environ.get("FRONT_PAGE_CONFIG", os.path.join(REPO, "stacks/glance/front-page.json"))
OUT = os.environ.get("FRONT_PAGE_OUT", os.path.join(REPO, "data/front-page"))
BESZEL = os.environ.get("FRONT_PAGE_BESZEL", os.path.join(REPO, "data/beszel/hub/data.db"))
NTFY = os.environ.get("FRONT_PAGE_NTFY", "http://127.0.0.1:2586/lab-alerts")
GITHUB = os.environ.get("FRONT_PAGE_GITHUB", "https://api.github.com")
AGENT = "linux:herd-infra-front-page:1.0 (personal dashboard)"
PER_TOPIC = 3


def say(*words):
    print(*words, flush=True)


def get(url, accept="*/*"):
    req = urllib.request.Request(url, headers={"User-Agent": AGENT, "Accept": accept})
    with urllib.request.urlopen(req, timeout=20) as r:
        return r.read(5_000_000)


def load(name, fallback):
    try:
        with open(os.path.join(OUT, name), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return fallback


def save(name, data):
    # Write beside it, then swap, so Glance never reads a half-written file.
    path = os.path.join(OUT, name)
    with open(path + ".tmp", "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
    os.replace(path + ".tmp", path)


def stamp():
    return datetime.now().strftime("%b %-d, %-I:%M %p")


# ---------------------------------------------------------------- news

def local(tag):
    return tag.rsplit("}", 1)[-1]


def when(text):
    text = (text or "").strip()
    for parse in (parsedate_to_datetime, lambda t: datetime.fromisoformat(t.replace("Z", "+00:00"))):
        try:
            d = parse(text)
            return d if d.tzinfo else d.replace(tzinfo=timezone.utc)
        except (ValueError, TypeError):
            pass
    return None


def read_feed(raw):
    """RSS or Atom in, a list of {title, url, at} out, in the feed's own order."""
    items = []
    for node in ET.fromstring(raw).iter():
        if local(node.tag) not in ("item", "entry"):
            continue
        title = url = ""
        at = None
        for part in node:
            name = local(part.tag)
            if name == "title" and not title:
                title = " ".join(html.unescape("".join(part.itertext())).split())
            elif name == "link" and not url:
                if part.get("rel", "alternate") == "alternate":
                    url = (part.get("href") or part.text or "").strip()
            elif name in ("pubDate", "published", "updated", "date") and at is None:
                at = when(part.text)
        if title and re.match(r"https?://", url):
            items.append({"title": title[:220], "url": url, "at": at})
    return items


def from_sites(sites, problems):
    """The newest stories, taking turns between sites so none crowds out the rest."""
    piles = []
    for site in sites:
        try:
            cut = datetime.now(timezone.utc) - timedelta(days=site.get("days", 3))
            fresh = [i for i in read_feed(get(site["url"])) if i["at"] and i["at"] > cut]
            fresh.sort(key=lambda i: i["at"], reverse=True)
            piles.append([{"title": i["title"], "url": i["url"], "from": site["name"]} for i in fresh])
        except Exception as e:  # one broken feed must not stop the rest
            problems.append(f"{site['name']}: {e}")
    out, used = [], set()
    for turn in range(PER_TOPIC):
        for story in (p[turn] for p in piles if len(p) > turn):
            if story["title"].lower() not in used:
                out.append(story)
                used.add(story["title"].lower())
    return out[:PER_TOPIC]


def news(cfg):
    old = load("news.json", {})
    problems, out = [], {"updated": stamp()}
    for page in ("news", "off"):
        before = {t["name"]: t["items"] for t in old.get(page, {}).get("topics", [])}
        topics = []
        for t in cfg[page]:
            items = from_sites(t["sites"], problems)
            if not items and before.get(t["name"]):
                items = before[t["name"]]          # yesterday's beats an empty box
            topics.append({"name": t["name"], "items": items})
            say(f"{t['name']}: {len(items)} stories")
        out[page] = {"topics": topics, "count": sum(len(t["items"]) for t in topics)}
    # Home shows the first story from each news topic.
    out["top"] = [t["items"][0] for t in out["news"]["topics"] if t["items"]]
    out["problems"] = problems
    save("news.json", out)
    for p in problems:
        say("PROBLEM", p)


# ---------------------------------------------------------------- services

def ver(text):
    m = re.search(r"\d+(?:\.\d+)*", str(text or ""))
    return tuple(int(n) for n in m.group(0).split(".")) if m else None


def compare(a, b):
    size = max(len(a), len(b))
    a, b = a + (0,) * (size - len(a)), b + (0,) * (size - len(b))
    return (a > b) - (a < b)


def in_range(current, text):
    """Is this version inside a range such as '>= 1.2, < 1.4'? None = can't tell."""
    text = str(text or "").replace("≤", "<=").replace("≥", ">=").replace("&lt;", "<").replace("&gt;", ">")
    text = re.sub(r"(\d)-(?:alpha|beta|rc|pre|dev)[.\w]*", r"\1", text)      # 2.0.0-beta.1 counts as 2.0.0
    text = re.sub(r"(\d)\s+(?:-|–|to|through)\s+v?(\d)", r"\1, <= \2", text)
    if not text.strip():
        return None
    for option in re.split(r"\|\||;|\bor\b", text):
        rules = re.findall(r"(<=|>=|<|>|=)?\s*v?(\d+(?:\.\d+)*)", option)
        if not rules:
            return None
        if not any(op for op, _ in rules):                     # a plain list of versions
            if any(compare(current, ver(n)) == 0 for _, n in rules):
                return True
            continue
        fits = True
        for i, (op, number) in enumerate(rules):
            c = compare(current, ver(number))
            if not op:
                op = ">=" if i == 0 else "="                    # "1.0 <= 1.4"
            fits &= {"<": c < 0, "<=": c <= 0, ">": c > 0, ">=": c >= 0, "=": c == 0}[op]
        if fits:
            return True
    return False


def affects(current, advisory):
    """True, False or None (can't tell) for one published advisory."""
    answers = []
    for v in advisory.get("vulnerabilities") or [{}]:
        hit = in_range(current, v.get("vulnerable_version_range"))
        fixed = [ver(p) for p in re.split(r"[,;]|\bor\b", v.get("patched_versions") or "") if ver(p)]
        if hit is None and fixed:
            hit = all(compare(current, f) < 0 for f in fixed)
        # Notices often leave the range open-ended. At or past the newest fix = safe.
        if hit and fixed and all(compare(current, f) >= 0 for f in fixed):
            hit = False
        answers.append(hit)
    return True if True in answers else (None if None in answers else False)


def running_version(app):
    """What is really running, not what we hope is running."""
    try:
        if app.get("version_url"):
            return json.loads(get(app["version_url"]))["version"]
        if app.get("package"):                      # floating tags such as ':2'
            cmd = ["docker", "exec", app["container"], "node", "-p", f"require('{app['package']}').version"]
            return subprocess.run(cmd, capture_output=True, text=True, timeout=30, check=True).stdout.strip()
        cmd = ["docker", "inspect", "-f", "{{.Config.Image}}", app["container"]]
        image = subprocess.run(cmd, capture_output=True, text=True, timeout=30, check=True).stdout.strip()
        return image.rsplit(":", 1)[1].lstrip("v").split("-")[0]
    except Exception as e:
        say("PROBLEM", app["name"], "version:", e)
        return ""


def github(path):
    return json.loads(get(f"{GITHUB}/repos/{path}", "application/vnd.github+json"))


SECURITY_WORDS = re.compile(r"security (?:fix|advisor|release|update|issue|patch)|vulnerabilit|CVE-\d{4}|GHSA-", re.I)
SERIOUS = ("critical", "high")


def alert(title, text, tag, click=""):
    head = {"Title": title.encode("ascii", "ignore").decode(), "Tags": tag, "Priority": "high"}
    if click:
        head["Click"] = click
    try:
        urllib.request.urlopen(urllib.request.Request(NTFY, data=text.encode(), headers=head), timeout=10).close()
        return True
    except Exception as e:
        say("PROBLEM alert not sent:", e)
        return False


def services(cfg):
    old = {a["name"]: a for a in load("services.json", {}).get("apps", [])}
    told = load("told.json", [])
    apps, holes, unsure, failed = [], [], [], []
    for app in cfg["services"]:
        entry = {"name": app["name"], "what": app["what"], "url": app["url"], "version": "", "level": "ok", "note": "Up to date"}
        apps.append(entry)
        if not app.get("repo"):
            entry.update(version="Your own app", note="No outside updates")
            continue
        now = running_version(app)
        current = ver(now)
        entry["version"] = now
        if not current:
            entry.update(level="unknown", note="Couldn't read its version")
            failed.append(app["name"])
            continue
        try:
            releases = github(app["repo"] + "/releases?per_page=20")
            advisories = github(app["repo"] + "/security-advisories?per_page=100")
        except Exception as e:
            say("PROBLEM", app["name"], "GitHub:", e)
            entry.update(level="unknown", note="Check failed" + (", was: " + old[app["name"]]["note"] if app["name"] in old and not old[app["name"]]["note"].startswith("Check failed") else ""))
            failed.append(app["name"])
            continue

        newer = [r for r in releases if not r.get("prerelease") and not r.get("draft")
                 and ver(r["tag_name"]) and compare(ver(r["tag_name"]), current) > 0]
        if newer:
            latest = max(newer, key=lambda r: ver(r["tag_name"]))
            name = latest["tag_name"].lstrip("v")
            secure = any(SECURITY_WORDS.search(r.get("body") or "") for r in newer)
            entry.update(level="security" if secure else "update",
                         note=f"{name} is out" + (", with security fixes" if secure else ""), link=latest["html_url"])
            if secure:
                for r in newer:
                    more = 0            # also show the lines right after a "Security" heading
                    for line in filter(str.strip, (r.get("body") or "").splitlines()):
                        hit = SECURITY_WORDS.search(line)
                        more = 8 if hit and line.startswith(("#", "**")) else more - 1
                        if hit or more >= 0:
                            say(f"  NOTES {app['name']} {r['tag_name']}: {line.strip()[:300]}")
            key = f"{app['name']} {name} security"
            if secure and key not in told and alert(f"{app['name']}: security update",
                    f"Version {name} is out and its notes mention security fixes. You're on {now}.", "lock", latest["html_url"]):
                told.append(key)

        for a in advisories:
            hit = affects(current, a)
            found = {"app": app["name"], "version": now, "summary": a.get("summary") or "", "severity": a.get("severity") or "unknown",
                     "link": a.get("html_url") or "", "fixed": next((v.get("patched_versions") for v in a.get("vulnerabilities") or [] if v.get("patched_versions")), "")}
            if hit:
                holes.append(found)
                ranges = "; ".join(f"{v.get('vulnerable_version_range')} -> {v.get('patched_versions') or 'no fix listed'}" for v in a.get("vulnerabilities") or [])
                say(f"  HOLE {app['name']} [{found['severity']}] {found['summary']} | affects {ranges} | {found['link']}")
                entry.update(level="hole", note="Security hole" + (f", {name} is out" if newer else ", no update yet"))
                key = f"{app['name']} {a.get('ghsa_id')}"
                if found["severity"] in SERIOUS and key not in told and alert(
                        f"{app['name']}: {found['severity']} security hole",
                        found["summary"].rstrip(".") + "." + (f" Fixed in {found['fixed']}." if found["fixed"] else " No fix listed yet."), "rotating_light", found["link"]):
                    told.append(key)
            elif hit is None and (when(a.get("published_at")) or datetime.min.replace(tzinfo=timezone.utc)) > datetime.now(timezone.utc) - timedelta(days=90):
                unsure.append(found)
        say(f"{app['name']} {now}: {entry['note']}")

    rank = {"critical": 0, "high": 1, "medium": 2, "low": 3}
    holes.sort(key=lambda h: rank.get(h["severity"], 4))
    save("services.json", {"checked": stamp(), "apps": apps, "holes": holes, "unsure": unsure, "failed": failed,
                           "updates": sum("link" in a for a in apps)})
    save("told.json", told)


# ---------------------------------------------------------------- machines

# Beszel keeps fine detail for an hour, then averages. Minutes per record:
SPANS = {"1m": 1, "10m": 10, "20m": 20, "120m": 120}


def size(n, rate=False):
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if n < 1000 or unit == "TB":
            return f"{n:.0f} {unit}" + ("/s" if rate else "") if n >= 10 or unit == "B" else f"{n:.1f} {unit}" + ("/s" if rate else "")
        n /= 1000


def ago(seconds):
    for name, length in (("day", 86400), ("hour", 3600), ("minute", 60)):
        n = int(seconds // length)
        if n:
            return f"{n} {name}{'s' if n != 1 else ''}"
    return "under a minute"


def traffic(records, now, slots, hours):
    """Bytes down and up in each slot, oldest first, from the finest records available."""
    out = []
    for i in range(slots):
        end = now - (slots - 1 - i) * hours * 3600
        start, down, up = end - hours * 3600, 0, 0
        best = 0
        for kind, minutes in SPANS.items():
            # A record is saved at the end of the minutes it covers. Use the kind
            # that covers most of this slot; when it's close, the finer one wins.
            hits = [b for k, at, b in records if k == kind and start < at - minutes * 30 <= end]
            covered = min(len(hits) * minutes, hours * 60)
            if covered > best * 1.1:
                best, seconds = covered, covered * 60 / len(hits)
                down, up = sum(b[1] for b in hits) * seconds, sum(b[0] for b in hits) * seconds
        out.append((down, up))
    return out


def machines(cfg):
    db = sqlite3.connect(f"file:{BESZEL}?mode=ro", uri=True, timeout=10)
    now, out = time.time(), []
    for key, name, status, info, updated in db.execute("SELECT id, name, status, info, updated FROM systems ORDER BY name"):
        info = json.loads(info or "{}")
        records, latest = [], {}
        for kind, created, stats in db.execute(
                "SELECT type, created, stats FROM system_stats WHERE system = ? AND type IN ('1m','10m','20m','120m') ORDER BY created", (key,)):
            stats = json.loads(stats)
            records.append((kind, when(created).timestamp(), stats.get("b") or [0, 0]))
            if kind == "1m":
                latest = stats
        silent = now - when(updated).timestamp()
        m = {"name": name, "up": status == "up" and silent < 300}
        if not info.get("v"):
            m["note"] = "Its agent isn't set up yet"
            out.append(m)
            continue
        mem, up_down = latest.get("mem") or [0, 0], latest.get("b") or [0, 0]
        day, week = traffic(records, now, 24, 1), traffic(records, now, 84, 2)
        top = max([d + u for d, u in day] + [1])
        m.update({
            "note": f"Up {ago(info.get('u', 0))}" if m["up"] else f"No word for {ago(silent)}",
            "cpu": round(info.get("cpu", 0)), "mem": round(info.get("mp", 0)), "disk": round(info.get("dp", 0)),
            "memText": f"{mem[1] / 2**30:.1f} of {mem[0] / 2**30:.0f} GB",
            "diskText": f"{latest.get('du', 0):.0f} of {latest.get('d', 0):.0f} GB",
            "temp": f"{info['dt'] * 9 / 5 + 32:.0f}°F" if info.get("dt") else "",
            "down": size(up_down[1], True), "send": size(up_down[0], True),
            "dayDown": size(sum(d for d, _ in day)), "dayUp": size(sum(u for _, u in day)),
            "weekDown": size(sum(d for d, _ in week)), "weekUp": size(sum(u for _, u in week)),
            "peak": size(top),
            # Each bar is one hour: heights are a percent of the busiest hour.
            "bars": [{"down": round(d / top * 100, 1), "up": round(u / top * 100, 1),
                      "label": f"{datetime.fromtimestamp(now - (24 - i) * 3600):%-I %p}: {size(d)} down, {size(u)} up"}
                     for i, (d, u) in enumerate(day)],
        })
        out.append(m)
    db.close()
    save("machines.json", {"machines": out})
    say(", ".join(f"{m['name']}: {m['note']}" for m in out) or "No machines yet")


if __name__ == "__main__":
    job = {"news": news, "services": services, "machines": machines}.get(sys.argv[1] if len(sys.argv) > 1 else "")
    if not job:
        sys.exit("Use: front-page.py news, front-page.py services or front-page.py machines")
    os.makedirs(OUT, exist_ok=True)
    say(f"--- {datetime.now():%F %T} {sys.argv[1]} ---")
    with open(CONFIG, encoding="utf-8") as f:
        job(json.load(f))
    say("ok")
