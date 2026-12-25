"""Tests de la catégorie « Ajoutés dernièrement » (liste M3U de l'utilisateur), réseau simulé."""
import io
import json
import os
import tempfile
import unittest
import unittest.mock
import urllib.error
import urllib.parse

import discovery
import localize
import playlist

SECRET = "http://exemple.test/get.php?username=moi&password=secret&type=m3u_plus"

M3U = """#EXTM3U
#EXTINF:-1 tvg-id="tf1" tvg-name="TF1" group-title="FR | Ajoutés dernièrement",TF1 HD
http://exemple.test/live/moi/secret/1.ts
#EXTINF:-1 tvg-name="FR - Dune : Deuxième partie (2024)" group-title="FILMS | AJOUTÉS DERNIÈREMENT",FR - Dune : Deuxième partie (2024) [4K]
http://exemple.test/movie/moi/secret/10.mkv
#EXTINF:-1 group-title="FILMS | AJOUTÉS DERNIÈREMENT",|FR| Dune : Deuxième partie (2024)
http://exemple.test/movie/moi/secret/11.mkv
#EXTINF:-1 group-title="FILMS | AJOUTÉS DERNIÈREMENT",FR - Introuvable (2023)
http://exemple.test/movie/moi/secret/12.mkv
#EXTINF:-1 group-title="FILMS | ACTION",FR - Matrix (1999)
http://exemple.test/movie/moi/secret/13.mkv
#EXTINF:-1 group-title="SERIES | Ajoutés dernièrement",FR - The Bear S03 E01
http://exemple.test/series/moi/secret/20.mkv
#EXTINF:-1 group-title="SERIES | Ajoutés dernièrement",FR - The Bear S03 E02
http://exemple.test/series/moi/secret/21.mkv
"""


class FakeNet:
    def __init__(self, text=M3U):
        self.api, self.no_imdb, self.cinemeta, self.primetime = None, False, {}, []
        self.text, self.fail, self.tmdb_fail, self.playlist_calls = text, False, False, 0

    def __call__(self, req, timeout=None):
        parts = urllib.parse.urlsplit(req.full_url)
        if parts.hostname == "exemple.test" and parts.path == "/player_api.php":
            query = urllib.parse.parse_qs(parts.query)
            assert (query["username"], query["password"]) == (["moi"], ["secret"])
            if self.api is None:
                raise urllib.error.HTTPError(req.full_url, 404, "secret", {}, None)
            action = query["action"][0]
            answer = self.api.get(action, [])
            if action in ("get_vod_info", "get_series_info"):
                answer = answer(query.get("vod_id", query.get("series_id"))[0]) if answer else {}
            return io.BytesIO(json.dumps(answer).encode())
        if parts.hostname == "exemple.test":
            self.playlist_calls += 1
            if self.fail:
                raise urllib.error.URLError(req.full_url)
            return io.BytesIO(self.text.encode())
        if parts.hostname == "v3-cinemeta.strem.io":
            if self.cinemeta is None:
                raise urllib.error.URLError("Cinemeta injoignable")
            kind = parts.path.split("/")[2]
            return io.BytesIO(json.dumps({"metas": self.cinemeta.get(kind, [])}).encode())
        if self.tmdb_fail:
            raise urllib.error.URLError("TMDB injoignable")
        query = urllib.parse.parse_qs(parts.query).get("query", [""])[0]
        if parts.path == "/3/search/movie" and query == "Primetime":
            return io.BytesIO(json.dumps({"results": self.primetime}).encode())
        if parts.path == "/3/search/movie":
            found = [{"id": 1, "title": "Dune", "release_date": "2021-09-15"},
                     {"id": 2, "title": "Dune : Deuxième partie", "release_date": "2024-02-27",
                      "poster_path": "/dune2.jpg", "backdrop_path": "/b2.jpg"}] if "Dune" in query else []
            return io.BytesIO(json.dumps({"results": found}).encode())
        if parts.path == "/3/search/tv":
            return io.BytesIO(json.dumps({"results": [
                {"id": 3, "name": "The Bear", "first_air_date": "2022-06-23"}]}).encode())
        details = {"/3/movie/2": {"id": 2, "title": "Dune : Deuxième partie", "release_date": "2024-02-27"},
                   "/3/tv/9": {"id": 9, "name": "François Damiens, les caméras cachées", "first_air_date": "2026-01-01"}}
        if parts.path in details:
            return io.BytesIO(json.dumps(details[parts.path]).encode())
        if parts.path.count("/") == 3:
            raise urllib.error.HTTPError(req.full_url, 404, "absent", {}, None)
        ids = {"/3/tv/9/external_ids": "tt99999", "/3/movie/2/external_ids": "tt15239678",
               "/3/movie/50/external_ids": "tt5050505", "/3/movie/51/external_ids": "tt34206385", "/3/tv/3/external_ids": "tt14452776"}
        return io.BytesIO(json.dumps({"imdb_id": None if self.no_imdb else ids.get(parts.path)}).encode())


class TitleTests(unittest.TestCase):
    def test_clean_titles(self):
        cases = {
            "FR - Dune : Deuxième partie (2024) [4K]": [("Dune : Deuxième partie", 2024)],
            "|FR| Anatomie d'une chute (2023) MULTI": [("Anatomie d'une chute", 2023)],
            "[VOSTFR] Parasite 4K": [("Parasite", None)],
            "4K-FR - Oppenheimer (2023)": [("Oppenheimer", 2023)],
            "FR ✪ Oppenheimer (2023)": [("Oppenheimer", 2023)],
            "Austin Powers : L'Espion qui m'a tirée FHD 1999": [("Austin Powers : L'Espion qui m'a tirée", 1999)],
            "L’Étrangère FHD 2026": [("L’Étrangère", 2026)],
            "Barcelone, pour toujours FHD VOSTFR - 2025": [("Barcelone, pour toujours", 2025)],
            "Blade Runner 2049 4K 2017": [("Blade Runner 2049", 2017)],
            "En corps": [("En corps", None)],
            "(500) jours ensemble (2009)": [("(500) jours ensemble", 2009)],
            "Wonder Woman 1984": [("Wonder Woman 1984", None), ("Wonder Woman", 1984)],
            "1917": [("1917", None)],
        }
        for raw, expected in cases.items():
            self.assertEqual(playlist.clean_title(raw), expected, raw)

    def test_series_names_lose_season_and_episode(self):
        for raw in ["FR - The Bear S03 E01", "The Bear S03E01 VOSTFR", "The Bear (2022) - S03E01 - Demain",
                    "The Bear Saison 3 Episode 1"]:
            self.assertEqual(playlist.clean_title(raw, series=True)[0][0], "The Bear", raw)

    def test_group_names(self):
        for name in ["Ajoutés dernièrement", "FILMS | AJOUTES DERNIEREMENT", "VOD - Derniers ajouts", "Ajouts récents",
                     "Recently Added"]:
            self.assertTrue(playlist.is_recent_group(name), name)
        for name in ["FILMS | ACTION", "Nouveau monde", "Dernière séance", ""]:
            self.assertFalse(playlist.is_recent_group(name), name)
        self.assertTrue(playlist.is_recent_group("VOD NOUVEAUTÉS", ["vod nouveautes"]))
        self.assertFalse(playlist.is_recent_group("Derniers ajouts", ["vod nouveautes"]))


class RecentTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.net, self.logs = FakeNet(), []

    def tearDown(self):
        self.tmp.cleanup()

    def make(self, url=SECRET):
        loc = localize.TrailerLocalizer("cle", None, opener=self.net, log=self.logs.append)
        finder = discovery.Discovery(loc, self.tmp.name, log=self.logs.append)
        return playlist.RecentAdditions(url, finder, self.tmp.name, opener=self.net, log=self.logs.append)

    def test_movies_and_series_of_the_recent_groups_only(self):
        recent = self.make()
        recent.refresh()
        self.assertEqual(recent.items("movie"), [{
            "imdb": "tt15239678", "type": "movie", "title": "Dune : Deuxième partie", "year": 2024,
            "poster": "https://image.tmdb.org/t/p/w342/dune2.jpg",
            "background": "https://image.tmdb.org/t/p/w1280/b2.jpg"}])
        self.assertEqual([i["imdb"] for i in recent.items("series")], ["tt14452776"])

    def test_address_never_written_nor_logged(self):
        recent = self.make()
        recent.refresh()
        self.net.fail = True
        recent.refresh()
        text = "\n".join(self.logs)
        for name in os.listdir(self.tmp.name):
            with open(os.path.join(self.tmp.name, name), encoding="utf-8") as f:
                text += f.read()
        for word in ["secret", "exemple.test", "username"]:
            self.assertNotIn(word, text)

    def test_failure_and_restart_keep_the_previous_list(self):
        recent = self.make()
        recent.refresh()
        self.net.fail = True
        recent.refresh()
        self.assertEqual(len(recent.items("movie")), 1)
        self.assertEqual(len(self.make().items("movie")), 1)

    def test_tmdb_outage_or_empty_answer_keep_the_previous_list(self):
        recent = self.make()
        recent.refresh()
        recent.data["known"].clear()
        recent.finder.imdb.clear()
        self.net.tmdb_fail = True
        self.assertFalse(recent.refresh())
        self.assertEqual(len(recent.items("movie")), 1)
        # Rien n'est retenu comme « introuvable » : au retour de TMDB, tout est retrouvé.
        self.net.tmdb_fail = False
        self.assertTrue(recent.refresh())
        self.net.text = "<html>compte expiré</html>"
        self.assertFalse(recent.refresh())
        self.assertEqual(len(recent.items("movie")), 1)

    def use_api(self):
        # Pas de catégorie « Ajoutés dernièrement » dans la liste : dates d'ajout du serveur (API Xtream).
        self.net.text = M3U.replace("AJOUTÉS DERNIÈREMENT", "DIVERS").replace("Ajoutés dernièrement", "DIVERS")
        self.net.api = {
            "get_vod_streams": [
                {"name": "FR - Introuvable (2023)", "added": "1700000300", "stream_id": 1},
                {"name": "FR ✪ Dune : Deuxième partie (2024)", "added": "1700000100"},
                {"name": "FR - Dune : Deuxième partie (2024)", "added": 1700000200},
                {"name": None, "added": "x"}, "pas un objet"],
            "get_series": [{"name": "FR - The Bear (2022)", "last_modified": "1700000000"}]}

    def test_server_dates_when_the_list_has_no_recent_group(self):
        self.use_api()
        recent = self.make()
        self.assertTrue(recent.refresh())
        self.assertEqual([i["imdb"] for i in recent.items("movie")], ["tt15239678"])
        self.assertEqual([i["imdb"] for i in recent.items("series")], ["tt14452776"])
        self.net.fail = True  # liste refusée par le serveur : l'API suffit
        recent = self.make()
        self.assertTrue(recent.refresh())
        text = recent.report()
        self.assertIn("The Bear", text)
        self.assertNotIn("secret", text + "\n".join(self.logs))

    def test_server_category_wins_over_dates(self):
        self.use_api()
        self.net.api["get_vod_categories"] = [{"category_id": "7", "category_name": "Films | Ajoutés dernièrement"},
                                              {"category_id": "8", "category_name": "Action"}]
        calls, opener = [], self.net
        def spy(req, timeout=None):
            calls.append(req.full_url)
            return opener(req, timeout)
        recent = self.make()
        recent.opener = spy
        names, origin = recent._api_entries("movie")
        self.assertIn("Ajoutés dernièrement", origin)
        self.assertTrue(names and calls[-1].endswith("action=get_vod_streams&category_id=7"))

    def test_close_titles_are_accepted_only_when_the_year_confirms(self):
        def pick(title, year, *found):
            results = [{"id": i, "title": t, "release_date": d} for i, (t, d) in enumerate(found, 1)]
            return (playlist.RecentAdditions._pick(results, title, year) or {}).get("id")
        self.assertEqual(pick("François Damiens Les caméras cachées", 2026,
                              ("François Damiens : caméras cachées", "2026-03-01")), 1)
        self.assertEqual(pick("Barcelone pour toujours", 2025, ("Barcelone, pour toujours !", "2025-01-01")), 1)
        self.assertEqual(pick("Mission Impossible The Final Reckoning", 2025,
                              ("Mission : Impossible – The Final Reckoning", "2025-05-21")), 1)
        # Autre film de la même année, suite, ou année différente : refusés.
        self.assertIsNone(pick("Vengeance", 2026, ("La Vengeance au triple galop", "2026-01-01")))
        self.assertIsNone(pick("Dune", 2024, ("Dune : Deuxième partie", "2024-02-27")))
        self.assertIsNone(pick("François Damiens Les caméras cachées", 2026,
                               ("François Damiens : caméras cachées", "2019-03-01")))
        self.assertIsNone(pick("Les caméras cachées", None, ("François Damiens : caméras cachées", "2019-03-01")))

    def test_identifier_given_by_the_server_is_used(self):
        self.use_api()
        self.net.api["get_vod_streams"] = [{"name": "Nom fantaisiste", "added": "5", "tmdb": "2"},
                                           {"name": "Autre nom", "added": "4", "tmdb": "404404"}]
        # Inconnu sous ce nom, mais la fiche du serveur donne l'identifiant TMDB.
        self.net.api["get_series"] = [{"name": "Caméra cachée Damiens", "last_modified": "9", "series_id": 77}]
        self.net.api["get_series_info"] = lambda ref: {"info": {"tmdb_id": 9}} if ref == "77" else {}
        recent = self.make()
        self.assertTrue(recent.refresh())
        self.assertEqual([i["title"] for i in recent.items("movie")], ["Dune : Deuxième partie"])
        self.assertEqual([i["imdb"] for i in recent.items("series")], ["tt99999"])

    def primetime(self, **sheet):
        """Fournisseur qui n'écrit pas l'année dans le nom, seulement dans la fiche détaillée."""
        self.use_api()
        self.sheets = []
        self.net.api["get_vod_streams"] = [{"name": "Primetime FHD", "added": "9", "stream_id": 7}]
        self.net.api["get_vod_info"] = lambda ref: self.sheets.append(ref) or {"info": sheet}
        recent = self.make()
        self.assertTrue(recent.refresh())
        return recent.items("movie")

    def test_year_of_the_provider_sheet_settles_homonyms(self):
        self.net.primetime = [{"id": 50, "title": "Primetime", "release_date": "2010-01-01"},
                              {"id": 51, "title": "Primetime", "release_date": "2026-09-01"}]
        items = self.primetime(releasedate="2026-09-12")
        self.assertEqual([i["imdb"] for i in items], ["tt34206385"])
        self.assertEqual(self.sheets, ["7"], "une seule lecture de la fiche par titre")

    def test_year_of_the_provider_sheet_opens_the_stremio_catalogue(self):
        self.net.cinemeta = {"movie": [{"id": "tt34206385", "name": "Primetime", "releaseInfo": "2026"}]}
        items = self.primetime(releasedate="2026-09-12")
        self.assertEqual([i["imdb"] for i in items], ["tt34206385"])

    def test_title_stays_searchable_when_the_provider_knows_nothing_more(self):
        self.net.primetime = [{"id": 51, "title": "Primetime", "release_date": "2026-09-01"}]
        self.assertEqual([i["imdb"] for i in self.primetime()], ["tt34206385"])

    def test_a_title_without_imdb_identifier_is_asked_again_later(self):
        # Série toute récente : connue de TMDB, identifiant IMDb ajouté quelques jours plus tard.
        self.use_api()
        self.net.api["get_series"] = [{"name": "Damiens", "last_modified": "9", "tmdb": 9}]
        self.net.no_imdb = True
        recent = self.make()
        self.assertTrue(recent.refresh())
        self.assertEqual(recent.items("series"), [])
        self.assertIn("sans identifiant IMDb", recent.explain("damiens"))
        self.net.no_imdb = False
        later = playlist.time.time() + playlist.UNKNOWN_TTL + 60
        with unittest.mock.patch("time.time", return_value=later):
            self.assertTrue(recent.refresh())
        self.assertEqual([i["imdb"] for i in recent.items("series")], ["tt99999"])

    def test_stremio_catalogue_completes_tmdb(self):
        self.use_api()
        self.net.api["get_vod_streams"] = [{"name": "Les Vacances de Golo & Ritchie FHD 2026", "added": "9"},
                                           {"name": "Clash FHD 2026", "added": "8"},
                                           {"name": "Collision Course", "added": "7"},
                                           {"name": "Jumeaux FHD 2026", "added": "6"}]
        self.net.cinemeta = {"movie": [
            {"id": "tt40571622", "name": "Les vacances de Golo & Ritchie", "releaseInfo": "2026"},
            {"id": "tt1571565", "name": "Clash", "releaseInfo": "2009"},           # autre année
            {"id": "tt38793125", "name": "Collision Course", "releaseInfo": "2026"},  # année inconnue du serveur
            {"id": "tt1", "name": "Jumeaux", "releaseInfo": "2026"},                # deux films du même nom
            {"id": "tt2", "name": "Jumeaux", "releaseInfo": "2026"},
            {"id": "../x", "name": "Clash", "releaseInfo": "2026"}]}
        recent = self.make()
        self.assertTrue(recent.refresh())
        self.assertEqual(recent.items("movie"), [{
            "imdb": "tt40571622", "type": "movie", "title": "Les vacances de Golo & Ritchie", "year": 2026,
            "poster": None, "background": None}])

    def test_stremio_catalogue_outage_is_not_remembered_as_unknown(self):
        self.use_api()
        self.net.cinemeta = None
        recent = self.make()
        self.assertFalse(recent.refresh())
        self.net.cinemeta = {"movie": [{"id": "tt77", "name": "Introuvable", "releaseInfo": "2023"}]}
        self.assertTrue(recent.refresh())
        self.assertIn("tt77", [i["imdb"] for i in recent.items("movie")])

    def test_explain_says_what_becomes_of_a_title(self):
        self.use_api()
        text = self.make().explain("dune")
        self.assertIn("Dune : Deuxième partie", text)
        self.assertIn("tt15239678", text)
        self.assertIn("inconnu", self.make().explain("introuvable"))
        self.assertIn("aucun", self.make().explain("zzz").lower())
        self.assertNotIn("secret", text)

    def test_same_title_from_two_years_is_kept_twice(self):
        got = playlist.RecentAdditions._candidates("movie", [{"name": "Dune 4K 2021"}, {"name": "Dune FHD 2021"},
                                                              {"name": "Dune FHD 1984"}])
        self.assertEqual([c["titles"][0] for c in got], [("Dune", 2021), ("Dune", 1984)])

    def test_newest_first_even_when_the_answer_is_cut_in_pieces(self):
        entries = [{"name": f"Été {n}", "added": str(n), "plot": "}],[{\"é" * 9} for n in range(500)]
        raw = json.dumps(entries, ensure_ascii=False).encode()
        for size in (7, 4096):
            stream = io.BytesIO(raw)
            got = playlist.newest_entries(iter(lambda: stream.read(size), b""), "added", 3)
            self.assertEqual([e["name"] for e in got], ["Été 499", "Été 498", "Été 497"])
        self.assertEqual(playlist.newest_entries([b'{"user_info":{"auth":0}}'], "added", 3), [])
        self.assertEqual(playlist.newest_entries([b""], "added", 3), [])

    def test_status_says_why_without_the_address(self):
        recent = self.make()
        self.net.fail = True
        recent.refresh()
        self.assertIn("illisible", recent.status)
        self.assertNotIn("exemple.test", recent.status)
        self.net.fail = False
        recent.refresh()
        self.assertIn("1 films, 1 séries", recent.status)

    def test_quotes_kept_by_the_env_file_are_ignored(self):
        self.assertEqual(self.make(url=f"'{SECRET}'").url, SECRET)

    def test_not_configured(self):
        recent = self.make(url="")
        self.assertFalse(recent.enabled)
        recent.refresh()
        self.assertEqual(self.net.playlist_calls, 0)
        self.assertEqual(recent.items("movie"), [])

    def test_report_shows_groups_without_the_address(self):
        text = self.make().report()
        self.assertIn("FILMS | AJOUTÉS DERNIÈREMENT", text)
        self.assertIn("Dune : Deuxième partie (2024)", text)
        self.assertNotIn("secret", text)
        self.net.text = M3U.replace("AJOUTÉS DERNIÈREMENT", "DIVERS").replace("Ajoutés dernièrement", "DIVERS")
        text = self.make().report()
        self.assertIn("aucune catégorie", text)
        self.assertIn("FILMS | DIVERS", text)


if __name__ == "__main__":
    unittest.main()
