"""Unit tests for the Apple Music Subgenre Classification Pipeline."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

from apply import apply_assignments
from cache import SubgenreCache, normalize_album, normalize_artist
from classify_cli import cmd_add_label, cmd_next, cmd_save, cmd_status
from config import UNSURE_LABEL
from validate import validate_assignments


class PipelineTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.labels_path = self.root / "labels.json"
        self.tracks_path = self.root / "tracks.json"
        self.assignments_path = self.root / "assignments.json"
        self.cache_path = self.root / "cache.db"

        self.labels_path.write_text(
            json.dumps(
                [
                    "Hard Techno",
                    "Deep House",
                    "Psy-Trance",
                    "Country",
                    "Folk-Pop",
                    UNSURE_LABEL,
                ]
            ),
            encoding="utf-8",
        )
        self.tracks = [
            {
                "track_id": "T1",
                "name": "Rave Signal",
                "artist": "Charlotte de Witte",
                "album": "Apollo EP",
                "genre": "Electronic",
                "grouping": "",
                "favorited": True,
            },
            {
                "track_id": "T2",
                "name": "Apollo",
                "artist": "Charlotte de Witte feat. Someone",
                "album": "Apollo EP (Deluxe)",
                "genre": "Electronic",
                "grouping": "Old Tag",
                "favorited": True,
            },
            {
                "track_id": "T3",
                "name": "Stick Season",
                "artist": "Noah Kahan",
                "album": "Stick Season",
                "genre": "Alternative",
                "grouping": "",
                "favorited": True,
            },
            {
                "track_id": "T4",
                "name": "Last Night",
                "artist": "Morgan Wallen",
                "album": "One Thing at a Time",
                "genre": "Country",
                "grouping": "",
                "favorited": True,
            },
        ]
        self.tracks_path.write_text(json.dumps(self.tracks), encoding="utf-8")

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_cache_normalization_and_fallback(self) -> None:
        self.assertEqual(normalize_artist("Charlotte de Witte feat. Test"), "charlotte de witte")
        self.assertEqual(normalize_album("Apollo EP (Deluxe)"), "apollo ep")

        with SubgenreCache(self.cache_path) as cache:
            cache.put("Charlotte de Witte", "Apollo EP", "Hard Techno", "high", ["https://beatport.com/1"])
            # Exact release hit
            hit1 = cache.lookup("Charlotte de Witte feat. X", "Apollo EP (Deluxe)")
            self.assertIsNotNone(hit1)
            self.assertEqual(hit1.subgenre, "Hard Techno")

            # Artist-only fallback hit for a different album
            hit2 = cache.lookup("Charlotte de Witte", "Another Single")
            self.assertIsNotNone(hit2)
            self.assertEqual(hit2.subgenre, "Hard Techno")

            # Unsure / Review should not create an artist-level fallback
            cache.put("Unknown Artist", "Mystery EP", UNSURE_LABEL, "low", ["https://discogs.com/x"])
            self.assertIsNone(cache.lookup("Unknown Artist", "Different Release"))

    def test_classify_cli_chunk_cache_and_add_label(self) -> None:
        # First chunk should return up to 2 tracks
        chunk = cmd_next(
            self.tracks_path,
            self.assignments_path,
            self.labels_path,
            self.cache_path,
            chunk_size=2,
        )
        self.assertEqual([t["track_id"] for t in chunk], ["T1", "T2"])

        # Save only T1 (which caches Charlotte de Witte -> Hard Techno)
        chunk_file = self.root / "chunk.json"
        chunk_file.write_text(
            json.dumps(
                [
                    {
                        "track_id": "T1",
                        "name": "Rave Signal",
                        "artist": "Charlotte de Witte",
                        "subgenre": "Hard Techno",
                        "confidence": "high",
                        "sources": ["https://www.beatport.com/track/rave-signal/1"],
                    }
                ]
            ),
            encoding="utf-8",
        )
        cmd_save(chunk_file, self.tracks_path, self.assignments_path, self.labels_path, self.cache_path)

        # Next call should auto-resolve T2 from cache and emit T3, T4
        next_chunk = cmd_next(
            self.tracks_path,
            self.assignments_path,
            self.labels_path,
            self.cache_path,
            chunk_size=10,
        )
        self.assertEqual([t["track_id"] for t in next_chunk], ["T3", "T4"])

        status = cmd_status(self.tracks_path, self.assignments_path, self.labels_path, self.cache_path)
        self.assertEqual(status["already_assigned"], 2)
        self.assertEqual(status["remaining_uncached"], 2)

        # Adding a new label inserts before Unsure / Review and avoids duplicates
        labels = cmd_add_label("Indie Folk", self.labels_path)
        self.assertEqual(labels[-2:], ["Indie Folk", UNSURE_LABEL])
        labels_dup = cmd_add_label("indie folk", self.labels_path)
        self.assertEqual(labels_dup, labels)

    def test_validate_and_apply_dry_run(self) -> None:
        assignments = [
            {
                "track_id": "T1",
                "name": "Rave Signal",
                "artist": "Charlotte de Witte",
                "subgenre": "Hard Techno",
                "confidence": "high",
                "sources": ["https://beatport.com/1"],
            },
            {
                "track_id": "T3",
                "name": "Stick Season",
                "artist": "Noah Kahan",
                "subgenre": "Folk-Pop",
                "confidence": "high",
                "sources": ["https://allmusic.com/noah-kahan"],
            },
            {
                "track_id": "T4",
                "name": "Last Night",
                "artist": "Morgan Wallen",
                "subgenre": UNSURE_LABEL,
                "confidence": "low",
                "sources": ["https://discogs.com/mw"],
            },
        ]
        self.assignments_path.write_text(json.dumps(assignments), encoding="utf-8")

        report = validate_assignments(self.assignments_path, self.tracks_path, self.labels_path)
        self.assertTrue(report.ok)
        self.assertEqual(len(report.low_items), 1)
        self.assertEqual(len(report.unsure_items), 1)

        dry = apply_assignments(
            assignments_path=self.assignments_path,
            tracks_path=self.tracks_path,
            labels_path=self.labels_path,
            dry_run=True,
        )
        self.assertEqual(dry["total_assignments"], 3)
        self.assertIsNone(dry["playlist_folder"])
        self.assertEqual(set(dry["playlists_planned"].keys()), {"Folk-Pop", "Hard Techno"})
        self.assertEqual(dry["playlists_planned"]["Hard Techno"]["count"], 1)
        self.assertIsNone(dry["playlists_planned"]["Hard Techno"]["folder"])
        self.assertTrue(dry["playlists_planned"]["Hard Techno"]["description"])

    def test_validate_rejects_bad_label_and_unknown_track(self) -> None:
        bad = [
            {
                "track_id": "NOPE",
                "name": "X",
                "artist": "Y",
                "subgenre": "Not A Label",
                "confidence": "certain",
                "sources": [],
            }
        ]
        self.assignments_path.write_text(json.dumps(bad), encoding="utf-8")
        report = validate_assignments(self.assignments_path, self.tracks_path, self.labels_path)
        self.assertFalse(report.ok)
        self.assertGreaterEqual(len(report.errors), 3)

    def test_music_agent_cli_and_osascript_guard(self) -> None:
        import importlib.util
        import music_agent

        self.assertEqual(music_agent.main(["doctor"]), 0)
        self.assignments_path.write_text("[]", encoding="utf-8")
        self.assertEqual(
            music_agent.main(
                [
                    "validate",
                    "--assignments",
                    str(self.assignments_path),
                    "--tracks",
                    str(self.tracks_path),
                    "--labels",
                    str(self.labels_path),
                ]
            ),
            0,
        )

        guard_path = Path(__file__).resolve().parent.parent / ".agent" / "hooks" / "guard_osascript.py"
        spec = importlib.util.spec_from_file_location("guard_osascript", guard_path)
        assert spec is not None and spec.loader is not None
        guard = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(guard)

        blocked = guard.check_command('osascript -l JavaScript -e "m.delete(p)"')
        self.assertIsNotNone(blocked)
        self.assertEqual(blocked["decision"], "deny")

        self.assertIsNone(guard.check_command('osascript -l JavaScript -e "m.tracks()"'))
        self.assertIsNone(guard.check_command("python3 apply.py"))

    def test_run_pipeline_incremental_preview_and_apply(self) -> None:
        import contextlib
        import io
        from unittest import mock
        import music_agent

        with SubgenreCache(self.cache_path) as cache:
            cache.put(
                artist="Charlotte de Witte",
                album="Apollo",
                subgenre="Hard Techno",
                confidence="high",
                sources=["https://beatport.com/1"],
            )

        self.assignments_path.write_text("[]", encoding="utf-8")
        log_path = self.root / "apply_log.json"
        log_path.write_text(json.dumps({"timestamp": "2026-12-01T04:50:30+00:00"}), encoding="utf-8")

        new_track = [
            {
                "track_id": "T1",
                "name": "Rave Signal",
                "artist": "Charlotte de Witte",
                "album": "Apollo",
                "genre": "Electronic",
                "grouping": "",
                "favorited": True,
                "date_added": "2026-12-04T10:00:00.000Z",
            }
        ]

        buf = io.StringIO()
        with (
            mock.patch("export.export_tracks", return_value=new_track) as mock_export,
            mock.patch("apply.apply_assignments") as mock_apply,
            contextlib.redirect_stdout(buf),
        ):
            rc = music_agent.run_pipeline(
                tracks_path=self.tracks_path,
                assignments_path=self.assignments_path,
                labels_path=self.labels_path,
                cache_path=self.cache_path,
                log_path=log_path,
                preview_only=True,
            )

        self.assertEqual(rc, 0)
        mock_export.assert_called_once_with(output_path=self.tracks_path, unclassified_only=True)
        mock_apply.assert_not_called()
        out = buf.getvalue()
        self.assertIn("### Favourite Pipeline Preview", out)
        self.assertIn("- **Since**: `2026-12-", out)
        self.assertIn("- **New unclassified favourited tracks**: `1` (cache hits: `1`)", out)
        self.assertIn("- **Confidence**: `high=1`, `medium=0`, `low=0`, `unsure=0`", out)
        self.assertIn("| # | Artist | Track | Subgenre | Confidence | Library Added |", out)
        self.assertIn("| 1 | Charlotte de Witte | Rave Signal | Hard Techno | `high` | 2026-12-04 |", out)

        # Auto-approve with skip_export=True reuses tracks.json and applies only T1
        self.tracks_path.write_text(json.dumps(new_track), encoding="utf-8")
        with (
            mock.patch("export.export_tracks") as mock_export_skip,
            mock.patch("apply.apply_assignments") as mock_apply,
            contextlib.redirect_stdout(io.StringIO()),
        ):
            rc = music_agent.run_pipeline(
                tracks_path=self.tracks_path,
                assignments_path=self.assignments_path,
                labels_path=self.labels_path,
                cache_path=self.cache_path,
                log_path=log_path,
                auto_approve=True,
                skip_export=True,
            )
        self.assertEqual(rc, 0)
        mock_export_skip.assert_not_called()
        mock_apply.assert_called_once()
        self.assertEqual(mock_apply.call_args.kwargs["track_ids"], {"T1"})

    def test_run_pipeline_stops_when_uncached(self) -> None:
        import contextlib
        import io
        from unittest import mock
        import music_agent

        self.assignments_path.write_text("[]", encoding="utf-8")
        log_path = self.root / "apply_log.json"
        uncached_track = [
            {
                "track_id": "T99",
                "name": "Brand New",
                "artist": "Unknown Artist",
                "album": "Single",
                "genre": "",
                "grouping": "",
                "favorited": True,
            }
        ]
        buf = io.StringIO()
        with (
            mock.patch("export.export_tracks", return_value=uncached_track),
            contextlib.redirect_stdout(buf),
        ):
            rc = music_agent.run_pipeline(
                tracks_path=self.tracks_path,
                assignments_path=self.assignments_path,
                labels_path=self.labels_path,
                cache_path=self.cache_path,
                log_path=log_path,
                preview_only=True,
            )
        self.assertEqual(rc, 1)
        out = buf.getvalue()
        self.assertIn("Uncached tracks requiring web-evidence classification (1):", out)
        self.assertIn('"track_id": "T99"', out)


if __name__ == "__main__":
    unittest.main()
