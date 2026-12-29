from importlib import import_module
from unittest.mock import MagicMock, Mock, patch

from django.db import ProgrammingError
from django.test import SimpleTestCase

seed = import_module("locations.migrations.0035_add_verified_la_recreation_resources")


class RecreationSeedTests(SimpleTestCase):
    def test_match_uses_normalized_site_and_preserves_other_campus(self):
        _, glendale, van_nuys = seed.RESOURCES
        for name, phone in (("S.A.I. Connections", ""), ("Updated program", "+1 (818) 822-8396")):
            candidate = (name, "1754 VICTORY BOULEVARD, Suite 1", phone)
            self.assertTrue(seed.matches_site(glendale, *candidate))
            self.assertFalse(seed.matches_site(van_nuys, *candidate))
        self.assertFalse(seed.matches_site(glendale, "Other", "1754 Victory Blvd", "123"))

    def test_repeated_runs_use_same_ids_and_skip_curated_sites(self):
        apps = Mock()
        manager = apps.get_model.return_value.objects.using.return_value
        existing = [("Swim SCAAPE", "11172 Lucerne Avenue", "")]
        with patch.object(seed, "directory_sites", return_value=existing):
            for _ in range(2):
                seed.add_resources(apps, Mock())
        entries = [call.kwargs for call in manager.get_or_create.call_args_list]
        self.assertEqual(len(entries), 4)
        self.assertEqual(entries[:2], entries[2:])
        self.assertNotEqual(entries[0]["id"], entries[1]["id"])
        for entry in entries:
            fields = entry["defaults"]
            self.assertTrue(fields["name"].startswith("SAI Connections"))
            self.assertEqual(fields["email"], "hello@sai-connections.com")
            self.assertEqual(fields["location"].coords, (float(fields["longitude"]), float(fields["latitude"])))
            self.assertFalse(fields["therapy_types"])
            self.assertFalse(fields["diagnoses_treated"])

    def test_transition_age_is_scoped_to_van_nuys_coaching(self):
        swim, glendale, van_nuys = seed.RESOURCES
        self.assertEqual(swim["website"], "https://www.swimscaape.com/locations--maps.html")
        self.assertEqual(glendale["ages"], ["Children"])
        self.assertEqual(van_nuys["ages"], ["Adults", "Transition coaching: 13 through young adulthood"])
        self.assertIn("focus on adults", van_nuys["description"])
        self.assertIn("Transition coaching serves ages 13", van_nuys["description"])

    def test_street_and_phone_boundaries(self):
        swim, glendale, van_nuys = seed.RESOURCES
        self.assertTrue(seed.matches_site(swim, "Swim SCAAPE", "11172 Lucerne Avenue #2", None))
        self.assertTrue(seed.matches_site(glendale, "Program", "1754 Victory Blvd. Glendale CA", "(818) 822-8396"))
        self.assertFalse(seed.matches_site(glendale, "Program", "1754 Victory Blvd", "81882283967"))
        for address in ("1754 Victory BlvdExtension", "17540 Victory Blvd", "1754 Victory Road"):
            self.assertFalse(seed.matches_site(glendale, "SAI Connections", address, "8188228396"))
        candidate = ("SAI Connections — Glendale", None, "818-822-8396")
        self.assertTrue(seed.matches_site(glendale, *candidate))
        self.assertFalse(seed.matches_site(van_nuys, *candidate))

    def test_external_check_must_finish_before_any_creation(self):
        apps = Mock()
        manager = apps.get_model.return_value.objects.using.return_value
        manager.values_list.return_value.iterator.return_value = iter(())
        editor = MagicMock()
        cursor = editor.connection.cursor.return_value.__enter__.return_value
        cursor.fetchone.side_effect = [("hmgl",), (False,)]
        cursor.execute.side_effect = [None, None, ProgrammingError("permission denied")]
        with self.assertRaisesRegex(RuntimeError, "0035 duplicate check failed"):
            seed.add_resources(apps, editor)
        manager.get_or_create.assert_not_called()

    def test_only_absent_schema_skips_external_check(self):
        connection = MagicMock()
        cursor = connection.cursor.return_value.__enter__.return_value
        cursor.fetchone.return_value = (None,)
        self.assertEqual(list(seed.hmgl_sites(connection)), [])
        cursor.execute.assert_called_once_with("SELECT to_regnamespace('hmgl')")

        cursor.fetchone.side_effect = [("hmgl",), (True,)]
        with self.assertRaisesRegex(RuntimeError, "active row security"):
            list(seed.hmgl_sites(connection))
