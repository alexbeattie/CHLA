import { flushPromises, mount } from '@vue/test-utils';
import { createI18n } from 'vue-i18n';
import { createMemoryHistory, createRouter } from 'vue-router';
import { afterEach, describe, expect, it, vi } from 'vitest';
import RegionalCenterView from '@/views/RegionalCenterView.vue';
import { REGIONAL_CENTERS } from '@/data/regionalCenters';
import en from '@/i18n/locales/en.json';
import es from '@/i18n/locales/es.json';

vi.mock('@/composables/useSeo', () => ({ useSeo: vi.fn() }));
afterEach(() => vi.unstubAllGlobals());

const links = {
  westside: 'https://westsiderc.org/intake/intake-process-birth-to-3/',
  harbor: 'https://www.harborrc.org/services/apply-for-services/',
  'eastern-la': 'https://www.elarc.org/People-We-Serve/Apply-for-Services/Early-Start-Ages-birth-to-three',
  'north-la-county': 'https://www.nlacrc.org/consumers-families/early-start/eligibility/',
  'south-central-la': 'https://sclarc.org/our-services/apply-for-0-3-years.php',
  lanterman: 'https://lanterman.org/getting-started/',
  'san-gabriel-pomona': 'https://www.sgprc.org/individuals-and-families/admissions-assessment/early-start-intake-children-under-the-age-of-3/',
};

describe.each(['en', 'es'])('Regional center first steps in %s', locale => {
  it.each(Object.entries(links))('shows the correct intake path on %s', async (slug, url) => {
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue({ json: async () => ({ results: [] }) }));
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [{ path: '/regional-centers/:slug', component: RegionalCenterView }],
    });
    await router.push('/regional-centers/' + slug);
    const wrapper = mount(RegionalCenterView, {
      global: {
        plugins: [router, createI18n({ legacy: false, locale, messages: { en, es } })],
        stubs: { RouterLink: true },
      },
    });
    await flushPromises();
    expect(Object.keys(REGIONAL_CENTERS).sort()).toEqual(Object.keys(links).sort());
    expect(wrapper.findAll('.early-start a').map(a => a.attributes('href'))).toEqual([
      url,
      'https://www.dds.ca.gov/services/early-start/what-is-early-start/',
      'https://www.dds.ca.gov/rc/lookup-rcs-by-county/',
    ]);
    expect(wrapper.get('.early-start').text()).toContain(locale === 'en' ? 'school district' : 'distrito escolar');
    expect(wrapper.get('.steps').text()).toMatch(/IFSP.*IPP/);
    expect(wrapper.find('.visitor-office').exists()).toBe(slug === 'san-gabriel-pomona');
    if (slug === 'san-gabriel-pomona') {
      const info = wrapper.get('.contact-info');
      expect(info.get('a[href^="tel:"]').attributes('href')).toBe('tel:909-620-7722');
      expect(info.text()).toContain('75 Rancho Camino Drive, Pomona');
      expect(info.text()).toContain(locale === 'en' ? 'all mail' : 'toda la correspondencia');
      expect(info.get('.visitor-office').text()).toContain('4900 Rivergrade Rd., Suite B120, Irwindale, CA 91706');
      expect(info.get('.visitor-office a').attributes('href')).toBe('https://www.sgprc.org/news-announcements/sg-prc-expands-to-a-2nd-office-in-irwindale-california/');
      expect(wrapper.text()).not.toMatch(/30,000|largest regional center/i);
    }
    wrapper.unmount();
  });
});
