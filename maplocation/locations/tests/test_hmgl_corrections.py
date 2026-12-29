from django.test import SimpleTestCase

from locations.hmgl_corrections import ACHIEVABLE_ID, CLINIC_URL, NEW_OFFICE, OLD_DESCRIPTION, OLD_URL, public_location
from locations.models import HMGLLocation
from locations.serializers import (
    HMGLLocationGeoJSONSerializer,
    HMGLLocationListSerializer,
    HMGLLocationSerializer,
)


class HMGLOfficeCorrectionTests(SimpleTestCase):
    def setUp(self):
        self.old = HMGLLocation(
            location_id=ACHIEVABLE_ID,
            address1="5901 GREEN VALLEY CIRCLE STE. 405",
            address2="",
            city="CULVER CITY",
            state="CA",
            zip="90230",
            latitude=33.98359,
            longitude=-118.390056,
            phones="(424) 266-7474",
            organization="CHDP",
            description_html=OLD_DESCRIPTION,
            url=OLD_URL,
            tags=[{"tagID": 44238}, {"tagID": 44754}],
            tag_types=[{"tagTypeID": 10}, {"tagTypeID": 23}],
        )

    def test_read_time_correction_does_not_mutate_source(self):
        corrected = public_location(self.old)
        for field, value in NEW_OFFICE.items():
            self.assertEqual(getattr(corrected, field), value)
        self.assertEqual(self.old.city, "CULVER CITY")
        self.assertEqual(corrected.primary_phone, "(424) 266-7474")

    def test_all_public_serializers_agree(self):
        detail = HMGLLocationSerializer(self.old).data
        listing = HMGLLocationListSerializer(self.old).data
        feature = HMGLLocationGeoJSONSerializer(self.old).data
        self.assertEqual(detail["full_address"], listing["full_address"])
        self.assertEqual(detail["full_address"], feature["properties"]["address"])
        self.assertIn("200 Corporate Pointe, Suite 50, Culver City", detail["full_address"])
        self.assertEqual(detail["zip"], "90230")
        self.assertEqual(detail["url"], CLINIC_URL)
        self.assertEqual(detail["organization"], "Achievable Health")
        self.assertNotIn("CHDP", detail["description_html"])
        self.assertEqual(detail["tags"], [{"tagID": 44754}])
        self.assertEqual(detail["tag_types"], [{"tagTypeID": 23}])
        self.assertEqual(feature["geometry"]["coordinates"], [-118.38294848, 33.98799236])

    def test_override_only_matches_target_with_stale_address(self):
        self.old.location_id += 1
        self.assertEqual(public_location(self.old).address1, self.old.address1)
        self.old.location_id = ACHIEVABLE_ID
        self.old.address1 = "New upstream address"
        self.assertEqual(public_location(self.old).address1, self.old.address1)


class WFRECOfficeTests(SimpleTestCase):
    def setUp(self):
        self.old = HMGLLocation(
            location_id=3174823, name="WFREC", address1="5901 Green Valley Circle",
            address2="Suite #320", city="Culver City", state="CA", zip="90230",
            latitude=33.98359, longitude=-118.390056, distance_miles=8.5,
            phones="310-258-4063",
        )

    def test_serializers_share_office_but_keep_warmline(self):
        detail = HMGLLocationSerializer(self.old).data
        listing = HMGLLocationListSerializer(self.old).data
        feature = HMGLLocationGeoJSONSerializer(self.old).data
        self.assertEqual(detail["full_address"], "777 S. Aviation Boulevard, Suite 105, El Segundo, CA, 90245")
        self.assertEqual(detail["full_address"], listing["full_address"])
        self.assertEqual(detail["full_address"], feature["properties"]["address"])
        self.assertEqual(feature["geometry"]["coordinates"], [-118.3791268, 33.9060162])
        self.assertEqual(feature["properties"]["phone"], "310-258-4063")
        self.assertEqual(detail["name"], "WFREC")
        self.assertIsNone(detail["distance"])
        self.assertEqual(self.old.address2, "Suite #320")
        self.assertEqual(self.old.distance_miles, 8.5)

    def test_no_override_after_any_guard_changes(self):
        for field, value in (
            ("address1", "777 S. Aviation Boulevard"), ("address2", "Suite #321"),
            ("address2", None), ("city", "El Segundo"), ("location_id", 3174824),
        ):
            with self.subTest(field=field):
                original = getattr(self.old, field)
                setattr(self.old, field, value)
                self.assertIs(public_location(self.old), self.old)
                setattr(self.old, field, original)
