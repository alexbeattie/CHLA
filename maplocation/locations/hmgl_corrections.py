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


# https://www.wfrec.org/contact — separate listing and warmline. Only the
# physical address and building pin are shared with migration 0033.
WFREC_ID = 3174823
WFREC_OLD = {
    "address1": "5901 Green Valley Circle",
    "address2": "Suite #320",
    "city": "Culver City",
}
WFREC_OFFICE = {
    "address1": "777 S. Aviation Boulevard",
    "address2": "Suite 105",
    "city": "El Segundo",
    "zip": "90245",
    "latitude": 33.9060162,
    "longitude": -118.3791268,
}
STALE_WFREC = Q(location_id=WFREC_ID, **{
    f"{key}__iexact": value for key, value in WFREC_OLD.items()
})
MOVES = ((STALE_OFFICE, NEW_OFFICE), (STALE_WFREC, WFREC_OFFICE))


def public_location(obj):
    if obj.location_id == WFREC_ID and all(
        (getattr(obj, key) or "").lower() == value.lower()
        for key, value in WFREC_OLD.items()
    ):
        corrected = copy(obj)
        for field, value in WFREC_OFFICE.items():
            setattr(corrected, field, value)
        corrected.geom = Point(corrected.longitude, corrected.latitude, srid=4326)
        corrected.distance_miles = None  # Stored distance refers to the former office.
        return corrected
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
        f"public_{field}": Case(
            *(When(guard, then=Value(office[field])) for guard, office in MOVES if field in office),
            default=F(field), output_field=TextField(),
        )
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
    # Keep the ordinary spatial predicate on the indexed source geometry.
    candidates = Q(geom__isnull=False, geom__dwithin=(center, radius_degrees))
    overrides = []
    for guard, office in MOVES:
        point = Point(office["longitude"], office["latitude"], srid=4326)
        candidates &= ~guard
        if point.distance(center) <= radius_degrees:
            candidates |= guard
        overrides.append(When(guard, then=Value(point, output_field=PointField(srid=4326))))
    return queryset.filter(candidates).alias(public_geom=Case(
        *overrides, default=F("geom"), output_field=PointField(srid=4326),
    ))
