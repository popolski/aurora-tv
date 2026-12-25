"""Tests de la découverte TMDB (recommandations, collections), TMDB simulé."""
import io
import json
import re
import sys
import tempfile
import threading
import unittest
import urllib.parse

import discovery
import localize


class FakeTMDB:
    def __init__(self):
        self.requests = []
        self.discover_queries = []
        self.sheets = {}   # réponses propres à un test

    def __call__(self, req, timeout=None):
        path = urllib.parse.urlsplit(req.full_url).path
        self.requests.append(path)
        routes = {
            "/3/find/tt0133093": {"movie_results": [{"id": 603}], "tv_results": []},
            "/3/movie/603/recommendations": {"results": [
                {"id": 604, "media_type": "movie", "title": "Matrix Reloaded", "release_date": "2003-05-15",
                 "poster_path": "/p604.jpg", "backdrop_path": "/b604.jpg"},
                {"id": 999, "media_type": "movie", "title": "Sans IMDb", "release_date": "2020-01-01"},
                {"id": 1399, "media_type": "tv", "name": "Game of Thrones", "first_air_date": "2011-04-17",
                 "poster_path": "/../evil"},
            ]},
            "/3/movie/603": {"id": 603, "belongs_to_collection": {"id": 2344, "name": "Matrix - Saga"}},
            "/3/collection/2344": {"name": "Matrix - Saga", "parts": [
                {"id": 605, "title": "Matrix Revolutions", "release_date": "2003-11-05"},
                {"id": 603, "title": "Matrix", "release_date": "1999-03-30", "poster_path": "/p603.jpg"},
                {"id": 604, "title": "Matrix Reloaded", "release_date": "2003-05-15"},
            ]},
            "/3/movie/603/external_ids": {"imdb_id": "tt0133093"},
            "/3/movie/604/external_ids": {"imdb_id": "tt0234215"},
            "/3/movie/605/external_ids": {"imdb_id": "tt0242653"},
            "/3/movie/999/external_ids": {"imdb_id": None},
            "/3/tv/1399/external_ids": {"imdb_id": "tt0944947"},
            "/3/find/tt0000001": {"movie_results": [{"id": 1}], "tv_results": []},
            "/3/movie/1": {"id": 1, "belongs_to_collection": None},
            "/3/movie/603/credits": {
                "crew": [{"name": "Bill Pope", "job": "Director of Photography"},
                         {"name": "Lana Wachowski", "job": "Director", "profile_path": "/lana.jpg"}],
                "cast": [{"name": "Laurence Fishburne", "character": "Morpheus", "order": 1},
                         {"name": "Keanu Reeves", "character": "Neo", "order": 0, "profile_path": "/keanu.jpg"},
                         {"name": "", "order": 2}],
            },
            "/3/find/tt0944947": {"movie_results": [], "tv_results": [{"id": 1399}]},
            "/3/tv/1399": {"created_by": [{"name": "David Benioff", "profile_path": "/db.jpg"}]},
            "/3/tv/1399/aggregate_credits": {"cast": [
                {"name": "Emilia Clarke", "order": 0, "roles": [{"character": "Daenerys Targaryen"}], "profile_path": "/../evil"},
            ]},
        }
        if path == "/3/discover/movie":
            query = urllib.parse.parse_qs(urllib.parse.urlsplit(req.full_url).query)
            self.discover_queries.append(query)
            body = {"total_pages": 1, "results": [
                {"id": 604, "title": "Matrix Reloaded", "release_date": "2003-05-15", "poster_path": "/p604.jpg"},
                {"id": 999, "title": "Sans IMDb", "release_date": "2026-09-01"},
            ]}
            return io.BytesIO(json.dumps(body).encode())
        if path in self.sheets:
            return io.BytesIO(json.dumps(self.sheets[path]).encode())
        body = routes.get(path)
        if body is None:
            raise localize.urllib.error.HTTPError(req.full_url, 404, "absent", {}, None)
        return io.BytesIO(json.dumps(body).encode())


class DiscoveryTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.fake = FakeTMDB()
        self.logs = []
        loc = localize.TrailerLocalizer("cle-secrete", None, opener=self.fake, log=self.logs.append)
        self.finder = discovery.Discovery(loc, self.tmp.name, log=self.logs.append)

    def tearDown(self):
        self.tmp.cleanup()

    def logos(self, *files):
        return {"logos": [{"iso_639_1": lang, "file_path": path} for lang, path in files]}

    def test_sheet_prefers_french_then_english(self):
        self.fake.sheets["/3/movie/603"] = {
            "id": 603, "overview": "Un pirate découvre la vérité.", "backdrop_path": "/b.jpg",
            "images": self.logos(("en", "/en.png"), (None, "/nu.png"), ("fr", "/fr.svg"), ("fr", "/fr.png"))}
        self.assertEqual(self.finder.sheet("tt0133093", "movie"), {
            "description": "Un pirate découvre la vérité.", "logo": "https://image.tmdb.org/t/p/original/fr.png",
            "background": "https://image.tmdb.org/t/p/w1280/b.jpg"})
        self.assertEqual(sum(p == "/3/movie/603" for p in self.fake.requests), 1)

        self.fake.sheets["/3/movie/604"] = {
            "id": 604, "overview": "", "images": self.logos((None, "/nu.png"), ("en", "/en.png")),
            "translations": {"translations": [
                {"iso_639_1": "es", "data": {"overview": "Neo vuelve."}},
                {"iso_639_1": "en", "data": {"overview": "Neo is back."}}]}}
        self.assertEqual(self.finder.sheet("tmdb:604", "movie"), {
            "description": "Neo is back.", "logo": "https://image.tmdb.org/t/p/original/en.png", "background": None})

    def test_sheet_ignores_doubtful_answers(self):
        self.fake.sheets["/3/movie/604"] = {"id": 604, "overview": None, "backdrop_path": "/../x.jpg",
                                            "images": self.logos(("fr", "/../evil.png"), ("en", "/seul.svg")),
                                            "translations": {"translations": [None, {"iso_639_1": "fr", "data": None}]}}
        self.assertEqual(self.finder.sheet("tmdb:604", "movie"), {"description": None, "logo": None, "background": None})
        self.fake.sheets["/3/movie/605"] = {"id": 605, "images": [], "translations": "?"}
        self.assertEqual(self.finder.sheet("tmdb:605", "movie"), {"description": None, "logo": None, "background": None})
        self.assertIsNone(self.finder.sheet("../etc", "movie"))

    def test_sheet_of_an_unknown_title_is_empty_and_an_outage_is_not_kept_long(self):
        self.fake.sheets["/3/find/tt0000009"] = {"movie_results": [], "tv_results": []}
        self.assertEqual(self.finder.sheet("tt0000009", "movie"), {"description": None, "logo": None, "background": None})
        self.assertIsNone(self.finder.sheet("tmdb:777", "movie"))  # erreur HTTP

    def test_recommendations_keep_only_titles_with_imdb(self):
        items = self.finder.recommendations("tt0133093", "movie")
        self.assertEqual([i["imdb"] for i in items], ["tt0234215", "tt0944947"])
        self.assertEqual(items[0], {"imdb": "tt0234215", "type": "movie", "title": "Matrix Reloaded", "year": 2003,
                                    "poster": "https://image.tmdb.org/t/p/w342/p604.jpg",
                                    "background": "https://image.tmdb.org/t/p/w1280/b604.jpg"})
        self.assertEqual(items[1]["type"], "series")
        self.assertIsNone(items[1]["poster"])  # chemin d'image douteux refusé
        # Cache : aucun nouvel appel.
        before = len(self.fake.requests)
        self.assertEqual(self.finder.recommendations("tt0133093", "movie"), items)
        self.assertEqual(len(self.fake.requests), before)

    def test_collection_is_sorted_by_release(self):
        saga = self.finder.collection("tt0133093")
        self.assertEqual(saga["name"], "Matrix - Saga")
        self.assertEqual([p["imdb"] for p in saga["parts"]], ["tt0133093", "tt0234215", "tt0242653"])
        self.assertEqual(saga["parts"][0]["year"], 1999)
        self.assertIsNone(self.finder.collection("tt0000001"))

    def test_credits_of_a_movie(self):
        people = self.finder.credits("tt0133093", "movie")
        self.assertEqual(people, [
            {"name": "Lana Wachowski", "role": "director", "character": None, "photo": "https://image.tmdb.org/t/p/w185/lana.jpg"},
            {"name": "Keanu Reeves", "role": "cast", "character": "Neo", "photo": "https://image.tmdb.org/t/p/w185/keanu.jpg"},
            {"name": "Laurence Fishburne", "role": "cast", "character": "Morpheus", "photo": None},
        ])
        before = len(self.fake.requests)
        self.assertEqual(self.finder.credits("tt0133093", "movie"), people)
        self.assertEqual(len(self.fake.requests), before)

    def test_credits_of_a_series(self):
        people = self.finder.credits("tt0944947", "series")
        self.assertEqual([(p["name"], p["role"], p["character"], p["photo"]) for p in people], [
            ("David Benioff", "director", None, "https://image.tmdb.org/t/p/w185/db.jpg"),
            ("Emilia Clarke", "cast", "Daenerys Targaryen", None),   # chemin d'image douteux refusé
        ])

    def test_credits_of_an_unknown_title(self):
        self.assertEqual(self.finder.credits("tt7777777", "movie") or [], [])
        self.assertIsNone(self.finder.credits("../etc", "movie"))

    def test_disabled_without_key_and_bad_ids(self):
        loc = localize.TrailerLocalizer("", None, opener=self.fake)
        finder = discovery.Discovery(loc, None)
        self.assertFalse(finder.enabled)
        self.assertIsNone(finder.recommendations("tt0133093", "movie"))
        self.assertIsNone(self.finder.recommendations("../etc", "movie"))
        self.assertFalse(any("cle-secrete" in line for line in self.logs))

    def test_available_movies(self):
        import datetime
        items = self.finder.available("fr", 45, today=datetime.date(2026, 11, 14))
        self.assertEqual([i["imdb"] for i in items], ["tt0234215"])
        q = self.fake.discover_queries[0]
        self.assertEqual(q["with_release_type"], ["4|5"])
        self.assertEqual(q["region"], ["FR"])
        self.assertEqual(q["release_date.gte"], ["2026-09-15"])   # 45 jours refusés : 60 par défaut
        self.assertEqual(q["release_date.lte"], ["2026-11-14"])
        self.assertEqual(q["sort_by"], ["popularity.desc"])
        # Cache (même jour, même période) : aucun nouvel appel.
        self.finder.available("FR", 60, today=datetime.date(2026, 11, 14))
        self.assertEqual(len(self.fake.discover_queries), 1)

    def test_concurrent_requests_do_not_break_the_cache(self):
        # Le fichier était écrit pendant qu'une autre requête modifiait le cache :
        # « dictionary changed size during iteration », et la requête échouait.
        self.finder.imdb = {f"movie:{i}": f"tt{i:07d}" for i in range(3000)}
        errors = []

        def work(n):
            try:
                for i in range(40):
                    self.finder._cached(f"reco:{n}:{i}", lambda: [{"imdb": "tt1"}])
            except Exception as e:  # noqa: BLE001 (toute erreur compte)
                errors.append(repr(e))

        interval = sys.getswitchinterval()
        sys.setswitchinterval(1e-5)
        try:
            threads = [threading.Thread(target=work, args=(n,)) for n in range(6)]
            for t in threads:
                t.start()
            for t in threads:
                t.join()
        finally:
            sys.setswitchinterval(interval)
        self.assertEqual(errors, [])
        # Tout est sur le disque : rien n'est perdu au redémarrage.
        again = discovery.Discovery(self.finder.loc, self.tmp.name, log=self.logs.append)
        self.assertEqual(len(again.results), 240)

    def test_image_paths(self):
        self.assertEqual(discovery.image("/a.jpg", "w342"), "https://image.tmdb.org/t/p/w342/a.jpg")
        for bad in [None, "a.jpg", "/../x", "/" + "a" * 300]:
            self.assertIsNone(discovery.image(bad, "w342"))
        self.assertTrue(re.match(r"^https://image\.tmdb\.org/", discovery.IMAGE_BASE))


if __name__ == "__main__":
    unittest.main()
