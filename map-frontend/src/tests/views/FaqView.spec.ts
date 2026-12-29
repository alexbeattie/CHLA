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

describe('Adaptive sports FAQ', () => {
  it.each([
    ['en', 'adaptive youth sports', 'free', '5–17', 'activity requirements'],
    ['es', 'deportes adaptados', 'gratuitas', '5 a 17', 'requisitos de cada actividad'],
  ])('opens the citywide PlayLA registration resource in %s', async (locale, question, cost, ages, requirements) => {
    const wrapper = mount(FaqView, {
      global: {
        plugins: [createI18n({ legacy: false, locale, messages: { en, es } })],
        stubs: { RouterLink: true },
      },
    });
    const item = wrapper.findAll('.faq-item').find(item => item.get('button').text().includes(question))!;
    await item.get('button').trigger('click');
    expect(item.get('button').attributes('aria-expanded')).toBe('true');
    const answer = item.get('.faq-answer');
    for (const detail of ['PlayLA', cost, ages, requirements]) expect(answer.text()).toContain(detail);
    expect(answer.get('a').attributes('href')).toBe('https://adaptivesportsla.recreation.parks.lacity.gov/');
    wrapper.unmount();
  });
});
