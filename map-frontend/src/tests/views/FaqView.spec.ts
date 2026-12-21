import { mount } from '@vue/test-utils';
import { createI18n } from 'vue-i18n';
import { describe, expect, it, vi } from 'vitest';
import FaqView from '@/views/FaqView.vue';
import en from '@/i18n/locales/en.json';
import es from '@/i18n/locales/es.json';

vi.mock('@/composables/useSeo', () => ({ useSeo: vi.fn() }));

describe('FAQ sensory outings', () => {
  it.each([
    ['en', 'Sensory-friendly outings', 'quiet room', 'requires a reservation', 'flashing lights'],
    ['es', 'Salidas con apoyos sensoriales', 'sala tranquila', 'requiere reserva', 'luces intermitentes'],
  ])('shows The Broad accessibility information in %s', (locale, heading, quietRoom, reservation, warning) => {
    const wrapper = mount(FaqView, {
      global: {
        plugins: [createI18n({ legacy: false, locale, messages: { en, es } })],
        stubs: { RouterLink: true },
      },
    });
    const section = wrapper.get('[aria-labelledby="sensory-outings-title"]');
    expect(section.get('h2').text()).toBe(heading);
    expect(section.text()).toContain(quietRoom);
    expect(section.text()).toContain(reservation);
    expect(section.text()).toContain(warning);
    expect(section.get('a').attributes('href')).toBe('https://www.thebroad.org/visit/accessibility');
    wrapper.unmount();
  });
});
