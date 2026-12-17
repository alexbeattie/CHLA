from django.contrib.gis.geos import Point
from django.db import migrations


def refresh_offices(apps, schema_editor):
    center = apps.get_model("locations", "RegionalCenter")
    offices = center.objects.using(schema_editor.connection.alias)

    def update(name, old_address, old_zip, address, suite, city, zip_code, lat,
               lng, *, location_name=None, telephone=None, additional_filters=None):
        # Match the previously published office, not other or already-updated locations.
        fields = {
            "address": address,
            "suite": suite,
            "city": city,
            "zip_code": zip_code,
            "latitude": lat,
            "longitude": lng,
            "location": Point(lng, lat, srid=4326),
            "location_coordinates": (
                f"{address + ', Suite ' + suite if suite else address}\n"
                f"{city} {zip_code}\n({lat}, {lng})"
            ),
        }
        if location_name is not None:
            fields["location_name"] = location_name
        if telephone is not None:
            fields["telephone"] = telephone

        offices.filter(
            regional_center__iexact=name,
            address__istartswith=old_address,
            zip_code=old_zip,
            **(additional_filters or {}),
        ).update(**fields)

    # https://www.elarc.org/About-Us/Contact-Us (visitor ZIP, not the mailing ZIP)
    update(
        "Eastern Los Angeles Regional Center", "1000 South Fremont", "91802",
        "1000 South Fremont Avenue", None, "Alhambra", "91803", 34.080352, -118.151849,
    )
    # https://lanterman.org/about-lanterman/contact-us/
    update(
        "Frank D. Lanterman Regional Center", "3303 Wilshire", "90010",
        "3303 Wilshire Boulevard, First Floor", None, "Los Angeles", "90010",
        34.061772, -118.294495, additional_filters={"suite__icontains": "700"},
    )
    # https://www.harborrc.org/who-we-are/locations-hours/ (main visitor address;
    # 21231 remains valid for deliveries). Pin: Esri World Geocoder PointAddress.
    update(
        "Harbor Regional Center", "21231 Hawthorne", "90503",
        "21309 Hawthorne Boulevard", None, "Torrance", "90503", 33.8357291, -118.3563558,
        telephone="(310) 543-0100",
    )
    # https://www.nlacrc.org/about-us/contact-us/ (main office); pin: 211 LA and Esri.
    update(
        "North Los Angeles County Regional Center", "15400 Sherman", "91406",
        "9200 Oakdale Avenue", "100", "Chatsworth", "91311", 34.2386638, -118.565973,
        location_name="Chatsworth Main",
    )


class Migration(migrations.Migration):
    dependencies = [("locations", "0033_move_westside_regional_center")]

    # Application rollback should not restore outdated office contact data.
    operations = [migrations.RunPython(refresh_offices, migrations.RunPython.noop)]
