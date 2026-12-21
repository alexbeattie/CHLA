import { flushPromises, mount } from '@vue/test-utils';
import { createMemoryHistory, createRouter } from 'vue-router';
import { afterEach, describe, expect, it, vi } from 'vitest';
import CliniciansView from '@/views/CliniciansView.vue';

vi.mock('@/composables/useSeo', () => ({ useSeo: vi.fn() }));

afterEach(() => vi.unstubAllGlobals());

describe('Clinician ZIP lookup', () => {
  it('labels the ZIP result as unconfirmed and opens a map search without a center', async () => {
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [
        { path: '/', component: { template: '<div />' } },
        { path: '/clinicians', component: CliniciansView },
      ],
    });
    await router.push('/clinicians');
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue({
      ok: true,
      json: async () => ({ regional_center: 'Harbor Regional Center' }),
    }));
    const wrapper = mount(CliniciansView, { global: { plugins: [router] } });
    await wrapper.get('input').setValue('90245');
    await wrapper.get('form').trigger('submit');
    await flushPromises();

    expect(wrapper.text()).toContain('ZIP-based suggestion');
    expect(wrapper.text()).toContain('Harbor Regional Center');
    expect(wrapper.get('a[href*="dds.ca.gov"]').attributes('href'))
      .toBe('https://www.dds.ca.gov/rc/lookup-rcs-by-county/');
    await wrapper.get('a[href*="nearbyZip"]').trigger('click');
    await flushPromises();
    expect(router.currentRoute.value.query).toEqual({ nearbyZip: '90245' });
    wrapper.unmount();
  });
});
