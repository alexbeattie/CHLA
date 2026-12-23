import { describe, expect, it } from 'vitest';
import { normalizeZip, parseZipBoundaries } from '@/utils/map/zipBoundaries';

// Minimal unit fixture only. Never used as map data.
const collection = (...rows: object[]) => ({
  type: 'FeatureCollection',
  features: rows.map(properties => ({
    type: 'Feature', properties,
    geometry: { type: 'Polygon', coordinates: [[[0, 0], [0, 1], [1, 0], [0, 0]]] },
  })),
});

describe('ZIP overlay', () => {
  it('selects Census 2020 keys over missing or partial earlier keys', () => {
    const data = collection({ zip: '90001', ZCTA5CE20: '90012' }, { ZCTA5CE20: '90013' });
    const normalized = parseZipBoundaries(data);
    expect(normalized.features.map((f: any) => f.properties._zipId)).toEqual(['90012', '90013']);
    expect(normalized.features[0].geometry).toEqual(data.features[0].geometry);
  });

  it('supports numeric ZIPs and legacy Census keys', () => {
    expect(normalizeZip(1234)).toBe('01234');
    expect(parseZipBoundaries(collection({ ZCTA5CE10: ' 90012 ' })).features[0].properties._zipId)
      .toBe('90012');
  });

  it.each([collection(), collection({ REGIONALCENTER: 'Test' }), collection({ ZIP: null }),
    collection({ zip: '00000' }), collection({ ZIP: '90012' }, { ZIP: 'invalid' }),
    { type: 'FeatureCollection', features: [{ properties: { ZIP: '90012' } }] },
  ])('rejects missing, non-ZIP and incomplete layers', data => {
    expect(() => parseZipBoundaries(data)).toThrow();
  });
});
