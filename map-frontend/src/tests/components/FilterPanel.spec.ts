/**
 * Tests for FilterPanel component
 * Week 4: Component Extraction
 */

import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import { mount } from '@vue/test-utils';
import { setActivePinia, createPinia } from 'pinia';
import { nextTick } from 'vue';
import { INSURANCE_BUCKETS } from '@/constants/filters';
import FilterPanel from '@/components/map/FilterPanel.vue';
import { useFilterStore } from '@/stores/filterStore';

describe('FilterPanel', () => {
  let wrapper: any;
  let filterStore: any;

  beforeEach(() => {
    setActivePinia(createPinia());
    filterStore = useFilterStore();

    filterStore.setAvailableOptions({ insuranceTypes: INSURANCE_BUCKETS });
    // Set up default user data
    filterStore.userData.age = undefined;
    filterStore.userData.diagnosis = undefined;
    filterStore.userData.therapy = undefined;
  });

  afterEach(() => {
    if (wrapper) {
      wrapper.unmount();
    }
    vi.clearAllMocks();
  });

  describe('Component Rendering', () => {
    it('should render panel header', () => {
      wrapper = mount(FilterPanel);

      expect(wrapper.find('.panel-header').exists()).toBe(true);
      expect(wrapper.find('.header-title h3').text()).toBe('Filters');
    });

    it('should render filter sections', () => {
      wrapper = mount(FilterPanel);

      const sections = wrapper.findAll('.filter-section');
      expect(sections.length).toBeGreaterThan(0);
    });

    it('should show insurance filters', () => {
      wrapper = mount(FilterPanel);

      expect(wrapper.text()).toContain('Insurance');
      expect(wrapper.findAll('.filter-label').map((label: any) => label.text()))
        .toEqual(['Medi-Cal', 'Private Insurance', 'Private Pay']);
      expect(wrapper.text()).not.toContain('Accepts Regional Center');
    });

    it('should show profile matching filters', () => {
      filterStore.updateUserData({ age: '3-5', diagnosis: 'Autism', therapy: 'ABA' });
      wrapper = mount(FilterPanel);
      for (const text of ['Filter by My Needs', 'Serves age 3-5 years', 'Treats Autism', 'Offers ABA']) {
        expect(wrapper.text()).toContain(text);
      }
    });
  });

  describe('Filter Count Badge', () => {
    it('should not show badge when no filters active', () => {
      wrapper = mount(FilterPanel);

      expect(wrapper.find('.active-count').exists()).toBe(false);
    });

    it('should show badge with count when filters active', async () => {
      wrapper = mount(FilterPanel);

      wrapper.vm.localFilters.acceptsInsurance = true;
      await nextTick();

      expect(wrapper.find('.active-count').exists()).toBe(true);
      expect(wrapper.find('.active-count').text()).toBe('1 active');
    });

    it('should update badge count when multiple filters active', async () => {
      wrapper = mount(FilterPanel);

      wrapper.vm.localFilters.acceptsInsurance = true;
      wrapper.vm.localFilters.matchesAge = true;
      await nextTick();

      expect(wrapper.find('.active-count').text()).toBe('2 active');
    });
  });

  describe('Reset Button', () => {
    it('should not show reset button when no filters active', () => {
      wrapper = mount(FilterPanel);

      expect(wrapper.find('.btn-reset').exists()).toBe(false);
    });

    it('should show reset button when filters are active', async () => {
      wrapper = mount(FilterPanel);

      const checkbox = wrapper.find('input[type="checkbox"]');
      await checkbox.setValue(true);
      await nextTick();

      expect(wrapper.find('.btn-reset').exists()).toBe(true);
    });

    it('should reset all filters when clicked', async () => {
      wrapper = mount(FilterPanel);

      // Activate some filters
      wrapper.vm.localFilters.acceptsInsurance = true;
      wrapper.vm.localFilters.matchesAge = true;
      await nextTick();

      // Click reset
      await wrapper.find('.btn-reset').trigger('click');
      await nextTick();

      // All filters should be false
      expect(wrapper.vm.localFilters.acceptsInsurance).toBe(false);
      expect(wrapper.vm.localFilters.matchesAge).toBe(false);
    });

    it('should emit reset event when clicked', async () => {
      wrapper = mount(FilterPanel);

      const checkbox = wrapper.find('input[type="checkbox"]');
      await checkbox.setValue(true);
      await nextTick();

      await wrapper.find('.btn-reset').trigger('click');

      expect(wrapper.emitted('reset')).toBeTruthy();
    });
  });

  describe('Child age controls', () => {
    it('hides the age selector without saved ages', () => {
      wrapper = mount(FilterPanel);
      expect(wrapper.find('.kid-chips').exists()).toBe(false);
    });

    it('labels a single child by age', () => {
      filterStore.updateUserData({ ages: ['3-5'] });
      wrapper = mount(FilterPanel);
      expect(wrapper.get('.section-header h4').text()).toBe('Age');
      expect(wrapper.get('.kid-chip').text()).toBe('3-5');
    });

    it('switches between saved ages and deselects the active age', async () => {
      filterStore.updateUserData({ ages: ['3-5', '6-9'] });
      wrapper = mount(FilterPanel);
      expect(wrapper.get('.section-header h4').text()).toBe('Kids');
      const chips = wrapper.findAll('.kid-chip');
      await chips[0].trigger('click');
      expect(filterStore.filterParams.age).toBe('3-5');
      await chips[1].trigger('click');
      expect(filterStore.filterParams.age).toBe('6-9');
      expect(chips[0].classes()).not.toContain('active');
      await chips[1].trigger('click');
      expect(filterStore.filterParams).not.toHaveProperty('age');
    });

    it('marks a saved active age on mount', () => {
      filterStore.updateUserData({ ages: ['3-5'], age: '3-5' });
      filterStore.setFilter('matchesAge', true);
      wrapper = mount(FilterPanel);
      expect(wrapper.get('.kid-chip').classes()).toContain('active');
    });
  });

  describe('Insurance Filters', () => {
    it.each(INSURANCE_BUCKETS)('toggles %s in the store', async (name) => {
      wrapper = mount(FilterPanel);
      const checkbox = wrapper.findAll('input')[INSURANCE_BUCKETS.indexOf(name)];
      await checkbox.setValue(true);
      expect(filterStore.filterParams.insuranceTypes).toEqual([name]);
      await checkbox.setValue(false);
      expect(filterStore.filterParams).not.toHaveProperty('insuranceTypes');
    });

    it('emits multiple selections and resets them together', async () => {
      wrapper = mount(FilterPanel);
      const checks = wrapper.findAll('input');
      await checks[0].setValue(true);
      await checks[1].setValue(true);
      expect(wrapper.emitted('filter-change')[1][0].insuranceTypes).toEqual(INSURANCE_BUCKETS.slice(0, 2));
      await wrapper.get('.btn-reset').trigger('click');
      expect(filterStore.filterOptions.insuranceTypes).toEqual([]);
      expect(checks.every((check: any) => !check.element.checked)).toBe(true);
    });
  });

  describe('Profile Matching Filters', () => {
    const cases = [
      ['age', '10-12', 'Serves age 10-12 years'],
      ['diagnosis', 'Autism', 'Treats Autism'],
      ['therapy', 'ABA', 'Offers ABA'],
    ];
    it.each(cases)('hides %s when missing', (key, value, label) => {
      filterStore.updateUserData({ age: '10-12', diagnosis: 'Autism', therapy: 'ABA', [key]: undefined });
      wrapper = mount(FilterPanel);
      expect(wrapper.text()).not.toContain(label);
      expect(wrapper.findAll('.filter-option')).toHaveLength(INSURANCE_BUCKETS.length + 2);
    });
    it.each(cases)('enables the saved %s filter', async (key, value, label) => {
      filterStore.updateUserData({ [key]: value });
      wrapper = mount(FilterPanel);
      const option = wrapper.findAll('.filter-option').find((el: any) => el.text() === label);
      await option.get('input').setValue(true);
      expect(filterStore.filterParams[key]).toBe(value);
    });
    it('shortens long diagnoses in the label', () => {
      filterStore.updateUserData({ diagnosis: 'Autism Spectrum Disorder' });
      wrapper = mount(FilterPanel);
      expect(wrapper.findAll('.filter-label').at(-1).text()).toBe('Treats Autism');
    });
    it('omits the needs section without a profile', () => {
      wrapper = mount(FilterPanel);
      expect(wrapper.text()).not.toContain('Filter by My Needs');
      expect(wrapper.findAll('input')).toHaveLength(INSURANCE_BUCKETS.length);
    });
  });

  describe('Favorites Filter', () => {
    it('should not show favorites filter by default', () => {
      wrapper = mount(FilterPanel);

      expect(wrapper.text()).not.toContain('Favorites');
      expect(wrapper.text()).not.toContain('Show Only Favorites');
    });

    it('should show favorites filter when showFavorites is true', () => {
      wrapper = mount(FilterPanel, {
        props: {
          showFavorites: true
        }
      });

      expect(wrapper.text()).toContain('Favorites');
      expect(wrapper.text()).toContain('Show Only Favorites');
    });
  });

  describe('Manual Apply Mode', () => {
    it('should not show apply button when manualApply is false', () => {
      wrapper = mount(FilterPanel, {
        props: {
          manualApply: false
        }
      });

      expect(wrapper.find('.btn-apply').exists()).toBe(false);
    });

    it('should show apply button when manualApply is true and has changes', async () => {
      wrapper = mount(FilterPanel, {
        props: {
          manualApply: true
        }
      });

      const checkbox = wrapper.find('input[type="checkbox"]');
      await checkbox.setValue(true);
      await nextTick();

      expect(wrapper.find('.btn-apply').exists()).toBe(true);
    });

    it('should emit apply event when apply button is clicked', async () => {
      wrapper = mount(FilterPanel, {
        props: {
          manualApply: true
        }
      });

      const checkbox = wrapper.find('input[type="checkbox"]');
      await checkbox.setValue(true);
      await nextTick();

      expect(filterStore.filterOptions.insuranceTypes).toEqual([]);
      await wrapper.find('.btn-apply').trigger('click');
      expect(filterStore.filterOptions.insuranceTypes).toEqual(['Medi-Cal']);

      expect(wrapper.emitted('apply')).toBeTruthy();
    });

    it('should not emit filter-change immediately in manual mode', async () => {
      wrapper = mount(FilterPanel, {
        props: {
          manualApply: true
        }
      });

      const checkbox = wrapper.find('input[type="checkbox"]');
      await checkbox.setValue(true);
      await nextTick();

      expect(wrapper.emitted('filter-change')).toBeFalsy();
    });

    it('should emit filter-change immediately when manualApply is false', async () => {
      wrapper = mount(FilterPanel, {
        props: {
          manualApply: false
        }
      });

      const checkbox = wrapper.find('input[type="checkbox"]');
      await checkbox.setValue(true);
      await nextTick();

      expect(wrapper.emitted('filter-change')).toBeTruthy();
    });
  });

  describe('Active Filters Summary', () => {
    it('should not show summary when no filters active', () => {
      wrapper = mount(FilterPanel);

      expect(wrapper.find('.active-filters').exists()).toBe(false);
    });

    it('should show summary when filters are active', async () => {
      wrapper = mount(FilterPanel);

      const checkbox = wrapper.find('input[type="checkbox"]');
      await checkbox.setValue(true);
      await nextTick();

      expect(wrapper.find('.active-filters').exists()).toBe(true);
    });

    it('should not show summary when showSummary is false', async () => {
      wrapper = mount(FilterPanel, {
        props: {
          showSummary: false
        }
      });

      const checkbox = wrapper.find('input[type="checkbox"]');
      await checkbox.setValue(true);
      await nextTick();

      expect(wrapper.find('.active-filters').exists()).toBe(false);
    });

    it('should display active filter chips', async () => {
      wrapper = mount(FilterPanel);

      wrapper.vm.localFilters.acceptsInsurance = true;
      wrapper.vm.localFilters.matchesAge = true;
      await nextTick();

      const chips = wrapper.findAll('.filter-chip');
      expect(chips.length).toBe(2);
    });

    it('should remove filter when chip is clicked', async () => {
      wrapper = mount(FilterPanel);

      wrapper.vm.localFilters.acceptsInsurance = true;
      await nextTick();

      const chip = wrapper.find('.filter-chip');
      await chip.trigger('click');
      await nextTick();

      expect(wrapper.vm.localFilters.acceptsInsurance).toBe(false);
    });
  });

  describe('Store Integration', () => {
    it('should update store parameters when filter changes', async () => {

      wrapper = mount(FilterPanel);

      const checkbox = wrapper.find('input[type="checkbox"]');
      await checkbox.setValue(true);
      await nextTick();

      expect(filterStore.filterParams).toEqual({ insuranceTypes: ['Medi-Cal'] });
    });

    it('should sync with store when store changes externally', async () => {
      wrapper = mount(FilterPanel);

      // Change store directly
      filterStore.toggleInsuranceType('Medi-Cal');
      await nextTick();

      const insuranceCheckbox = wrapper.findAll('.filter-option input')[0];
      expect(insuranceCheckbox.element.checked).toBe(true);
    });
  });

  describe('Default Props', () => {
    it('should use default prop values', () => {
      wrapper = mount(FilterPanel);

      expect(wrapper.vm.showFavorites).toBe(false);
      expect(wrapper.vm.showSummary).toBe(true);
      expect(wrapper.vm.manualApply).toBe(false);
    });

    it('should accept custom prop values', () => {
      wrapper = mount(FilterPanel, {
        props: {
          showFavorites: true,
          showSummary: false,
          manualApply: true
        }
      });

      expect(wrapper.vm.showFavorites).toBe(true);
      expect(wrapper.vm.showSummary).toBe(false);
      expect(wrapper.vm.manualApply).toBe(true);
    });
  });
});
