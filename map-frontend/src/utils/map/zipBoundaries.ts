// A regional center polygon layer is not a ZIP layer, even when the filename matches.
const zipKeys = [
  'zip', 'zipcode', 'ZIP', 'ZIP_CODE', 'ZIPCODE',
  'ZCTA5CE20', 'ZCTA5CE10', 'ZCTA5CE', 'ZCTA5', 'GEOID20', 'GEOID10', 'GEOID',
  'POSTAL', 'POSTCODE', 'POSTALCODE', 'NAME', 'Name', 'name',
];

export function normalizeZip(value: unknown): string | null {
  const code = typeof value === 'number' && Number.isInteger(value)
    ? String(value).padStart(5, '0')
    : typeof value === 'string' ? value.trim() : '';
  return /^\d{5}$/.test(code) && code !== '00000' ? code : null;
}

export function parseZipBoundaries(data: any) {
  if (data?.type !== 'FeatureCollection' || !Array.isArray(data.features) ||
      !data.features.length || !data.features.every((f: any) =>
        f?.type === 'Feature' && ['Polygon', 'MultiPolygon'].includes(f.geometry?.type) &&
        Array.isArray(f.geometry.coordinates) && f.geometry.coordinates.length)) {
    throw new Error('Expected a nonempty ZIP polygon collection');
  }
  const key = zipKeys.find(k => data.features.every((f: any) => normalizeZip(f.properties?.[k])));
  if (!key) throw new Error('No consistent ZIP property');
  return {
    type: 'FeatureCollection',
    features: data.features.map((feature: any) => ({
      ...feature,
      properties: { ...feature.properties, _zipId: normalizeZip(feature.properties[key]) },
    })),
  };
}
