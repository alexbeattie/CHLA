from django.contrib.gis.geos import Point
from django.db import migrations


def move_westside_office(apps, schema_editor):
    # Address and pin from https://westsiderc.org/wrcs-new-home/.
    center = apps.get_model("locations", "RegionalCenter")
    lat, lng = 33.9060162, -118.3791268
    center.objects.using(schema_editor.connection.alias).filter(
        regional_center__iexact="Westside Regional Center",
        address__istartswith="5901 Green Valley Circle",
        city__iexact="Culver City",
        zip_code="90230",
    ).update(
        address="777 S. Aviation Boulevard",
        suite="105",
        city="El Segundo",
        zip_code="90245",
        latitude=lat,
        longitude=lng,
        location=Point(lng, lat, srid=4326),
        location_name="El Segundo Main",
        location_coordinates=(
            f"777 S. Aviation Boulevard, Suite 105\nEl Segundo 90245\n({lat}, {lng})"
        ),
    )


class Migration(migrations.Migration):
    dependencies = [("locations", "0032_add_embedding_field")]

    # Rolling back application code must not send users to the closed office.
    operations = [migrations.RunPython(move_westside_office, migrations.RunPython.noop)]
