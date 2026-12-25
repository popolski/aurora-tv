"""Lecture des titres sans fiche IMDb : vrai serveur Xtream simulé, relayé par le service."""
import http.client
import io
import json
import os
import tempfile
import threading
import unittest
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import discovery
import localize
import playlist
import server

VIDEO = bytes(range(256)) * 4096  # 1 Mo


class Xtream(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    cuts = 0            # réponses vidéo à interrompre en route
    status = None       # erreur imposée aux vidéos
    html = False
    seen = []

    def log_message(self, *args):
        pass

    def _send(self, status, body, headers):
        self.send_response(status)
        for key, value in headers.items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        parts = urllib.parse.urlsplit(self.path)
        query = {k: v[0] for k, v in urllib.parse.parse_qs(parts.query).items()}
        if parts.path == "/player_api.php":
            answers = {
                "get_vod_categories": [{"category_id": "1", "category_name": "FILMS FR"},
                                       {"category_id": "9", "category_name": "XXX Adultes"}],
                "get_series_categories": [{"category_id": "2", "category_name": "SERIES"}],
                "get_vod_streams": [
                    {"stream_id": 10, "name": "Jamel Show FHD 1999", "added": "9", "category_id": "1",
                     "container_extension": "mkv", "stream_icon": f"{Xtream.base}/jamel.jpg"},
                    {"stream_id": 11, "name": "Jamel Show 4K 1999", "added": "8", "category_id": "1",
                     "container_extension": "mp4"},
                    {"stream_id": 66, "name": "Film rose 2026", "added": "7", "category_id": "9",
                     "container_extension": "mp4"}],
                "get_series": [{"series_id": 42, "name": "Les caméras cachées de François Damiens (FR) FHD",
                                "last_modified": "9", "category_id": "2"}],
                "get_vod_info": {"info": {"plot": "Sur scène.", "genre": "Humour, Spectacle", "duration_secs": 5400,
                                          "cast": "Jamel Debbouze", "backdrop_path": ["https://image.tmdb.org/b.jpg"]},
                                 "movie_data": {"stream_id": 10}},
                "get_series_info": {
                    "info": {"plot": "François piège des inconnus.", "releaseDate": "2026-12-18"},
                    "episodes": {"1": [
                        {"id": "501", "episode_num": 1, "title": "Le garage", "container_extension": "mkv",
                         "info": {"plot": "Un garagiste.", "duration_secs": 600, "movie_image": "http://exemple.test/v.jpg"}},
                        {"id": "502", "episode_num": "2", "title": "", "container_extension": "mkv", "info": []},
                        {"id": "../x", "episode_num": 3, "title": "piège", "container_extension": "mkv"}]}}}
            body = json.dumps(answers.get(query["action"], [])).encode()
            self._send(200, body, {"Content-Length": str(len(body))})
        elif parts.path == "/jamel.jpg":
            self._send(200, b"JPEG", {"Content-Type": "image/jpeg", "Content-Length": "4"})
        elif parts.path.startswith(("/movie/moi/secret/", "/series/moi/secret/")):
            Xtream.seen.append(parts.path)
            if Xtream.status:
                self._send(Xtream.status, b"", {"Content-Length": "0"})
            else:  # comme beaucoup de serveurs : redirection vers une autre machine
                self._send(302, b"", {"Location": "/direct/jeton", "Content-Length": "0"})
        elif parts.path == "/direct/jeton":
            if Xtream.html:
                self._send(200, b"<html>", {"Content-Type": "text/html", "Content-Length": "6"})
                return
            try:
                wanted = server.parse_range(self.headers.get("Range"), len(VIDEO))
            except ValueError:
                self._send(416, b"", {"Content-Length": "0"})
                return
            start, end = wanted or (0, len(VIDEO) - 1)
            body = VIDEO[start:end + 1]
            headers = {"Content-Type": "video/x-matroska", "Content-Length": str(len(body))}
            if wanted:
                headers["Content-Range"] = f"bytes {start}-{end}/{len(VIDEO)}"
            if Xtream.cuts and len(body) > 1000:
                Xtream.cuts -= 1
                body, self.close_connection = body[:len(body) // 2], True
            self._send(206 if wanted else 200, body, headers)
        else:
            self._send(404, b"", {"Content-Length": "0"})


class PlaylistAddonTests(unittest.TestCase):
    tmdb = {"/3/search/tv": {"results": [{"id": 9, "name": "Les caméras cachées de François Damiens",
                                          "first_air_date": "2026-12-18"}]},
            "/3/tv/9": {"id": 9, "overview": "Résumé de TMDB.", "backdrop_path": "/fond.jpg",
                        "images": {"logos": [{"iso_639_1": "fr", "file_path": "/logo.png"}]}}}

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.xtream = cls.start(Xtream)
        Xtream.base = f"http://127.0.0.1:{cls.xtream.server_address[1]}"
        cls.logs = []

        def opener(req, timeout=None):  # TMDB ne connaît que la série, sans identifiant IMDb
            host = urllib.parse.urlsplit(req.full_url).hostname
            if host == "127.0.0.1":
                return urllib.request.urlopen(req, timeout=timeout)
            path = urllib.parse.urlsplit(req.full_url).path
            return io.BytesIO(json.dumps(cls.tmdb.get(path, {"results": [], "metas": []})).encode())

        loc = localize.TrailerLocalizer("clé", None, opener=opener)
        cls.recent = playlist.RecentAdditions(f"{Xtream.base}/get.php?username=moi&password=secret",
                                              discovery.Discovery(loc, None), cls.tmp.name, opener=opener,
                                              log=cls.logs.append)
        assert cls.recent.refresh()
        cache = server.Cache(os.path.join(cls.tmp.name, "cache"), max_mb=1)
        cls.httpd = cls.start(server.make_handler(cache, recent=cls.recent))
        cls.base = f"http://127.0.0.1:{cls.httpd.server_address[1]}"

    @staticmethod
    def start(handler):
        httpd = ThreadingHTTPServer(("127.0.0.1", 0), handler)
        httpd.daemon_threads = True
        threading.Thread(target=httpd.serve_forever, daemon=True).start()
        return httpd

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()
        cls.xtream.shutdown()
        cls.tmp.cleanup()

    def setUp(self):
        Xtream.cuts, Xtream.status, Xtream.html = 0, None, False

    def get(self, path, headers=None):
        return urllib.request.urlopen(urllib.request.Request(self.base + path, headers=headers or {}), timeout=30)

    def json(self, path):
        with self.get(path) as r:
            body = r.read().decode()
        self.assertNotIn("secret", body)
        self.assertNotIn(Xtream.base, body)
        return json.loads(body)

    def refused(self, path, status, headers=None):
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            self.get(path, headers)
        self.assertEqual(ctx.exception.code, status)
        self.assertNotIn("secret", ctx.exception.read().decode())

    def video(self, item="aurora:m10", kind="movie", index=0):
        streams = self.json(f"/playlist/addon/stream/{kind}/{urllib.parse.quote(item, safe='')}.json")["streams"]
        return streams[index]["url"][len(self.base):]

    def test_titles_without_sheet_are_listed_except_adult_ones(self):
        self.assertEqual(self.json("/playlist/recent.json?type=movie")["items"], [
            {"id": "aurora:m10", "imdb": None, "type": "movie", "title": "Jamel Show", "year": 1999,
             "poster": "/playlist/image/aurora:m10.jpg", "background": None}])
        self.assertEqual([(i["id"], i["title"]) for i in self.json("/playlist/recent.json?type=series")["items"]],
                         [("aurora:s42", "Les caméras cachées de François Damiens")])
        self.refused("/playlist/addon/stream/movie/aurora:m66.json", 404)
        self.refused("/playlist/play/aurora:m10/66.mp4", 404)

    def test_adult_titles_stay_hidden_when_categories_are_unreadable(self):
        entries = [{"name": "Film rose", "ref": 66}]
        self.assertFalse(playlist.RecentAdditions._candidates("movie", entries)[0]["safe"])

    def test_movie_sheet_and_versions(self):
        meta = self.json("/playlist/addon/meta/movie/aurora%3Am10.json")["meta"]
        self.assertEqual((meta["id"], meta["name"], meta["description"], meta["runtime"], meta["genres"]),
                         ("aurora:m10", "Jamel Show", "Sur scène.", "90 min", ["Humour", "Spectacle"]))
        self.assertEqual(meta["poster"], self.base + "/playlist/image/aurora:m10.jpg")
        streams = self.json("/playlist/addon/stream/movie/aurora%3Am10.json")["streams"]
        self.assertEqual([s["description"] for s in streams], ["Jamel Show FHD 1999", "Jamel Show 4K 1999"])
        self.assertEqual([s["name"] for s in streams], ["Playlist 1080p", "Playlist 2160p"])
        self.assertTrue(streams[1]["url"].endswith("/playlist/play/aurora:m10/11.mp4"))

    def test_series_sheet_and_episode(self):
        videos = self.json("/playlist/addon/meta/series/aurora%3As42.json")["meta"]["videos"]
        self.assertEqual([(v["id"], v["title"]) for v in videos],
                         [("aurora:s42:1:1", "Le garage"), ("aurora:s42:1:2", "Épisode 2")])
        self.assertNotIn("thumbnail", videos[0])  # adresse non sécurisée
        path = self.video("aurora:s42:1:2", "series")
        self.assertEqual(path, "/playlist/play/aurora:s42/502.mkv")
        with self.get(path) as r:
            self.assertEqual(r.read(), VIDEO)
        self.assertEqual(Xtream.seen[-1], "/series/moi/secret/502.mkv")
        self.refused("/playlist/play/aurora:s42/999.mkv", 404)
        self.refused("/playlist/addon/stream/series/aurora%3As42%3A1%3A9.json", 404)

    def test_sheet_is_completed_by_tmdb(self):
        meta = self.json("/playlist/addon/meta/series/aurora%3As42.json")["meta"]
        self.assertEqual(meta["logo"], "https://image.tmdb.org/t/p/original/logo.png")
        self.assertEqual(meta["background"], "https://image.tmdb.org/t/p/w1280/fond.jpg")
        # Le résumé du fournisseur, quand il existe, est gardé.
        self.assertEqual(meta["description"], "François piège des inconnus.")
        self.assertNotIn("logo", self.json("/playlist/addon/meta/movie/aurora%3Am10.json")["meta"])

    def test_tmdb_sheet_route(self):
        self.refused("/tmdb/sheet/tt0133093.json?type=movie", 503)  # service lancé sans clé TMDB

    def test_video_ranges_and_head(self):
        path = self.video()
        with self.get(path, {"Range": "bytes=1000-1999"}) as r:
            self.assertEqual((r.status, r.headers["Content-Range"]), (206, f"bytes 1000-1999/{len(VIDEO)}"))
            self.assertEqual(r.read(), VIDEO[1000:2000])
        request = urllib.request.Request(self.base + path, method="HEAD")
        with urllib.request.urlopen(request, timeout=10) as r:
            self.assertEqual(r.headers["Content-Length"], str(len(VIDEO)))
        self.refused(path, 416, {"Range": f"bytes={len(VIDEO) + 5}-"})

    def test_cut_connection_is_resumed_without_the_player_noticing(self):
        path = self.video()
        for headers, expected in (({}, VIDEO), ({"Range": "bytes=5000-"}, VIDEO[5000:])):
            Xtream.cuts = 3
            with self.get(path, headers) as r:
                self.assertEqual(r.read(), expected)
            self.assertEqual(Xtream.cuts, 0)

    def test_server_refusal(self):
        path = self.video()
        Xtream.status = 403
        self.refused(path, 502)
        Xtream.status, Xtream.html = None, True
        self.refused(path, 502)
        self.assertNotIn("secret", "\n".join(self.logs))

    def test_poster_goes_through_the_nas(self):
        with self.get("/playlist/image/aurora:m10.jpg") as r:
            self.assertEqual((r.headers["Content-Type"], r.read()), ("image/jpeg", b"JPEG"))
        self.refused("/playlist/image/aurora:s42.jpg", 404)

    def test_titles_leaving_the_list_can_still_be_resumed(self):
        with open(os.path.join(self.tmp.name, "playlist.json"), encoding="utf-8") as f:
            saved = f.read()
        self.assertNotIn("secret", saved)
        again = playlist.RecentAdditions(self.recent.url, self.recent.finder, self.tmp.name, opener=self.recent.opener,
                                         log=self.logs.append)
        again._recent = lambda: {"movie": [], "series": [{"titles": [("Autre", None)], "tmdb": None, "ref": 7,
                                                          "safe": True, "poster": None,
                                                          "versions": [{"ref": "7", "ext": "mkv", "name": "Autre"}]}]}
        self.assertTrue(again.refresh())
        self.assertIn("aurora:m10", again.data["offered"])
        # Autre fournisseur : ses numéros désignent d'autres vidéos.
        again.url = "http://autre.test/get.php?username=moi&password=secret"
        self.assertIsNone(again.offered("aurora:m10"))
        self.assertTrue(again.refresh())
        self.assertEqual(list(again.data["offered"]), ["aurora:s7"])

    def test_explain_says_when_a_title_comes_from_the_list(self):
        self.assertIn("lu depuis votre liste", self.recent.explain("jamel"))
        self.assertIn("catégorie pour adultes", self.recent.explain("rose"))


if __name__ == "__main__":
    unittest.main()
