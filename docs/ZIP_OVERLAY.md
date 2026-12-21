# Optional LA County ZIP display layer

The map expects a WGS84 GeoJSON FeatureCollection of polygons or multipolygons with a common five-digit ZIP property. The old setup notes give a local filename without an upstream source. The similarly named JavaScript file contains seven regional center features and cannot supply ZIP geometry.

The proposed replacement uses 2020 Census ZIP Code Tabulation Areas (ZCTAs) from the 2023 cartographic boundary release. These approximate ZIP areas for display. They cannot determine USPS delivery routes, eligibility or regional center assignments. The map uses the regional center API for assignments and leaves missing assignments unassigned.

## Generate before building

Download both unmodified U.S. Census Bureau archives into the same directory.

- [ZCTA boundaries at 1:500,000](https://www2.census.gov/geo/tiger/GENZ2023/shp/cb_2023_us_zcta520_500k.zip)
- [County boundaries at 1:500,000](https://www2.census.gov/geo/tiger/GENZ2023/shp/cb_2023_us_county_500k.zip)

From the repository root, use Python 3.11+ and GDAL with GEOS support.

```sh
python3 scripts/build_zip_overlay.py /path/to/archives
cd map-frontend
npm test -- --run zipBoundaries
npm run build
```

The generator clips ZCTAs to county GEOID 06037, preserves ZCTA5CE20 strings, sorts features and records both archive SHA-256 values in the collection. Review the output at `map-frontend/src/assets/all-zip-codes-los-angeles.geojson` before committing. Check coverage, coastal and county-edge polygons, and labels for 90012, 90245 and 91101. The published Cloud network denied Census downloads during this investigation. The full generation and geographic review remain outstanding.

When the file is absent the overlay loader can still use an installation-provided `/api/la-zip-codes/` endpoint. This checkout has no such endpoint. Invalid or missing data leaves only the optional overlay unavailable.
