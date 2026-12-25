"""« Ajoutés dernièrement » : titres récents de la liste M3U de l'utilisateur.

Adresse de la liste : PLAYLIST_URL du fichier .env. Si elle est de type Xtream
(get.php?username=…&password=…), le service demande au même serveur ses catégories et les dates
d'ajout (player_api.php), comme le font les apps de lecture ; sinon il lit la liste M3U et garde
les catégories de type « Ajoutés dernièrement ». Chaque titre est cherché sur TMDB, puis dans le
catalogue de Stremio, pour obtenir son identifiant IMDb. Aurora ne reçoit que des titres : ni l'adresse de la liste, qui
contient les identifiants de l'utilisateur, ni les liens de lecture (voir playlist_addon.py pour
les titres sans fiche IMDb). L'adresse n'est jamais
écrite sur le disque ni dans les journaux.

Vérification sur le NAS : sudo docker exec aurora-trailers python /app/playlist.py
Ce que devient un titre : la même commande suivie de quelques mots du titre.
"""
import codecs
import collections
import difflib
import hashlib
import heapq
import http.client
import json
import os
import re
import sys
import threading
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

import discovery
import playlist_addon

REFRESH = 6 * 3600
RETRY = 30 * 60
FOUND_TTL = 30 * 86400
UNKNOWN_TTL = 3 * 86400            # titre inconnu de TMDB : nouvel essai après 3 jours
CATALOGUE = "https://v3-cinemeta.strem.io/catalog"
MAX_TITLES = 200                   # par type, après regroupement des versions
MAX_CANDIDATES = 400               # titres cherchés : une partie est inconnue de TMDB
MAX_NAMES = 4000                   # noms récents demandés au serveur : beaucoup de versions d'un même titre
MAX_VERSIONS = 6                   # versions d'un même film sans fiche (FHD, 4K…)
OFFERED_TTL = 180 * 86400          # titre sans fiche sorti de la liste : reprise encore possible
MAX_BYTES = 800 * 1024 * 1024
MAX_SECONDS = 15 * 60

ATTR_RE = re.compile(r'([A-Za-z0-9_-]+)="([^"]*)"')
EPISODE_RE = re.compile(r"[\s\-–(\[]*\b(?:S\d{1,2}\s*[EÉ]\d{1,4}|S\d{1,2}$|\d{1,2}x\d{2,3}\b|Saison\s*\d+|Season\s*\d+).*$", re.I)
# Étiquettes de langue ou de qualité ; en majuscules seulement (« En corps » n'est pas « EN »).
TAG = r"(?:FR|VF|VFF|VFQ|VFI|VO|VOST|VOSTFR|MULTI|EN|TRUEFRENCH|FRENCH|4K|UHD|FHD|HD|SD|HDR|HDR10|DV|HEVC|H265|X265|3D|NEW)"
PREFIX_RE = re.compile(rf"^[\s\[(|┃│]*{TAG}(?:[\s/+_\-]+{TAG})*\s*[^\w\s(\[]+\s*")
SUFFIX_RE = re.compile(rf"[\s\-–|┃│]+{TAG}$")
TAG_GROUP_RE = re.compile(rf"[\[(]\s*{TAG}(?:[\s/+_,\-]+{TAG})*\s*[\])]")
YEAR_GROUP_RE = re.compile(r"[\[(]\s*((?:19|20)\d{2})\s*[\])]")
BARE_YEAR_RE = re.compile(r"^(.+?)[\s\-–]+((?:19|20)\d{2})$")


ADULT_GROUP_RE = re.compile(r"\b(adult\w*|x{3,}|porn\w*|eroti\w*|hentai|sex\w*)\b|[+\-]\s*18\b|\b18\s*\+", re.I)
ADULT_NAME_RE = re.compile(r"\b(x{3,}|porn\w*|hentai)\b", re.I)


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


def is_adult_group(name):
    plain = "".join(c for c in unicodedata.normalize("NFKD", name or "") if not unicodedata.combining(c))
    return bool(ADULT_GROUP_RE.search(plain))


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
        title = bare.group(1)
        while SUFFIX_RE.search(title):
            title = SUFFIX_RE.sub("", title)
        if title != bare.group(1):  # « Titre FHD 2026 » : après une étiquette, c'est bien l'année
            return [(title, int(bare.group(2)))]
        return [(text, None), (title, int(bare.group(2)))]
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


def newest_entries(chunks, date_key, limit):
    """Entrées {name, ref, tmdb, year, date}, les plus récentes d'abord, d'un tableau JSON lu par morceaux : la réponse peut
    peser des dizaines de Mo, on ne garde en mémoire que `limit` entrées."""
    decoder, utf8 = json.JSONDecoder(), codecs.getincrementaldecoder("utf-8")("replace")
    newest, buffer, started, order = [], "", False, 0
    for chunk in chunks:
        buffer += utf8.decode(chunk)
        position = 0
        while True:
            while position < len(buffer) and buffer[position] in " \r\n\t,":
                position += 1
            if position >= len(buffer):
                break
            if not started:
                if buffer[position] != "[":
                    return []  # message d'erreur du serveur, pas une liste
                started, position = True, position + 1
                continue
            if buffer[position] == "]":
                break
            try:
                entry, position = decoder.raw_decode(buffer, position)
            except ValueError:
                break  # entrée coupée : la suite est dans le prochain morceau
            order -= 1
            name = entry.get("name") if isinstance(entry, dict) else None
            if isinstance(name, str) and name.strip():
                try:
                    date = int(entry.get(date_key) or 0)
                except (TypeError, ValueError):
                    date = 0
                heapq.heappush(newest, (date, order, {
                    "name": name, "date": date, "ref": entry.get("series_id") or entry.get("stream_id"),
                    "tmdb": entry.get("tmdb") or entry.get("tmdb_id"),
                    "ext": entry.get("container_extension"), "adult": str(entry.get("is_adult") or "0") != "0",
                    "poster": entry.get("cover") or entry.get("stream_icon"), "group": str(entry.get("category_id")),
                    "year": discovery.year_of(str(entry.get("year") or entry.get("releaseDate")
                                                  or entry.get("release_date") or ""))}))
                if len(newest) > limit:
                    heapq.heappop(newest)
        buffer = buffer[position:]
        if len(buffer) > 4 * 1024 * 1024:
            raise ValueError("réponse illisible")
    return [entry for _, _, entry in sorted(newest, key=lambda e: e[:2], reverse=True)]


class RecentAdditions:
    def __init__(self, url, finder, cache_dir, groups=(), opener=None, log=print):
        self.url = (url or "").strip().strip("'\"")
        self.status = "liste pas encore lue"   # pour /health : jamais d'adresse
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

    def _read(self, url, by_line):
        request = urllib.request.Request(url, headers={"User-Agent": "Aurora/1.0"})
        started, size = time.time(), 0
        with self.opener(request, timeout=60) as response:
            for part in response if by_line else iter(lambda: response.read(65536), b""):
                size += len(part)
                if size > MAX_BYTES or time.time() - started > MAX_SECONDS:
                    raise ValueError("liste trop longue")
                yield part

    def _lines(self):
        return self._read(self.url, by_line=True)

    def _api_url(self, action, **extra):
        """Adresse player_api.php du même serveur, ou None si la liste n'est pas de type Xtream."""
        parts = urllib.parse.urlsplit(self.url)
        query = urllib.parse.parse_qs(parts.query)
        if parts.scheme not in ("http", "https") or not query.get("username") or not query.get("password"):
            return None
        wanted = {"username": query["username"][0], "password": query["password"][0], "action": action}
        wanted.update(extra)
        path = parts.path.rsplit("/", 1)[0] + "/player_api.php"
        return urllib.parse.urlunsplit((parts.scheme, parts.netloc, path, urllib.parse.urlencode(wanted), ""))

    def _api_entries(self, kind, limit=MAX_NAMES):
        """(entrées, origine) d'après le serveur Xtream : catégories « ajoutés dernièrement » si elles
        existent, sinon dates d'ajout de tout le catalogue. Lève une erreur si l'API ne répond pas."""
        prefix, listing, date = (("get_series_categories", "get_series", "last_modified") if kind == "series"
                                 else ("get_vod_categories", "get_vod_streams", "added"))
        if not self._api_url(listing):
            return [], ""
        try:
            data = json.loads(b"".join(self._read(self._api_url(prefix), by_line=False)))
        except (OSError, ValueError, http.client.HTTPException):
            data = []
        categories = {str(c["category_id"]): str(c.get("category_name") or "") for c in data
                      if isinstance(c, dict) and c.get("category_id") is not None} if isinstance(data, list) else {}

        def checked(entries):
            """« safe » : catégorie connue, qui n'est pas réservée aux adultes."""
            for entry in entries:
                group = categories.get(entry["group"])
                entry["safe"] = (group is not None and not is_adult_group(group) and not entry["adult"]
                                 and not ADULT_NAME_RE.search(entry["name"]))
            return entries

        groups = [c for c in data if isinstance(c, dict) and c.get("category_id") is not None
                  and is_recent_group(str(c.get("category_name") or ""), self.groups)] if isinstance(data, list) else []
        names = []
        for group in groups[:6]:
            names += newest_entries(self._read(self._api_url(listing, category_id=str(group["category_id"])),
                                               by_line=False), date, limit)
        if names:
            return checked(names), "catégorie " + ", ".join(str(g["category_name"]) for g in groups[:6])
        return checked(newest_entries(self._read(self._api_url(listing), by_line=False), date, limit)), \
            "dates d'ajout du serveur"

    @staticmethod
    def _candidates(kind, entries, limit=MAX_CANDIDATES):
        """Titres à chercher {titles, tmdb, ref, safe, poster, versions}, sans doublon (4K, VOSTFR,
        épisodes…) ; un titre n'est « safe » que si toutes ses versions le sont."""
        out, seen = [], {}
        for entry in entries:
            titles = clean_title(entry["name"], series=kind == "series")
            if not titles:
                continue
            if len(titles) == 1 and titles[0][1] is None and entry.get("year"):
                titles = [(titles[0][0], entry["year"])]
            key = (normalize(titles[0][0]), titles[0][1])
            if key[0] and key not in seen and len(out) < limit:
                seen[key] = {"titles": titles, "tmdb": entry.get("tmdb"), "ref": entry.get("ref"),
                             "poster": entry.get("poster"), "safe": True, "versions": []}
                out.append(seen[key])
            if key not in seen:
                continue
            seen[key]["safe"] = seen[key]["safe"] and entry.get("safe", False)
            ref = str(entry.get("ref") or "")
            if re.fullmatch(r"\d{1,12}", ref) and len(seen[key]["versions"]) < MAX_VERSIONS:
                seen[key]["versions"].append({"ref": ref, "ext": playlist_addon.extension(entry.get("ext")),
                                              "name": " ".join(entry["name"].split())[:200]})
        return out

    def _recent(self):
        """{type: [titres possibles]} : serveur Xtream d'abord, liste M3U pour ce qui manque."""
        out = {"movie": [], "series": []}
        for kind in out:
            try:
                out[kind] = self._candidates(kind, self._api_entries(kind)[0])
            except (OSError, ValueError, http.client.HTTPException) as e:
                self.log(f"liste de lecture : API du serveur sans réponse utilisable ({type(e).__name__})")
        missing = [kind for kind in out if not out[kind]]
        if missing:
            names = {kind: [] for kind in missing}
            try:
                for group, name, kind in parse_entries(self._lines()):
                    if kind in names and len(names[kind]) < MAX_NAMES and is_recent_group(group, self.groups):
                        names[kind].append({"name": name})
            except (OSError, ValueError, http.client.HTTPException):
                if len(missing) == len(out):
                    raise
            for kind in missing:
                out[kind] = self._candidates(kind, names[kind])
        return out

    def _item(self, kind, found, wanted):
        """Titre pour Aurora d'après une fiche TMDB, ou None si elle n'a pas d'identifiant IMDb
        (son numéro TMDB est alors gardé dans `wanted` : il donne au moins le résumé et le logo)."""
        media = "tv" if kind == "series" else "movie"
        imdb = self.finder._imdb_of(media, found["id"])
        if not imdb:
            if f"{media}:{found['id']}" not in self.finder.without_imdb:
                raise OSError("TMDB injoignable")  # pas de réponse, à ne pas prendre pour « aucun identifiant »
            wanted.setdefault("unlinked", found["id"])
            return None
        return {"imdb": imdb, "type": kind,
                "title": found.get("title") or found.get("name") or imdb,
                "year": discovery.year_of(found.get("release_date") or found.get("first_air_date")),
                "poster": discovery.image(found.get("poster_path"), "w342"),
                "background": discovery.image(found.get("backdrop_path"), "w1280")}

    def _by_tmdb(self, kind, tmdb_id, wanted):
        """Titre dont le serveur donne l'identifiant TMDB."""
        if not re.fullmatch(r"[1-9]\d{0,9}", str(tmdb_id or "")):
            return None
        try:
            found = self.finder.loc._get(f"/{'tv' if kind == 'series' else 'movie'}/{tmdb_id}", {"language": "fr-FR"})
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return None
            raise
        return self._item(kind, found, wanted) if isinstance(found, dict) and found.get("id") else None

    def _server_sheet(self, kind, ref):
        """(identifiant TMDB, année) d'après la fiche détaillée du serveur, None si elle ne les donne pas."""
        name, key = ("get_series_info", "series_id") if kind == "series" else ("get_vod_info", "vod_id")
        url = self._api_url(name, **{key: str(ref)}) if ref else None
        if not url:
            return None, None
        try:
            data = json.loads(b"".join(self._read(url, by_line=False)))
        except (OSError, ValueError, http.client.HTTPException):
            return None, None
        info = data.get("info") if isinstance(data, dict) else None
        if not isinstance(info, dict):
            return None, None
        dates = (info.get(k) for k in ("releasedate", "releaseDate", "release_date", "year"))
        return info.get("tmdb_id") or info.get("tmdb"), next((y for y in map(discovery.year_of, map(str, dates)) if y), None)

    def _search(self, kind, wanted):
        """Titre pour Aurora, ou None si TMDB ne le connaît pas ; lève une erreur en cas de panne.
        Identifiant TMDB du serveur, puis recherche du nom, puis fiche détaillée du serveur. Celle-ci
        passe en premier quand le nom n'a pas d'année : c'est elle qui départage les homonymes."""
        item = self._by_tmdb(kind, wanted["tmdb"], wanted)
        if item:
            return item
        titles, sheet, guessed = wanted["titles"], None, False
        if not wanted["tmdb"] and all(year is None for _, year in titles):
            sheet = self._server_sheet(kind, wanted["ref"])
            item = self._by_tmdb(kind, sheet[0], wanted)
            if item:
                return item
            if sheet[1]:
                titles, guessed = [(title, sheet[1]) for title, _ in titles], True
        media = "tv" if kind == "series" else "movie"
        for title, year in titles:
            data = self.finder.loc._get(f"/search/{media}", {"query": title, "language": "fr-FR",
                                                              "include_adult": "false"})
            results = data.get("results") or []
            found = self._pick(results, title, year)
            if not found and guessed:
                # Année de la fiche parfois fausse (date du dernier épisode…) : le nom suffit s'il
                # n'y a pas d'homonyme.
                same = [r for r in results if self._pick([r], title, None)]
                found = same[0] if len(same) == 1 else None
            item = self._item(kind, found, wanted) if found else None
            if item:
                return item
        if not wanted["tmdb"] and sheet is None:
            item = self._by_tmdb(kind, self._server_sheet(kind, wanted["ref"])[0], wanted)
        return item or self._by_catalogue(kind, titles)

    def _by_catalogue(self, kind, titles):
        """Catalogue de Stremio (Cinemeta), pour les titres récents que TMDB ne relie pas encore à
        IMDb : même titre et année à un an près, sans hésitation possible entre deux fiches."""
        for title, year in titles:
            if year is None:
                continue
            url = f"{CATALOGUE}/{kind}/top/search={urllib.parse.quote(title, safe='')}.json"
            try:
                data = json.loads(b"".join(self._read(url, by_line=False)))
            except urllib.error.HTTPError as e:
                if e.code in (400, 404):
                    continue
                raise
            same = []
            for meta in (data.get("metas") if isinstance(data, dict) else None) or []:
                if not isinstance(meta, dict) or not re.fullmatch(r"tt\d{1,10}", str(meta.get("id") or "")):
                    continue
                found = discovery.year_of(str(meta.get("releaseInfo") or ""))
                if found and abs(found - year) <= 1 and normalize(str(meta.get("name") or "")) == normalize(title):
                    same.append((meta, found))
            exact = [m for m in same if m[1] == year] or same
            if len(exact) == 1:
                meta, found = exact[0]
                # Sans affiche : Aurora prend celle du catalogue.
                return {"imdb": meta["id"], "type": kind, "title": str(meta["name"])[:200], "year": found,
                        "poster": None, "background": None}
        return None

    def _resolve(self, kind, wanted):
        """(clé, entrée de la mémoire) ; une panne donne (clé, None) et n'est pas retenue."""
        title, year = wanted["titles"][0]
        key = f"4:{kind}:{title}:{year}"  # « 4 » : règles de recherche, à changer avec elles
        known = (self.data.get("known") or {}).get(key)
        if known and known.get("until", 0) > time.time():
            return key, known
        try:
            item = self._search(kind, wanted)
        except (OSError, ValueError, http.client.HTTPException):  # URLError et HTTPError comprises
            return key, None
        entry = {"item": item, "until": time.time() + (FOUND_TTL if item else UNKNOWN_TTL)}
        if not item and wanted.get("unlinked"):
            entry["tmdb"] = wanted["unlinked"]
        return key, entry

    @staticmethod
    def _pick(results, title, year):
        """Même titre (français ou original) et année à un an près ; à défaut, titre très proche
        si l'année le confirme. Sans année, seul le même titre est accepté."""
        wanted = normalize(title)
        if not wanted:
            return None
        close = []
        for r in results:
            if not isinstance(r, dict) or not r.get("id"):
                continue
            found = discovery.year_of(r.get("release_date") or r.get("first_air_date"))
            if year is not None and (not found or abs(found - year) > 1):
                continue
            names = {normalize(r.get(k)) for k in ("title", "original_title", "name", "original_name")} - {""}
            if wanted in names:
                return r
            likeness = max((difflib.SequenceMatcher(None, wanted, n).ratio() for n in names), default=0)
            if year is not None and likeness >= 0.88:
                close.append((likeness, r))
        return max(close, key=lambda c: c[0])[1] if close else None

    @staticmethod
    def _unlisted(kind, wanted):
        """Titre sans fiche, lisible seulement depuis la liste, ou None (sans numéro, ou catégorie
        réservée aux adultes ou inconnue : aucun catalogue ne permet de le vérifier)."""
        if not wanted.get("safe") or not wanted.get("versions"):
            return None
        title, year = wanted["titles"][-1]
        versions = wanted["versions"] if kind == "movie" else wanted["versions"][:1]
        first = min((v["ref"] for v in versions), key=int)
        poster = wanted.get("poster")
        return f"aurora:{'s' if kind == 'series' else 'm'}{first}", {
            "type": kind, "title": title[:200], "year": year, "versions": versions, "seen": time.time(),
            "poster": poster if isinstance(poster, str) and poster.startswith(("http://", "https://")) else None}

    def offered(self, item):
        """Titre sans fiche proposé par Aurora, ou None."""
        with self.lock:
            same = self.enabled and self.data.get("server") == self._server()
            return (self.data.get("offered") or {}).get(item) if same else None

    def _server(self):
        """Empreinte du fournisseur : ses numéros de vidéo ne valent que chez lui."""
        return hashlib.sha256(urllib.parse.urlsplit(self.url).netloc.encode()).hexdigest()[:16]

    def media_url(self, kind, ref, ext):
        """Adresse d'une vidéo du serveur ; contient les identifiants, ne doit pas quitter le NAS."""
        parts = urllib.parse.urlsplit(self.url)
        query = urllib.parse.parse_qs(parts.query)
        path = "/".join([parts.path.rsplit("/", 1)[0], kind, urllib.parse.quote(query["username"][0], safe=""),
                         urllib.parse.quote(query["password"][0], safe=""), f"{ref}.{ext}"])
        return urllib.parse.urlunsplit((parts.scheme, parts.netloc, path, "", ""))

    def _failed(self, why):
        self.status = why
        self.log(f"ajoutés dernièrement : {why}")
        return False

    def refresh(self):
        """Relit la liste ; en cas d'échec, l'ancienne est gardée. Vrai si tout s'est bien passé."""
        if not self.enabled:
            return False
        try:
            recent = self._recent()
        except urllib.error.HTTPError as e:
            return self._failed(f"liste illisible (erreur HTTP {e.code})")
        except Exception as e:  # noqa: BLE001 (le message peut contenir l'adresse : type seulement)
            return self._failed(f"liste illisible ({type(e).__name__})")
        if not any(recent.values()):
            # Compte expiré, page d'erreur, catégorie renommée… : l'ancienne liste reste.
            return self._failed("aucun titre « ajoutés dernièrement » trouvé dans la liste")
        data, failures = {"known": {}, "server": self._server()}, 0
        data["offered"] = {item: entry for item, entry in (self.data.get("offered") or {}).items()
                           if self.data.get("server") == data["server"]
                           and entry.get("seen", 0) > time.time() - OFFERED_TTL}
        for kind, titles in recent.items():
            with ThreadPoolExecutor(max_workers=4) as pool:
                resolved = list(pool.map(lambda t: self._resolve(kind, t), titles))
            seen, data[kind], unlisted = set(), [], 0
            # Un nom sans année déjà reconnu ailleurs dans la liste est une autre version du même titre.
            same = {normalize(w["titles"][0][0]) for w, (_, e) in zip(titles, resolved) if e and e["item"]}
            for wanted, (key, entry) in zip(titles, resolved):
                if entry is None:
                    failures += 1
                    continue
                data["known"][key] = entry
                item = entry["item"]
                if item and item["imdb"] not in seen and len(data[kind]) < MAX_TITLES:
                    seen.add(item["imdb"])
                    data[kind].append(item)
                extra = None if item else self._unlisted(kind, wanted)
                name = normalize(wanted["titles"][-1][0])
                if extra and len(data[kind]) < MAX_TITLES and name not in seen \
                        and not (wanted["titles"][-1][1] is None and name in same):
                    seen.add(name)
                    unlisted += 1
                    ident, offer = extra
                    offer["tmdb"] = entry.get("tmdb")
                    data["offered"][ident] = offer
                    data[kind].append({"id": ident, "imdb": None, "type": kind, "title": offer["title"],
                                       "year": offer["year"], "background": None,
                                       "poster": f"/playlist/image/{ident}.jpg" if offer["poster"] else None})
            self.log(f"ajoutés dernièrement ({kind}) : {len(data[kind]) - unlisted} reconnus sur {len(titles)}, "
                     f"{unlisted} lus depuis la liste")
        if failures:
            # TMDB en panne : on garde les listes affichées, et ce qui a été trouvé pour la suite.
            self.log(f"ajoutés dernièrement : {failures} recherches sans réponse, nouvel essai plus tard")
            for kind in recent:
                if self.data.get(kind):
                    data[kind] = self.data[kind]
        self.status = (f"{len(data['movie'])} films, {len(data['series'])} séries"
                       + (f" ; {failures} recherches sans réponse" if failures else ""))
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
        out = []
        for kind, label in (("movie", "films"), ("series", "séries")):
            try:
                entries, origin = self._api_entries(kind)
            except urllib.error.HTTPError as e:
                out.append(f"✗ {label} : l'API du serveur répond une erreur HTTP {e.code}")
                continue
            except Exception as e:  # noqa: BLE001 (le message peut contenir l'adresse)
                out.append(f"✗ {label} : API du serveur illisible ({type(e).__name__})")
                continue
            if entries:
                out.append(f"✓ {label} : {origin}")
                for wanted in self._candidates(kind, entries, limit=8):
                    title, year = wanted["titles"][0]
                    out.append(f"    {title} ({year or 'année inconnue'})")
        unknown = [key.split(":", 2)[2].rsplit(":", 1)[0] for key, entry in (self.data.get("known") or {}).items()
                   if not entry.get("item") and key.count(":") >= 3]
        if unknown:
            out.append(f"Sans fiche connue, lus depuis votre liste si leur catégorie le permet ({len(unknown)}) :")
            out += [f"    {name}" for name in unknown[:80]]
        if any(line.startswith("✓") for line in out):
            return "\n".join(out)
        return "\n".join(out + [self._list_report()])

    def explain(self, text):
        """Ce que devient un titre : présence sur le serveur, rang, réponse de TMDB."""
        words = normalize(text).split()
        out = []
        for kind, label in (("movie", "film"), ("series", "série")):
            try:
                entries, _ = self._api_entries(kind, limit=1_000_000)
            except Exception as e:  # noqa: BLE001 (le message peut contenir l'adresse)
                out.append(f"✗ {label}s : API du serveur illisible ({type(e).__name__})")
                continue
            found = [e for e in entries if all(w in normalize(e["name"]) for w in words)]
            keys = [(normalize(c["titles"][0][0]), c["titles"][0][1])
                    for c in self._candidates(kind, entries, limit=MAX_CANDIDATES)]
            for entry, wanted in [(e, c) for e in found[:200] for c in self._candidates(kind, [e])][:12]:
                title, year = wanted["titles"][0]
                key = (normalize(title), year)
                rank = f"ajout n° {keys.index(key) + 1}" if key in keys else f"au-delà des {MAX_CANDIDATES} derniers ajouts"
                day = time.strftime("%d/%m/%Y", time.localtime(entry["date"])) if entry["date"] else "date inconnue"
                try:
                    self.finder.without_imdb.clear()
                    item = self._search(kind, wanted)
                    answer = (f"{item['title']} ({item['imdb']})" if item
                              else "connu de TMDB, mais encore sans identifiant IMDb" if self.finder.without_imdb
                              else "inconnu de TMDB et du catalogue de Stremio")
                    if not item:
                        answer += (" : lu depuis votre liste" if self._unlisted(kind, wanted) else
                                   " : non affiché (catégorie pour adultes, ou illisible)")
                except (OSError, ValueError, http.client.HTTPException) as e:
                    answer = f"TMDB n'a pas répondu ({type(e).__name__})"
                out.append(f"{label} : {entry['name']} — {day}, {rank}\n    → {answer}")
        return "\n".join(out) or "Aucun film ni série de ce nom sur le serveur."

    def _list_report(self):
        """Même résumé pour une simple liste M3U."""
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
    _recent = RecentAdditions(os.environ.get("PLAYLIST_URL", ""), discovery.Discovery(_loc, None),
                              os.environ.get("CACHE_DIR", "/cache"),
                              groups=split_groups(os.environ.get("PLAYLIST_GROUPS")))
    print(_recent.explain(" ".join(sys.argv[1:])) if len(sys.argv) > 1 else _recent.report())
