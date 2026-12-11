#!/usr/bin/env python3
"""web.py -- read-only public-web helpers for localllm (stdlib only).

  web.py location                 detect country from TIMEZONE/LOCALE (no network)
  web.py sources [CC]             curated RSS sources for a country
  web.py search <query>           Bing RSS web search (title/url/snippet)
  web.py fetch <url>              strip a web page down to readable text
  web.py news [CC|auto] [limit]   headlines+summaries from local RSS sources

Only http(s) URLs are fetched. Timeouts + byte caps. Nothing is written.
The LLM still runs locally; these tools deliberately use the network ON REQUEST.
"""
import html
import ipaddress
import json
import os
import re
import socket
import sys
import urllib.parse
import urllib.request
from html.parser import HTMLParser
import xml.etree.ElementTree as ET

UA = "Mozilla/5.0 (compatible; AequalynLocalLLM/1.0; +local)"


def _public_url(url):
    """Refuse anything that is not a public internet host.

    The model invokes these tools, and read tools need no confirmation, so a
    URL must never reach this machine's own services (loopback, LAN, link-local
    or reserved addresses) or a name resolving to one. Redirects are re-checked
    by _GuardedRedirect below.
    """
    parts = urllib.parse.urlsplit(url)
    host = (parts.hostname or "").lower()
    if not host or host == "localhost" or host.endswith(".local"):
        raise ValueError("refused non-public host: " + host)
    try:
        infos = socket.getaddrinfo(host, parts.port or (443 if parts.scheme == "https" else 80),
                                   proto=socket.IPPROTO_TCP)
    except OSError:
        raise ValueError("cannot resolve host: " + host)
    for info in infos:
        ip = ipaddress.ip_address(info[4][0])
        if (ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_reserved
                or ip.is_multicast or ip.is_unspecified):
            raise ValueError("refused non-public address for host: " + host)
    return url


class _GuardedRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        _public_url(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def get(url, timeout=15, maxbytes=800000):
    if not re.match(r"^https?://", url, re.I):
        raise ValueError("only http(s) URLs are allowed")
    _public_url(url)
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept-Language": "en,ro;q=0.8"})
    opener = urllib.request.build_opener(_GuardedRedirect())
    with opener.open(req, timeout=timeout) as r:
        data = r.read(maxbytes)
        ctype = r.headers.get("Content-Type", "")
    charset = re.search(r"charset=([\w-]+)", ctype)
    enc = charset.group(1) if charset else "utf-8"
    try:
        return data.decode(enc, errors="replace"), ctype
    except LookupError:
        return data.decode("utf-8", errors="replace"), ctype


class Text(HTMLParser):
    SKIP = {"script", "style", "noscript", "svg", "head", "nav", "footer", "iframe", "form"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.parts, self.skip = [], 0

    def handle_starttag(self, tag, attrs):
        if tag in self.SKIP:
            self.skip += 1

    def handle_endtag(self, tag):
        if tag in self.SKIP and self.skip:
            self.skip -= 1

    def handle_data(self, data):
        if not self.skip and data.strip():
            self.parts.append(data.strip())


def to_text(raw, limit=30000):
    p = Text()
    try:
        p.feed(raw)
    except Exception:
        pass
    text = html.unescape(re.sub(r"\s+", " ", " ".join(p.parts)))
    return text[:limit]


def items(raw):
    """Parse RSS/Atom into (title, link, date, summary)."""
    out = []
    try:
        root = ET.fromstring(raw)
    except Exception:
        return out
    for e in root.iter():
        tag = e.tag.split("}")[-1].lower()
        if tag != "item" and tag != "entry":
            continue
        d = {}
        for c in e:
            k = c.tag.split("}")[-1].lower()
            if k not in d:
                d[k] = (c.text or "").strip()
                if k == "link" and not d[k]:
                    d[k] = c.attrib.get("href", "")
        title = d.get("title", "")
        link = d.get("link", "")
        date = d.get("pubdate") or d.get("published") or d.get("updated") or ""
        summary = to_text(d.get("description") or d.get("summary") or d.get("content") or "", 600)
        if title:
            out.append((title, link, date, summary))
    return out


FEEDS = {
    "RO": [("HotNews", "https://www.hotnews.ro/rss"), ("Digi24", "https://www.digi24.ro/rss")],
    "US": [("NPR", "https://feeds.npr.org/1001/rss.xml"), ("AP Top News", "https://rss.apnews.com/apf-topnews")],
    "GB": [("BBC UK", "https://feeds.bbci.co.uk/news/uk/rss.xml")],
    "DE": [("DW", "https://rss.dw.com/rdf/rss-en-all")],
    "FR": [("France24", "https://www.france24.com/en/rss")],
    "IT": [("ANSA", "https://www.ansa.it/sito/notizie/topnews/topnews_rss.xml")],
    "ES": [("El Pais", "https://feeds.elpais.com/mrss-s/pages/episode/facebook_ES/ES/_portada.xml")],
    "CA": [("CBC", "https://www.cbc.ca/news/canada/rss.xml")],
    "AU": [("ABC AU", "https://www.abc.net.au/news/feed/51120/rss.xml")],
}
WORLD = [("BBC World", "https://feeds.bbci.co.uk/news/world/rss.xml"),
         ("DW World", "https://rss.dw.com/rdf/rss-en-all")]

TZ_COUNTRY = {
    "Europe/Bucharest": "RO", "Europe/London": "GB", "Europe/Berlin": "DE",
    "Europe/Paris": "FR", "Europe/Rome": "IT", "Europe/Madrid": "ES",
    "Europe/Amsterdam": "NL", "Europe/Warsaw": "PL", "Europe/Prague": "CZ",
    "Europe/Stockholm": "SE", "Europe/Oslo": "NO", "Europe/Helsinki": "FI",
    "Europe/Athens": "GR", "Europe/Lisbon": "PT", "Europe/Vienna": "AT",
    "Europe/Zurich": "CH", "Europe/Dublin": "IE", "Europe/Brussels": "BE",
    "America/New_York": "US", "America/Chicago": "US", "America/Denver": "US",
    "America/Los_Angeles": "US", "America/Toronto": "CA", "America/Vancouver": "CA",
    "Australia/Sydney": "AU", "Australia/Melbourne": "AU", "Asia/Tokyo": "JP",
    "Asia/Seoul": "KR", "Asia/Shanghai": "CN", "Asia/Kolkata": "IN",
    "America/Sao_Paulo": "BR", "America/Mexico_City": "MX",
}
LOCALE_COUNTRY = {"ro": "RO", "en": "GB", "de": "DE", "fr": "FR", "it": "IT", "es": "ES"}


def location():
    tz = ""
    try:
        tz = os.readlink("/etc/localtime").split("zoneinfo/")[-1]
    except OSError:
        tz = os.environ.get("TZ", "")
    cc = TZ_COUNTRY.get(tz, "")
    if not cc:
        cc = TZ_COUNTRY.get(tz, "")
    lang = os.environ.get("LANG", "")
    if not cc and "_" in lang:
        cc = LOCALE_COUNTRY.get(lang.split("_")[0], "")
    print(json.dumps({"country": cc or "WORLD", "timezone": tz, "locale": lang,
                      "source": "timezone" if tz else "locale"}))


def user_feeds():
    path = os.path.join(os.environ.get("HOME", ""), ".config/aequalyn/localllm/news-feeds.json")
    try:
        data = json.load(open(path))
        if isinstance(data, dict):
            data = data.get("feeds", [])
        return [(x.get("name", "feed"), x["url"]) for x in data if x.get("url")]
    except Exception:
        return []


def sources(cc):
    cc = (cc or "WORLD").upper()
    return FEEDS.get(cc, WORLD) + user_feeds()


def main():
    if len(sys.argv) < 2:
        print("usage: web.py location|sources|search|fetch|news [args]")
        return 2
    mode, args = sys.argv[1], sys.argv[2:]
    try:
        if mode == "location":
            location()
        elif mode == "sources":
            cc = args[0] if args else "auto"
            if cc == "auto":
                cc = json.loads(_capture("location"))["country"]
            for name, url in sources(cc):
                print(f"{name}\t{url}")
        elif mode == "search":
            q = " ".join(args).strip()
            if not q:
                print("error: empty query")
                return 2
            url = urllib.parse.urlunsplit(("https", "www.bing.com", "/search", "q=" + urllib.parse.quote(q) + "&format=rss", ""))
            raw, _ = get(url)
            its = items(raw)[:10]
            if not its:
                print("no results")
            for i, (t, l, d, s) in enumerate(its, 1):
                print(f"{i}. {t}\n   {l}\n   {s}")
        elif mode == "fetch":
            url = args[0] if args else ""
            raw, ctype = get(url)
            if "<rss" in raw[:2000] or "<feed" in raw[:2000]:
                for t, l, d, s in items(raw)[:20]:
                    print(f"- {t}\n  {l}\n  {s}")
            else:
                print(to_text(raw))
        elif mode == "news":
            cc = args[0] if args else "auto"
            limit = int(args[1]) if len(args) > 1 else 8
            if cc == "auto":
                cc = json.loads(_capture("location"))["country"]
            print(f"# LOCAL NEWS — {cc} · {sources(cc)[0][0] if sources(cc) else 'world'}")
            for name, url in sources(cc):
                try:
                    raw, _ = get(url, timeout=12)
                except Exception as e:
                    print(f"\n[{name}] unavailable: {e}")
                    continue
                its = items(raw)[:limit]
                print(f"\n[{name}] {url}")
                for t, l, d, s in its:
                    print(f"- {t}" + (f" ({d})" if d else ""))
                    if s:
                        print(f"  {s[:400]}")
                    if l:
                        print(f"  {l}")
        else:
            print("unknown mode: " + mode)
            return 2
    except Exception as e:
        print("error: " + str(e))
        return 1
    return 0


def _capture(mode):
    """tiny internal call without spawning another process"""
    import io
    import contextlib
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        location()
    return buf.getvalue()


if __name__ == "__main__":
    sys.exit(main())
