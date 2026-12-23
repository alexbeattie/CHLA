"""Generate the optional LA County ZCTA display layer from matching Census archives."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory


ASSET = Path(__file__).resolve().parents[1] / "map-frontend/src/assets/all-zip-codes-los-angeles.geojson"
SOURCE = "https://www2.census.gov/geo/tiger/GENZ2023/shp/"


def generate(directory):
    zctas = directory / "cb_2023_us_zcta520_500k.zip"
    counties = directory / "cb_2023_us_county_500k.zip"
    provenance = {}
    for path in (zctas, counties):
        with path.open("rb") as archive:
            provenance[SOURCE + path.name] = hashlib.file_digest(archive, "sha256").hexdigest()

    with TemporaryDirectory() as tmp:
        clipped = Path(tmp) / "clipped.geojson"
        subprocess.run([
            "ogr2ogr", "-f", "GeoJSON", str(clipped), f"/vsizip/{zctas.resolve()}",
            "-clipsrc", f"/vsizip/{counties.resolve()}", "-clipsrcwhere", "GEOID = '06037'",
            "-select", "ZCTA5CE20", "-t_srs", "EPSG:4326", "-lco", "RFC7946=YES",
            "-nlt", "PROMOTE_TO_MULTI", "-makevalid",
        ], check=True)
        features = json.loads(clipped.read_text())["features"]

    codes = set()
    for feature in features:
        code = feature["properties"]["ZCTA5CE20"]
        if not re.fullmatch(r"[0-9]{5}", code) or code in codes:
            raise ValueError(f"Invalid or duplicate ZCTA {code}")
        geometry = feature["geometry"]
        if geometry["type"] not in ("Polygon", "MultiPolygon") or not geometry["coordinates"]:
            raise ValueError(f"Missing polygon for {code}")
        codes.add(code)
    if not {"90012", "91101", "90245"} <= codes:
        raise ValueError("Expected LA County ZCTAs missing")
    return {
        "type": "FeatureCollection",
        "source_sha256": provenance,
        "features": sorted(features, key=lambda f: f["properties"]["ZCTA5CE20"]),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="Directory containing both Census ZIP archives")
    layer = generate(parser.parse_args().directory)
    ASSET.write_text(json.dumps(layer, separators=(",", ":")) + "\n")
    print(f"Wrote {len(layer['features'])} ZCTAs to {ASSET}")
