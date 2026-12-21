"""KiNDD read-only corrections for stale externally managed HMGL data."""
from copy import copy

from django.contrib.gis.db.models import PointField
from django.contrib.gis.geos import Point
from django.db.models import Case, F, Func, JSONField, Q, TextField, Value, When
from django.db.models.expressions import RawSQL


# https://achievablehealth.org/about-us/our-location/
# LA County CAMS Address Points, exact Unit 50; address point, not an entrance.
# https://arcgis.gis.lacounty.gov/arcgis/rest/services/DRP/GISNET_Public/MapServer/402
ACHIEVABLE_ID = 3180727
OLD_ADDRESS = "5901 GREEN VALLEY CIRCLE STE. 405"
OLD_DESCRIPTION = "This is a CHDP-approved Rural Health Clinic. This practice is accepting new CHDP referrals."
CLINIC_URL = "https://achievablehealth.org/about-us/our-location/"
OLD_URL = "http://www.publichealth.lacounty.gov/cms/chdp.htm"
CURRENT_DESCRIPTION = "Achievable Health provides primary care for people with intellectual and developmental disabilities and their families. Call the health center for appointments."
NEW_OFFICE = {
    "name": "Achievable Health",
    "address1": "200 Corporate Pointe",
    "address2": "Suite 50",
    "city": "Culver City",
    "zip": "90230",
    "latitude": 33.98799236,
    "longitude": -118.38294848,
}
STALE_OFFICE = Q(location_id=ACHIEVABLE_ID, address1__iexact=OLD_ADDRESS)


def public_location(obj):
    if obj.location_id != ACHIEVABLE_ID:
        return obj
    corrected = copy(obj)
    if (obj.address1 or "").lower() == OLD_ADDRESS.lower():
        for field, value in NEW_OFFICE.items():
            setattr(corrected, field, value)
    if obj.organization == "CHDP":
        corrected.organization = "Achievable Health"
    if obj.description_html == OLD_DESCRIPTION:
        corrected.description_html = CURRENT_DESCRIPTION
    if obj.url == OLD_URL:
        corrected.url = CLINIC_URL
    if obj.tags:
        corrected.tags = [tag for tag in obj.tags if not isinstance(tag, dict) or tag.get("tagID") != 44238]
    if obj.tag_types:
        corrected.tag_types = [
            tag for tag in obj.tag_types if not isinstance(tag, dict) or tag.get("tagTypeID") != 10
        ]
    return corrected


def public_addresses(queryset):
    return queryset.alias(**{
        f"public_{field}": Case(When(STALE_OFFICE, then=Value(NEW_OFFICE[field])), default=F(field), output_field=TextField())
        for field in ("name", "address1", "city", "zip")
    }, public_organization=Case(
        When(Q(location_id=ACHIEVABLE_ID, organization="CHDP"), then=Value("Achievable Health")),
        default=F("organization"), output_field=TextField(),
    ), public_description=Case(
        When(Q(location_id=ACHIEVABLE_ID, description_html=OLD_DESCRIPTION), then=Value(CURRENT_DESCRIPTION)),
        default=F("description_html"), output_field=TextField(),
    ), public_tags=Case(
        When(
            Q(location_id=ACHIEVABLE_ID, tags__isnull=False),
            then=Func(
                F("tags"),
                RawSQL("%s::jsonpath", ('$[*] ? (@.tagID != 44238 || !exists(@.tagID))',)),
                function="jsonb_path_query_array",
                output_field=JSONField(),
            ),
        ),
        default=F("tags"), output_field=JSONField(),
    ))


def nearby_public_locations(queryset, center, radius_degrees):
    point = Point(NEW_OFFICE["longitude"], NEW_OFFICE["latitude"], srid=4326)
    # Leave the ordinary spatial predicate on the indexed source geometry.
    candidates = Q(geom__isnull=False, geom__dwithin=(center, radius_degrees)) & ~STALE_OFFICE
    if point.distance(center) <= radius_degrees:
        candidates |= STALE_OFFICE
    return queryset.filter(candidates).alias(public_geom=Case(
        When(STALE_OFFICE, then=Value(point, output_field=PointField(srid=4326))),
        default=F("geom"),
        output_field=PointField(srid=4326),
    ))
