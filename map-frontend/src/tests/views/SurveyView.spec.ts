import { flushPromises, mount } from "@vue/test-utils";
import { createI18n } from "vue-i18n";
import { afterEach, describe, expect, it, vi } from "vitest";
import SurveyView from "@/views/SurveyView.vue";
import en from "@/i18n/locales/en.json";
import es from "@/i18n/locales/es.json";

vi.mock("@/components/LanguageSwitcher.vue", () => ({
  default: { template: "<div />" },
}));
vi.mock("@/composables/useSeo", () => ({ useSeo: vi.fn() }));

afterEach(() => {
  vi.unstubAllGlobals();
});

describe("family feedback survey", () => {
  it.each([
    {
      locale: "en",
      privacy: "Please do not include your child's name",
      information: "improved your ability",
      confidence: "improved your confidence",
      resources: "What other resources",
      scale: ["Not at all", "Slightly", "Moderately", "Very much", "Extremely"],
    },
    {
      locale: "es",
      privacy: "Por favor, no incluya el nombre de su hijo",
      information: "mejorado su capacidad",
      confidence: "mejorado su confianza",
      resources: "Qué otros recursos",
      scale: ["Nada", "Un poco", "Moderadamente", "Mucho", "Muchísimo"],
    },
  ])("shows and submits the two improvement ratings in $locale", async (copy) => {
    const { locale } = copy;
    const post = vi.fn().mockResolvedValue({ ok: true, status: 201 });
    vi.stubGlobal("fetch", post);
    const wrapper = mount(SurveyView, {
      global: {
        plugins: [createI18n({ legacy: false, locale, messages: { en, es } })],
        stubs: { RouterLink: true },
      },
    });

    expect(wrapper.text()).toContain(copy.privacy);
    expect(wrapper.find("#survey-diagnosis").exists()).toBe(true);
    expect(wrapper.find('[name="diagnosis_status"]').exists()).toBe(false);
    expect(
      wrapper.get('label[for="survey-previous_resources"]').text()
    ).toContain(copy.resources);
    const groups = wrapper.findAll("fieldset");
    expect(groups).toHaveLength(5);
    expect(groups[2].get("legend").text()).toContain(copy.information);
    expect(groups[3].get("legend").text()).toContain(copy.confidence);
    for (const group of groups.slice(2, 4)) {
      expect(group.findAll("label").map((label) => label.text())).toEqual(
        copy.scale
      );
    }

    await groups[2].findAll("input")[0].setValue(true);
    await groups[3].findAll("input")[4].setValue(true);
    await wrapper.get("#survey-previous_resources").setValue("  School  ");
    await wrapper.get("form").trigger("submit");
    await flushPromises();
    expect(JSON.parse(post.mock.calls[0][1].body)).toMatchObject({
      survey_version: 2,
      locale,
      information_improvement: 1,
      confidence_improvement: 5,
      previous_resources: "School",
    });
    wrapper.unmount();
  });
});
