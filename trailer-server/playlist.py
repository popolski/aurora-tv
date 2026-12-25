"""« Ajoutés dernièrement » : titres récents de la liste M3U de l'utilisateur.

Le service lit la liste (adresse PLAYLIST_URL du fichier .env), garde seulement les
catégories de type « Ajoutés dernièrement », et cherche chaque titre sur TMDB pour obtenir
son identifiant IMDb. Aurora ne reçoit que des titres : ni l'adresse de la liste, qui
contient les identifiants de l'utilisateur, ni les liens de lecture. L'adresse n'est jamais
écrite sur le disque ni dans les journaux.

Vérification sur le NAS : sudo docker exec aurora-trailers python /app/playlist.py
"""
import collections
import json
import os
import re
import threading
import time
import unicodedata
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor

import discovery

REFRESH = 6 * 3600
RETRY = 30 * 60
FOUND_TTL = 30 * 86400
UNKNOWN_TTL = 3 * 86400            # titre inconnu de TMDB : nouvel essai après 3 jours
MAX_TITLES = 60                    # par type, après regroupement des versions
MAX_BYTES = 800 * 1024 * 1024
MAX_SECONDS = 15 * 60

ATTR_RE = re.compile(r'([A-Za-z0-9_-]+)="([^"]*)"')
EPISODE_RE = re.compile(r"[\s\-–(\[]*\b(?:S\d{1,2}\s*[EÉ]\d{1,4}|S\d{1,2}$|\d{1,2}x\d{2,3}\b|Saison\s*\d+|Season\s*\d+).*$", re.I)
# Étiquettes de langue ou de qualité ; en majuscules seulement (« En corps » n'est pas « EN »).
TAG = r"(?:FR|VF|VFF|VFQ|VFI|VO|VOST|VOSTFR|MULTI|EN|TRUEFRENCH|FRENCH|4K|UHD|FHD|HD|SD|HDR|HDR10|DV|HEVC|H265|X265|3D|NEW)"
PREFIX_RE = re.compile(rf"^[\s\[(|┃│]*{TAG}(?:[\s/+_\-]+{TAG})*\s*[\])|┃│:\-–]+\s*")
SUFFIX_RE = re.compile(rf"[\s\-–|┃│]+{TAG}$")
TAG_GROUP_RE = re.compile(rf"[\[(]\s*{TAG}(?:[\s/+_,\-]+{TAG})*\s*[\])]")
YEAR_GROUP_RE = re.compile(r"[\[(]\s*((?:19|20)\d{2})\s*[\])]")
BARE_YEAR_RE = re.compile(r"^(.+?)[\s\-–]+((?:19|20)\d{2})$")


def normalize(text):
    text = unicodedata.normalize("NFKD", text or "")
    text = "".join(c for c in text if not unicodedata.combining(c)).lower()
    return " ".join(re.sub(r"[^0-9a-z]+", " ", text).split())


def is_recent_group(name, wanted=()):
    """Catégorie des ajouts récents : noms choisis (PLAYLIST_GROUPS), sinon noms courants."""
    n = normalize(name)
    if wanted:
        return n in {normalize(w) for w in wanted}
    return bool(re.search(r"\bajout\w*\b.*\b(dernier\w*|recent\w*)|\b(dernier\w*|recent\w*|nouveaux)\b.*\bajout|recently added|last added", n))


def clean_title(raw, series=False):
    """Titres possibles, du plus sûr au moins sûr : [(titre, année ou None)]."""
    text = raw.strip()
    while PREFIX_RE.match(text):
        text = PREFIX_RE.sub("", text, count=1)
    if series:
        text = EPISODE_RE.sub("", text)
    year = None
    found = YEAR_GROUP_RE.search(text)
    if found:
        year = int(found.group(1))
        text = text[:found.start()] + " " + text[found.end():]
    text = TAG_GROUP_RE.sub(" ", text)
    text = " ".join(text.split()).strip(" -–|┃│")
    while SUFFIX_RE.search(text):
        text = SUFFIX_RE.sub("", text)
    if not text:
        return []
    bare = BARE_YEAR_RE.match(text)
    if year is None and bare:  # « Wonder Woman 1984 » ou « Titre 2024 » : TMDB tranchera
        return [(text, None), (bare.group(1), int(bare.group(2)))]
    return [(text, year)]


def parse_entries(lines):
    """(catégorie, nom, type) de chaque entrée ; type : movie, series ou None (chaîne)."""
    name = group = None
    for raw in lines:
        line = raw.decode("utf-8", "replace").strip() if isinstance(raw, bytes) else raw.strip()
        if line.startswith("#EXTINF"):
            attrs = dict(ATTR_RE.findall(line))
            tail = line[line.rfind('"') + 1:]
            name = (tail.split(",", 1)[1].strip() if "," in tail else "") or attrs.get("tvg-name", "")
            group = attrs.get("group-title", "")
        elif line.startswith("#EXTGRP:"):
            group = group or line[8:].strip()
        elif line and not line.startswith("#") and name is not None:
            path = line.split("?", 1)[0].lower()
            if "/series/" in path or EPISODE_RE.search(name):
                kind = "series"
            elif "/movie/" in path or path.endswith((".mkv", ".mp4", ".avi", ".m4v")):
                kind = "movie"
            else:
                kind = None
            yield group or "", name, kind
            name = group = None


class RecentAdditions:
    def __init__(self, url, finder, cache_dir, groups=(), opener=None, log=print):
        self.url = (url or "").strip()
        self.finder = finder
        self.groups = [g for g in groups if g.strip()]
        self.path = os.path.join(cache_dir, "playlist.json") if cache_dir else None
        self.opener = opener or urllib.request.urlopen
        self.log = log
        self.lock = threading.Lock()
        self.data = self._load()

    @property
    def enabled(self):
        return bool(self.url) and self.finder.enabled

    def _load(self):
        try:
            with open(self.path, encoding="utf-8") as f:
                data = json.load(f)
            return data if isinstance(data, dict) else {}
        except (OSError, ValueError, TypeError):
            return {}

    def items(self, kind):
        with self.lock:
            return list(self.data.get(kind) or []) if self.enabled else []

    def _lines(self):
        request = urllib.request.Request(self.url, headers={"User-Agent": "Aurora/1.0"})
        started, size = time.time(), 0
        with self.opener(request, timeout=60) as response:
            for line in response:
                size += len(line)
                if size > MAX_BYTES or time.time() - started > MAX_SECONDS:
                    raise ValueError("liste trop longue")
                yield line

    def _recent(self):
        """{type: [titres possibles]} des catégories récentes, dans l'ordre de la liste."""
        out, seen = {"movie": [], "series": []}, set()
        for group, name, kind in parse_entries(self._lines()):
            if kind is None or len(out[kind]) >= MAX_TITLES or not is_recent_group(group, self.groups):
                continue
            titles = clean_title(name, series=kind == "series")
            key = (kind, normalize(titles[0][0]) if titles else "")
            if titles and key not in seen:
                seen.add(key)
                out[kind].append(titles)
        return out

    def _search(self, kind, titles):
        """Fiche TMDB d'un titre, ou None si TMDB ne le connaît pas ; lève une erreur en cas de panne."""
        media = "tv" if kind == "series" else "movie"
        for title, year in titles:
            data = self.finder.loc._get(f"/search/{media}", {"query": title, "language": "fr-FR",
                                                              "include_adult": "false"})
            found = self._pick(data.get("results") or [], title, year)
            if not found:
                continue
            imdb = self.finder._imdb_of(media, found["id"])
            if imdb:
                return {"imdb": imdb, "type": kind,
                        "title": found.get("title") or found.get("name") or title,
                        "year": discovery.year_of(found.get("release_date") or found.get("first_air_date")),
                        "poster": discovery.image(found.get("poster_path"), "w342"),
                        "background": discovery.image(found.get("backdrop_path"), "w1280")}
            if f"{media}:{found['id']}" not in self.finder.imdb:
                raise OSError("TMDB injoignable")  # pas de réponse, à ne pas prendre pour « aucun identifiant »
        return None

    def _resolve(self, kind, titles):
        """(clé, entrée de la mémoire) ; une panne donne (clé, None) et n'est pas retenue."""
        key = f"{kind}:{titles[0][0]}:{titles[0][1]}"
        known = (self.data.get("known") or {}).get(key)
        if known and known.get("until", 0) > time.time():
            return key, known
        try:
            item = self._search(kind, titles)
        except (OSError, ValueError):  # URLError et HTTPError comprises
            return key, None
        return key, {"item": item, "until": time.time() + (FOUND_TTL if item else UNKNOWN_TTL)}

    @staticmethod
    def _pick(results, title, year):
        """Même titre (français ou original) et année proche ; jamais un simple « presque »."""
        wanted = normalize(title)
        same = [r for r in results if isinstance(r, dict) and r.get("id") and wanted
                and wanted in {normalize(r.get(k)) for k in ("title", "original_title", "name", "original_name")}]
        if year is None:
            return same[0] if same else None
        for r in same:
            found = discovery.year_of(r.get("release_date") or r.get("first_air_date"))
            if found and abs(found - year) <= 1:
                return r
        return None

    def refresh(self):
        """Relit la liste ; en cas d'échec, l'ancienne est gardée. Vrai si tout s'est bien passé."""
        if not self.enabled:
            return False
        try:
            recent = self._recent()
        except urllib.error.HTTPError as e:
            self.log(f"liste de lecture : erreur HTTP {e.code}")
            return False
        except Exception as e:  # noqa: BLE001 (le message peut contenir l'adresse : type seulement)
            self.log(f"liste de lecture : illisible ({type(e).__name__})")
            return False
        if not any(recent.values()):
            # Compte expiré, page d'erreur, catégorie renommée… : l'ancienne liste reste.
            self.log("liste de lecture : aucun titre « ajoutés dernièrement » trouvé")
            return False
        data, failures = {"known": {}}, 0
        for kind, titles in recent.items():
            with ThreadPoolExecutor(max_workers=4) as pool:
                resolved = list(pool.map(lambda t: self._resolve(kind, t), titles))
            seen, data[kind] = set(), []
            for key, entry in resolved:
                if entry is None:
                    failures += 1
                    continue
                data["known"][key] = entry
                item = entry["item"]
                if item and item["imdb"] not in seen:
                    seen.add(item["imdb"])
                    data[kind].append(item)
            self.log(f"ajoutés dernièrement ({kind}) : {len(data[kind])} reconnus sur {len(titles)}")
        if failures:
            # TMDB en panne : on garde les listes affichées, et ce qui a été trouvé pour la suite.
            self.log(f"ajoutés dernièrement : TMDB n'a pas répondu pour {failures} titres, nouvel essai plus tard")
            for kind in recent:
                if self.data.get(kind):
                    data[kind] = self.data[kind]
        with self.lock:
            self.data = data
            if self.path:
                try:
                    with open(self.path + ".tmp", "w", encoding="utf-8") as f:
                        json.dump(data, f)
                    os.replace(self.path + ".tmp", self.path)
                except OSError:
                    pass
        return not failures

    def run_forever(self):
        while True:
            time.sleep(REFRESH if self.refresh() else RETRY)

    def report(self):
        """Résumé lisible pour vérifier la configuration : catégories et noms, jamais d'adresse."""
        if not self.url:
            return "PLAYLIST_URL est absente du fichier .env."
        counts, samples = collections.Counter(), collections.defaultdict(list)
        try:
            for group, name, kind in parse_entries(self._lines()):
                counts[(group, kind)] += 1
                if len(samples[(group, kind)]) < 3:
                    samples[(group, kind)].append(name)
        except urllib.error.HTTPError as e:
            return f"La liste répond une erreur HTTP {e.code}."
        except Exception as e:  # noqa: BLE001
            return f"Liste illisible ({type(e).__name__})."
        label = {"movie": "films", "series": "séries", None: "chaînes"}
        out = [f"{sum(counts.values())} entrées, {len({g for g, _ in counts})} catégories."]
        recent = [k for k in counts if k[1] and is_recent_group(k[0], self.groups)]
        for key in recent:
            out.append(f"✓ {key[0]} [{label[key[1]]}] : {counts[key]}")
            for name in samples[key]:
                titles = clean_title(name, series=key[1] == "series")
                out.append(f"    {name}  →  {titles[0] if titles else '?'}")
        if not recent:
            out.append("✗ aucune catégorie « Ajoutés dernièrement » reconnue. Catégories de films et de séries :")
            out += [f"    {g} [{label[k]}] : {n}" for (g, k), n in counts.items() if k][:60]
        return "\n".join(out)


def split_groups(value):
    return [g.strip() for g in (value or "").split(";") if g.strip()]


if __name__ == "__main__":
    import localize
    _loc = localize.TrailerLocalizer(os.environ.get("TMDB_API_KEY", ""), None)
    print(RecentAdditions(os.environ.get("PLAYLIST_URL", ""), discovery.Discovery(_loc, None), None,
                          groups=split_groups(os.environ.get("PLAYLIST_GROUPS"))).report())
