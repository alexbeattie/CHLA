import { afterEach, expect, it, vi } from 'vitest';
import { geocodeZipCode } from '@/utils/map/geocoding';

afterEach(() => vi.unstubAllGlobals());

it('requests a postcode and preserves longitude/latitude order', async () => {
  const request = vi.fn().mockResolvedValue({
    json: async () => ({ features: [{ text: '90012', center: [-118.24, 34.05] }] }),
  });
  vi.stubGlobal('fetch', request);
  const result = await geocodeZipCode('90012', 'test-token');
  expect(new URL(request.mock.calls[0][0]).searchParams.get('types')).toBe('postcode');
  expect(result).toMatchObject({ lng: -118.24, lat: 34.05 });
});

it.each([
  { text: '90013', center: [-118.24, 34.05] },
  { text: '90012', center: [null, 34.05] },
  { text: '90012', center: [] },
])('rejects fuzzy or malformed Mapbox results', async feature => {
  vi.stubGlobal('fetch', async () => ({ json: async () => ({ features: [feature] }) }));
  expect(await geocodeZipCode('90012', 'test-token')).toBeNull();
});
