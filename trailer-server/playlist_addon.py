"""Titres de la liste sans fiche IMDb : fiche, sources et vidéo, présentées comme un addon Stremio.

Les addons cherchent par identifiant IMDb : un spectacle ou une émission qui n'en a pas ne peut
venir que de l'abonnement de l'utilisateur. Seuls ces titres sont servis ici, jamais le reste du
catalogue. L'adresse du serveur contient les identifiants de l'abonnement : elle ne sort pas du
NAS, qui relaie lui-même la vidéo et l'affiche."""
import collections
import http.client
import ipaddress
import json
import re
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

import discovery

ITEM_PATTERN = r"aurora:[ms]\d{1,12}"
ITEM_RE = re.compile(rf"^{ITEM_PATTERN}$")
EPISODE_RE = re.compile(r"^(aurora:s\d{1,12}):(\d{1,4}):(\d{1,5})$")
VIDEO_TYPES = {"mkv": "video/x-matroska", "mp4": "video/mp4", "m4v": "video/mp4", "avi": "video/x-msvideo",
               "mov": "video/quicktime", "ts": "video/mp2t", "webm": "video/webm"}
RANGE_RE = re.compile(r"^bytes=(\d+-\d*|-\d+)$")
CONTENT_RANGE_RE = re.compile(r"^bytes (\d+)-(\d+)/(\d+)$")
INFO_TTL = 3600
MAX_INFOS = 40
MAX_IMAGE = 5 * 1024 * 1024
CHUNK = 256 * 1024
RETRIES = 5            # reprises de suite sans rien recevoir
AGENT = {"User-Agent": "Aurora/1.0"}


class Refused(Exception):
    """Le serveur de la liste ne donne pas la vidéo ; message sans adresse."""

    def __init__(self, status, message):
        super().__init__(message)
        self.status = status


def text(value, limit=4000):
    return " ".join(str(value).split())[:limit] if isinstance(value, (str, int, float)) else ""


def names(value):
    return [n for n in (text(part, 80) for part in re.split(r"[,/|]", text(value))) if n][:12]


def secure_image(value):
    """Adresse d'image utilisable telle quelle par l'app : HTTPS seulement."""
    if isinstance(value, list):
        value = value[0] if value else None
    value = text(value, 1000)
    if value.startswith("http://image.tmdb.org/"):
        value = "https://" + value[7:]
    return value if value.startswith("https://") else None


def minutes(info):
    try:
        found = int(float(info.get("duration_secs") or 0)) // 60
    except (TypeError, ValueError):
        found = 0
    return f"{found} min" if found > 0 else None


def definition(name):
    """« FHD » et consorts, dans les mots qu'Aurora reconnaît."""
    for pattern, label in ((r"4K|UHD|2160p", "2160p"), (r"FHD|1080p", "1080p"), (r"HD|720p", "720p")):
        if re.search(rf"\b(?:{pattern})\b", name, re.I):
            return " " + label
    return ""


def extension(value):
    value = text(value, 8).lower()
    return value if value in VIDEO_TYPES else "mp4"


class PlaylistAddon:
    def __init__(self, recent):
        self.recent = recent
        self.lock = threading.Lock()
        self.infos = collections.OrderedDict()

    def _info(self, item):
        """Fiche détaillée du serveur, gardée une heure ; l'ancienne sert encore en cas de panne."""
        with self.lock:
            known = self.infos.get(item)
        if known and time.time() - known[0] < INFO_TTL:
            return known[1]
        action, key = ("get_series_info", "series_id") if item.startswith("aurora:s") else ("get_vod_info", "vod_id")
        try:
            url = self.recent._api_url(action, **{key: item[8:]})
            data = json.loads(b"".join(self.recent._read(url, by_line=False)))
            if not isinstance(data, dict):
                raise ValueError("réponse inattendue")
        except Exception:  # noqa: BLE001 (le message peut contenir l'adresse)
            return known[1] if known else None
        with self.lock:
            self.infos[item] = (time.time(), data)
            while len(self.infos) > MAX_INFOS:
                self.infos.popitem(last=False)
        return data

    def _episodes(self, item):
        """[(saison, numéro, entrée du serveur)], sans doublon."""
        data = self._info(item)
        if data is None:
            return None
        seasons = data.get("episodes")
        groups = seasons.items() if isinstance(seasons, dict) else enumerate(seasons or [], 1) \
            if isinstance(seasons, list) else []
        out, seen = [], set()
        for season, episodes in groups:
            for entry in episodes if isinstance(episodes, list) else []:
                if not isinstance(entry, dict) or not re.fullmatch(r"\d{1,12}", str(entry.get("id") or "")):
                    continue
                try:
                    place = (int(entry.get("season") or season), int(entry.get("episode_num")))
                except (TypeError, ValueError):
                    continue
                if place not in seen and 0 <= place[0] < 10000 and 0 <= place[1] < 100000:
                    seen.add(place)
                    out.append((*place, entry))
        return sorted(out, key=lambda e: e[:2])

    def meta(self, item, base):
        """Fiche au format Stremio, ou None si ce titre n'est pas servi ici."""
        offered = self.recent.offered(item)
        if not offered:
            return None
        data = self._info(item) or {}
        info = data.get("info") if isinstance(data.get("info"), dict) else {}
        released = text(info.get("releasedate") or info.get("releaseDate"), 10)
        year = offered.get("year") or discovery.year_of(released)
        out = {"id": item, "type": offered["type"], "name": offered["title"],
               "description": text(info.get("plot") or info.get("description")),
               "genres": names(info.get("genre")), "cast": names(info.get("cast") or info.get("actors")),
               "director": names(info.get("director")), "runtime": minutes(info),
               "releaseInfo": str(year) if year else None, "background": secure_image(info.get("backdrop_path")),
               "poster": f"{base}/playlist/image/{item}.jpg" if offered.get("poster") else None}
        out.update(self._presentation(offered, info, out))
        if offered["type"] == "series":
            out["videos"] = [self._video(item, *episode) for episode in self._episodes(item) or []]
        return {k: v for k, v in out.items() if v not in (None, "", [])}

    def _presentation(self, offered, info, known):
        """Ce que TMDB ajoute à la fiche du fournisseur : logo, et résumé ou image s'ils manquent."""
        tmdb = str(offered.get("tmdb") or info.get("tmdb_id") or info.get("tmdb") or "")
        if not re.fullmatch(r"[1-9]\d{0,9}", tmdb):
            return {}
        found = self.recent.finder.sheet(f"tmdb:{tmdb}", offered["type"]) or {}
        return {key: value for key, value in found.items() if value and not known.get(key)}

    @staticmethod
    def _video(item, season, number, entry):
        info = entry.get("info") if isinstance(entry.get("info"), dict) else {}
        out = {"id": f"{item}:{season}:{number}", "season": season, "episode": number,
               "title": text(entry.get("title"), 200) or f"Épisode {number}",
               "overview": text(info.get("plot")), "thumbnail": secure_image(info.get("movie_image"))}
        return {k: v for k, v in out.items() if v not in (None, "")}

    def streams(self, video, base):
        """Sources au format Stremio, ou None si ce titre n'est pas servi ici."""
        episode = EPISODE_RE.match(video)
        item = episode.group(1) if episode else video
        offered = self.recent.offered(item)
        if not offered or (offered["type"] == "series") != bool(episode):
            return None
        if episode:
            place = (int(episode.group(2)), int(episode.group(3)))
            found = [(e["id"], extension(e.get("container_extension")), text(e.get("title"), 200))
                     for s, n, e in self._episodes(item) or [] if (s, n) == place]
            if not found:
                return None
            # La qualité figure dans le nom de la série, rarement dans celui de l'épisode.
            label = (offered["versions"] or [{}])[0].get("name") or offered["title"]
            found = [(ref, ext, f"{label}\n{title}".strip()) for ref, ext, title in found]
        else:
            found = [(v["ref"], v["ext"], v["name"]) for v in offered["versions"]]
        return [{"name": "Playlist" + definition(name), "description": name,
                 "url": f"{base}/playlist/play/{item}/{ref}.{ext}",
                 "behaviorHints": {"notWebReady": True, "bingeGroup": f"aurora-playlist-{item}",
                                   "filename": f"{name.splitlines()[0]}.{ext}"}} for ref, ext, name in found]

    def source(self, item, ref, ext):
        """Adresse de la vidéo chez le fournisseur, seulement pour un titre servi ici. À ne jamais
        renvoyer ni écrire dans les journaux."""
        offered = self.recent.offered(item)
        if not offered:
            return None
        if offered["type"] == "series":
            known = {(str(e["id"]), extension(e.get("container_extension"))) for _, _, e in self._episodes(item) or []}
        else:
            known = {(v["ref"], v["ext"]) for v in offered["versions"]}
        if (ref, ext) not in known:
            return None
        return self.recent.media_url(offered["type"], ref, ext)

    def open(self, url, wanted=None):
        """Réponse vidéo du fournisseur (les redirections sont suivies ici, sur le NAS)."""
        request = urllib.request.Request(url, headers=AGENT)
        if wanted:
            request.add_header("Range", wanted)
        try:
            response = self.recent.opener(request, timeout=30)
        except urllib.error.HTTPError as e:
            e.close()
            if e.code == 416:
                raise Refused(416, "plage hors du fichier") from None
            raise Refused(502, f"le serveur de la liste répond une erreur HTTP {e.code}") from None
        except Exception as e:  # noqa: BLE001 (le message peut contenir l'adresse)
            raise Refused(502, f"le serveur de la liste ne répond pas ({type(e).__name__})") from None
        kind = (response.headers.get("Content-Type") or "").lower()
        if kind.startswith("text/") or "json" in kind:
            response.close()
            raise Refused(502, "le serveur de la liste n'envoie pas de vidéo")
        return response

    def image(self, item):
        """(type, contenu) de l'affiche, ou None."""
        address = (self.recent.offered(item) or {}).get("poster")
        parts = urllib.parse.urlsplit(address or "")
        if parts.scheme not in ("http", "https") or not parts.hostname:
            return None
        if parts.hostname != urllib.parse.urlsplit(self.recent.url).hostname:
            # Le NAS ne va pas chercher d'image sur le réseau local à la demande d'une liste.
            try:
                if not ipaddress.ip_address(parts.hostname).is_global:
                    return None
            except ValueError:
                if "." not in parts.hostname or parts.hostname.endswith((".local", ".lan")):
                    return None
        try:
            with self.recent.opener(urllib.request.Request(address, headers=AGENT), timeout=15) as response:
                kind = (response.headers.get("Content-Type") or "").split(";")[0].strip().lower()
                body = response.read(MAX_IMAGE + 1)
        except Exception:  # noqa: BLE001 (le message peut contenir l'adresse)
            return None
        if kind not in ("image/jpeg", "image/png", "image/webp", "image/gif") or not 0 < len(body) <= MAX_IMAGE:
            return None
        return kind, body


class Relay:
    """Vidéo du fournisseur, morceau par morceau. Si sa connexion se coupe en route (pause longue,
    serveur chargé), la lecture reprend au même octet sans que le lecteur s'en aperçoive."""

    def __init__(self, addon, url, wanted=None):
        self.addon, self.url = addon, url
        wanted = wanted if wanted and RANGE_RE.match(wanted) else None
        self.response = addon.open(url, wanted)
        self.partial = self.response.status == 206
        self.range = self.response.headers.get("Content-Range") if self.partial else None
        length = self.response.headers.get("Content-Length") or ""
        self.length = int(length) if length.isdigit() else None
        place = CONTENT_RANGE_RE.match(self.range or "")
        self.start = int(place.group(1)) if place else 0
        self.resumable = bool(place) or not self.partial
        self.sent = 0

    @property
    def complete(self):
        return self.length is None or self.sent >= self.length

    def chunks(self):
        failures = 0
        while True:
            try:
                block = self.response.read(CHUNK if self.length is None else min(CHUNK, self.length - self.sent))
            except (OSError, http.client.HTTPException):
                block = b""
            if block:
                failures = 0
                self.sent += len(block)
                yield block
            if self.complete and (self.length is not None or not block):
                return
            if not block:
                failures += 1
                if failures > RETRIES or not self._resume(failures):
                    return

    def _resume(self, attempt):
        """Rouvre la vidéo là où elle s'est arrêtée ; faux s'il est inutile d'insister."""
        self.close()
        if not self.resumable:
            return False
        time.sleep(min(attempt - 1, 4))
        position = self.start + self.sent
        try:
            response = self.addon.open(self.url, f"bytes={position}-{self.start + self.length - 1}")
        except Refused as e:
            return e.status != 416
        place = CONTENT_RANGE_RE.match(response.headers.get("Content-Range") or "")
        if response.status != 206 or not place or int(place.group(1)) != position:
            response.close()
            return False
        self.response = response
        return True

    def close(self):
        self.response.close()
