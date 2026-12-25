"""Découverte via TMDB (clé TMDB_API_KEY du NAS) : recommandations, collections, sorties vidéo.

- recommandations : titres proches d'une fiche (« Parce que vous avez regardé… ») ;
- collection : saga d'un film selon TMDB, en complément de Wikidata ;
- distribution : réalisation et acteurs d'une fiche, avec leur photo ;
- fiche : résumé, logo et image de fond, pour les titres que les addons décrivent mal ;
- disponibles : films sortis récemment en vidéo (numérique ou physique) dans un pays.

Aurora n'ouvre que des fiches à identifiant IMDb (Cinemeta) : chaque titre TMDB est
converti par /external_ids (correspondance gardée sans limite de durée). Réponses
gardées 3 jours. Sans clé, rien n'est appelé.
"""
import datetime
import json
import os
import threading
import time
import urllib.error
from concurrent.futures import ThreadPoolExecutor

import localize

IMAGE_BASE = "https://image.tmdb.org/t/p/"
RESULT_TTL = 3 * 86400
AVAILABLE_TTL = 6 * 3600
ALLOWED_DAYS = (30, 60, 90)
ERROR_TTL = 15 * 60


def image(path, size):
    if not isinstance(path, str) or not path.startswith("/") or ".." in path or len(path) > 200:
        return None
    return f"{IMAGE_BASE}{size}{path}"


def year_of(value):
    if isinstance(value, str) and len(value) >= 4 and value[:4].isdigit():
        return int(value[:4])
    return None


class Discovery:
    def __init__(self, localizer, cache_dir, log=print):
        self.loc = localizer
        self.log = log
        self.path = os.path.join(cache_dir, "discovery.json") if cache_dir else None
        self.lock = threading.Lock()
        self.results = {}
        self.imdb = {}   # « movie:603 » → « tt0133093 »
        # Fiches sans identifiant IMDb, à redemander : il arrive souvent quelques jours après la sortie.
        self.without_imdb = {}
        self._load()

    @property
    def enabled(self):
        return self.loc.enabled

    def _load(self):
        if not self.path:
            return
        try:
            with open(self.path, encoding="utf-8") as f:
                data = json.load(f)
            self.results = data.get("results", {}) if isinstance(data, dict) else {}
            self.imdb = data.get("imdb", {}) if isinstance(data, dict) else {}
        except (OSError, ValueError):
            pass

    def _save(self):
        if not self.path:
            return
        with self.lock:
            if len(self.results) > 2000:
                for k in sorted(self.results, key=lambda k: self.results[k].get("until", 0))[:500]:
                    del self.results[k]
            # Écriture sous le verrou : une autre requête ne doit ni modifier le cache
            # pendant sa conversion, ni écrire le même fichier temporaire.
            tmp = self.path + ".tmp"
            try:
                with open(tmp, "w", encoding="utf-8") as f:
                    json.dump({"results": self.results, "imdb": self.imdb}, f)
                os.replace(tmp, self.path)
            except OSError:
                pass

    def _cached(self, key, compute, ttl_ok=RESULT_TTL):
        now = time.time()
        with self.lock:
            entry = self.results.get(key)
        if entry and entry.get("until", 0) > now:
            return entry.get("value")
        try:
            value, ttl = compute(), ttl_ok
        except urllib.error.HTTPError as e:
            self.log(f"TMDB ({key}) : erreur HTTP {e.code}")
            value, ttl = None, ERROR_TTL
        except (urllib.error.URLError, OSError, ValueError) as e:
            self.log(f"TMDB ({key}) : injoignable ({type(e).__name__})")
            value, ttl = None, ERROR_TTL
        with self.lock:
            self.results[key] = {"value": value, "until": now + ttl}
        self._save()
        return value

    def _imdb_of(self, media, tmdb_id):
        key = f"{media}:{tmdb_id}"
        with self.lock:
            if self.imdb.get(key):
                return self.imdb[key]
            if self.without_imdb.get(key, 0) > time.time():
                return None
        try:
            data = self.loc._get(f"/{media}/{int(tmdb_id)}/external_ids", {})
        except (urllib.error.URLError, OSError, ValueError, TypeError):
            return None
        imdb = data.get("imdb_id") if isinstance(data, dict) else None
        imdb = imdb if isinstance(imdb, str) and localize.IMDB_RE.match(imdb) else ""
        with self.lock:
            if imdb:
                self.imdb[key] = imdb
            else:
                self.without_imdb[key] = time.time() + RESULT_TTL
        return imdb or None

    def _with_imdb(self, media_items):
        """[(media, résultat TMDB)] → [(identifiant IMDb, media, résultat)], ordre conservé."""
        with ThreadPoolExecutor(max_workers=6) as pool:
            ids = list(pool.map(lambda mr: self._imdb_of(mr[0], mr[1].get("id")), media_items))
        return [(imdb, media, r) for imdb, (media, r) in zip(ids, media_items) if imdb]

    def recommendations(self, item_id, kind, limit=15):
        if not self.enabled or not localize.ITEM_RE.match(item_id or ""):
            return None

        def compute():
            target = self.loc._tmdb_target(item_id, kind)
            if not target:
                return []
            media, tmdb_id = target
            data = self.loc._get(f"/{media}/{tmdb_id}/recommendations", {"language": "fr-FR", "page": 1})
            results = [r for r in (data.get("results") or []) if isinstance(r, dict) and r.get("id")][:limit + 5]
            pairs = [(r.get("media_type") if r.get("media_type") in ("movie", "tv") else media, r) for r in results]
            items = []
            for imdb, m, r in self._with_imdb(pairs)[:limit]:
                items.append({
                    "imdb": imdb,
                    "type": "series" if m == "tv" else "movie",
                    "title": r.get("title") or r.get("name") or imdb,
                    "year": year_of(r.get("release_date") or r.get("first_air_date")),
                    "poster": image(r.get("poster_path"), "w342"),
                    "background": image(r.get("backdrop_path"), "w1280"),
                })
            return items

        return self._cached(f"reco:{kind}:{item_id}", compute)

    def credits(self, item_id, kind, limit=15):
        """Réalisation (ou création d'une série) puis distribution, avec photos."""
        if not self.enabled or not localize.ITEM_RE.match(item_id or ""):
            return None

        def person(raw, role, character=None):
            return {"name": raw["name"], "role": role, "character": character or None,
                    "photo": image(raw.get("profile_path"), "w185")}

        def named(items):
            return [p for p in (items or []) if isinstance(p, dict) and p.get("name")]

        def compute():
            target = self.loc._tmdb_target(item_id, kind)
            if not target:
                return []
            media, tmdb_id = target
            if media == "tv":
                details = self.loc._get(f"/tv/{tmdb_id}", {"language": "fr-FR"})
                directors = named(details.get("created_by"))
                data = self.loc._get(f"/tv/{tmdb_id}/aggregate_credits", {"language": "fr-FR"})
            else:
                data = self.loc._get(f"/movie/{tmdb_id}/credits", {"language": "fr-FR"})
                directors = [p for p in named(data.get("crew")) if p.get("job") == "Director"]
            cast = sorted(named(data.get("cast")), key=lambda p: p.get("order") if isinstance(p.get("order"), int) else 999)

            def character(p):
                roles = p.get("roles")
                return p.get("character") or (roles[0].get("character") if isinstance(roles, list) and roles else None)

            return ([person(p, "director") for p in directors[:3]]
                    + [person(p, "cast", character(p)) for p in cast[:limit]])

        return self._cached(f"credits:{kind}:{item_id}", compute)

    def sheet(self, item_id, kind):
        """{description, logo, background} d'une fiche, en français puis en anglais ; valeurs None si
        TMDB ne les a pas. None si TMDB ne répond pas."""
        if not self.enabled or not localize.ITEM_RE.match(item_id or ""):
            return None

        def rank(entry, languages):
            language = entry.get("iso_639_1") or ""
            return languages.index(language) if language in languages else None

        def first(entries, languages, value):
            """Première valeur utilisable, dans l'ordre des langues puis dans celui de TMDB."""
            entries = [e for e in entries if isinstance(e, dict)] if isinstance(entries, list) else []
            ranked = sorted((e for e in entries if rank(e, languages) is not None), key=lambda e: rank(e, languages))
            return next((v for v in map(value, ranked) if v), None)

        def listing(details, key, inner):
            box = details.get(key)
            return box.get(inner) if isinstance(box, dict) else None

        def overview(translation):
            data = translation.get("data")
            text = data.get("overview") if isinstance(data, dict) else None
            return text.strip() if isinstance(text, str) else None

        def logo(entry):
            path = entry.get("file_path")
            # Les logos SVG ne s'affichent pas sur l'Apple TV.
            return image(path, "original") if isinstance(path, str) and path.lower().endswith(".png") else None

        def compute():
            target = self.loc._tmdb_target(item_id, kind)
            if not target:
                return {"description": None, "logo": None, "background": None}
            media, tmdb_id = target
            details = self.loc._get(f"/{media}/{tmdb_id}", {
                "language": "fr-FR", "append_to_response": "images,translations", "include_image_language": "fr,en,null"})
            text = details.get("overview")
            text = text.strip() if isinstance(text, str) else ""
            return {"description": text or first(listing(details, "translations", "translations"), ["fr", "en"], overview),
                    "logo": first(listing(details, "images", "logos"), ["fr", "en", ""], logo),
                    "background": image(details.get("backdrop_path"), "w1280")}

        return self._cached(f"sheet:{kind}:{item_id}", compute)

    def collection(self, item_id):
        if not self.enabled or not localize.ITEM_RE.match(item_id or ""):
            return None

        def compute():
            target = self.loc._tmdb_target(item_id, "movie")
            if not target or target[0] != "movie":
                return None
            details = self.loc._get(f"/movie/{target[1]}", {"language": "fr-FR"})
            ref = details.get("belongs_to_collection") if isinstance(details, dict) else None
            if not isinstance(ref, dict) or not ref.get("id"):
                return None
            data = self.loc._get(f"/collection/{int(ref['id'])}", {"language": "fr-FR"})
            parts = [p for p in (data.get("parts") or []) if isinstance(p, dict) and p.get("id")]
            # Ordre de sortie ; les titres sans date (annoncés) à la fin.
            parts.sort(key=lambda p: (p.get("release_date") or "9999", p.get("title") or ""))
            out = [{"imdb": imdb, "title": p.get("title") or imdb, "year": year_of(p.get("release_date")),
                    "poster": image(p.get("poster_path"), "w342")}
                   for imdb, _, p in self._with_imdb([("movie", p) for p in parts])]
            if len(out) < 2:
                return None
            return {"name": data.get("name") or ref.get("name") or "Saga", "parts": out}

        return self._cached(f"collection:{item_id}", compute)

    def available(self, region="FR", days=60, today=None, pages=2):
        """Films sortis en vidéo (numérique : type 4, physique : type 5) dans `region` depuis
        `days` jours, du plus populaire au moins populaire."""
        if not self.enabled:
            return None
        region = region.upper() if isinstance(region, str) and len(region) == 2 and region.isalpha() else "FR"
        days = days if days in ALLOWED_DAYS else 60
        today = today or datetime.date.today()
        start = today - datetime.timedelta(days=days)

        def compute():
            results = []
            for page in range(1, pages + 1):
                data = self.loc._get("/discover/movie", {
                    "language": "fr-FR", "region": region, "with_release_type": "4|5",
                    "release_date.gte": start.isoformat(), "release_date.lte": today.isoformat(),
                    "sort_by": "popularity.desc", "include_adult": "false", "vote_count.gte": 5, "page": page,
                })
                results += [r for r in (data.get("results") or []) if isinstance(r, dict) and r.get("id")]
                if page >= int(data.get("total_pages") or 1):
                    break
            seen, items = set(), []
            for imdb, _, r in self._with_imdb([("movie", r) for r in results]):
                if imdb in seen:
                    continue
                seen.add(imdb)
                items.append({
                    "imdb": imdb, "type": "movie", "title": r.get("title") or imdb,
                    "year": year_of(r.get("release_date")),
                    "poster": image(r.get("poster_path"), "w342"),
                    "background": image(r.get("backdrop_path"), "w1280"),
                })
            return items

        return self._cached(f"available:{region}:{days}:{today.isoformat()}", compute, ttl_ok=AVAILABLE_TTL)
