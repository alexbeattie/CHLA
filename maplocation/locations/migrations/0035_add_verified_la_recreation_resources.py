import re
import uuid
from decimal import Decimal

from django.contrib.gis.geos import Point
from django.db import DatabaseError, migrations


# Sources: provider websites and their linked Google Maps address markers,
# verified 2026-12-17. Pins are not independently confirmed entrances.
RESOURCES = (
    {
        "key": "swimscaape-lucerne",
        "name": "SwimSCAAPE — Lucerne Avenue",
        "ages": [],
        "brand_keys": ("swimscaape",),
        "address": "11172 Lucerne Ave, Los Angeles, CA 90230",
        "phone": "323-622-9468",
        "website": "https://www.swimscaape.com/locations--maps.html",
        "description": (
            "Adaptive swim lessons. Check the provider's website for current enrollment, "
            "location details, and fees. The map pin is approximate."
        ),
        "lat": "34.00080750",
        "lng": "-118.40185870",
    },
    {
        "key": "sai-connections-glendale",
        "name": "SAI Connections — Glendale",
        "ages": ["Children"],
        "email": "hello@sai-connections.com",
        "brand_keys": ("saiconnections",),
        "address": "1754 Victory Blvd, Glendale, CA 91201",
        "phone": "818-822-8396",
        "website": "https://sai-connections.com/glendale/",
        "description": (
            "Nonclinical educational, social, and recreational programs for children. "
            "Contact the provider for current program details. The map pin is approximate."
        ),
        "lat": "34.16229980",
        "lng": "-118.30217980",
    },
    {
        "key": "sai-connections-van-nuys",
        "name": "SAI Connections — Van Nuys",
        # https://sai-connections.com/transition-to-adulthood/
        "ages": ["Adults", "Transition coaching: 13 through young adulthood"],
        "email": "hello@sai-connections.com",
        "brand_keys": ("saiconnections",),
        "address": "6614 Van Nuys Blvd, Van Nuys, CA 91405",
        "phone": "818-822-8396",
        "website": "https://sai-connections.com/van-nuys/",
        "description": (
            "Nonclinical educational, social and recreational programs focus on adults. "
            "Transition coaching serves ages 13 through young adulthood. "
            "Contact the provider for current program details. The map pin is approximate."
        ),
        "lat": "34.19110460",
        "lng": "-118.44854730",
    },
)


def compact(value):
    return re.sub(r"[^a-z0-9]+", "", (value or "").lower())


def street_key(value):
    # Compare through the complete street suffix, allowing a trailing unit,
    # locality or postal code without requiring comma-separated input.
    street = (value or "").strip().lower()
    street = re.sub(r"\bavenue\b", "ave", street)
    street = re.sub(r"\bboulevard\b", "blvd", street)
    match = re.match(r"^(\d+\s+[^,]+?\s+(?:ave|blvd))\b", street)
    return compact(match[1]) if match else None


def matches_site(row, name, address, phone):
    # A shared switchboard alone cannot identify a campus.
    normalized = compact(name)
    brand = any(key in normalized for key in row["brand_keys"])
    same_street = street_key(address) == street_key(row["address"])
    same_phone = any(
        re.sub(r"\D", "", number)[-10:] == compact(row["phone"])
        for number in re.findall(r"(?<!\d)(?:1[ .()-]*)?\d{3}[ .()-]*\d{3}[ .-]*\d{4}(?!\d)", phone or "")
    )
    if compact(row["name"]) == normalized or (same_street and (brand or same_phone)):
        return True
    if brand and same_phone and not compact(address):
        # A named campus without a street must not hide its sibling.
        campuses = [site for site in RESOURCES if compact(site["name"]) in normalized]
        return not campuses or row in campuses
    return False


def hmgl_sites(connection):
    # An absent external schema is normal in a fresh installation. Once the
    # schema exists, a missing view or incomplete access must stop the seed.
    try:
        with connection.cursor() as cursor:
            cursor.execute("SELECT to_regnamespace('hmgl')")
            if cursor.fetchone()[0] is None:
                return
            cursor.execute("SELECT row_security_active('hmgl.location'::regclass)")
            if cursor.fetchone()[0]:
                raise RuntimeError("0035 cannot check all hmgl.location rows with active row security")
            cursor.execute("""
                SELECT concat_ws(' ', name, organization), address1,
                       concat_ws(' ', phones, array_to_string(phone_list, ' '))
                FROM hmgl.location
            """)
            yield from cursor
    except DatabaseError as exc:
        raise RuntimeError(
            "0035 duplicate check failed. Verify hmgl.location, schema USAGE and "
            "SELECT on name, organization, address1, phones and phone_list."
        ) from exc


def directory_sites(apps, connection):
    for model in ("ProviderV2", "Location"):
        sites = apps.get_model("locations", model).objects.using(connection.alias)
        yield from sites.values_list("name", "address", "phone").iterator()
    yield from hmgl_sites(connection)


def add_resources(apps, schema_editor):
    providers = apps.get_model("locations", "ProviderV2").objects.using(
        schema_editor.connection.alias
    )
    missing = list(RESOURCES)
    for site in directory_sites(apps, schema_editor.connection):
        missing = [row for row in missing if not matches_site(row, *site)]
        if not missing:
            return
    for row in missing:
        lat, lng = Decimal(row["lat"]), Decimal(row["lng"])
        providers.get_or_create(
            id=uuid.uuid5(uuid.NAMESPACE_URL, "https://kinddhelp.org/resources/" + row["key"]),
            defaults={
                "name": row["name"],
                "type": "Adaptive recreation",
                "address": row["address"],
                "phone": row["phone"],
                "website": row["website"],
                "email": row.get("email"),
                "age_groups": row["ages"],
                "diagnoses_treated": [],
                "therapy_types": [],
                "description": row["description"],
                "latitude": lat,
                "longitude": lng,
                "location": Point(float(lng), float(lat), srid=4326),
            },
        )


class Migration(migrations.Migration):
    dependencies = [("locations", "0034_refresh_la_regional_center_contacts")]

    # Do not delete listings that may have acquired verified edits on app rollback.
    operations = [migrations.RunPython(add_resources, migrations.RunPython.noop)]
