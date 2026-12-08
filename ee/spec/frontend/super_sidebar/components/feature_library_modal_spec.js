import MockAdapter from 'axios-mock-adapter';
import { GlModal } from '@gitlab/ui';
import { nextTick } from 'vue';
import { stubComponent } from 'helpers/stub_component';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import waitForPromises from 'helpers/wait_for_promises';
import axios from '~/lib/utils/axios_utils';
import { HTTP_STATUS_OK } from '~/lib/utils/http_status';
import FeatureLibraryModal from '~/super_sidebar/components/feature_library/feature_library_modal.vue';
import FeatureLibraryExplorePageButton from '~/super_sidebar/components/feature_library/feature_library_explore_page_button.vue';
import FeatureLibraryUpgradeCta from 'ee/super_sidebar/components/feature_library/feature_library_upgrade_cta.vue';

jest.mock('~/lib/utils/path_helpers/feature_library', () => ({
  onboardingFeatureLibrarySearchPath: () => '/-/onboarding/feature_library/search',
  onboardingFeatureLibraryCatalogPath: () => '/-/onboarding/feature_library/catalog',
}));

const CATALOG_URL = '/-/onboarding/feature_library/catalog';

// FeatureLibraryModal behavior is covered in the CE spec:
// spec/frontend/super_sidebar/components/feature_library/feature_library_modal_spec.js
describe('FeatureLibraryModal (EE)', () => {
  let wrapper;
  let mockAxios;

  const defaultSections = [
    {
      id: 'code_menu',
      title: 'Code',
      items: [
        {
          id: 'repository',
          title: 'Repository',
          description: 'Browse and manage your code',
          library_icon: 'code',
        },
      ],
    },
  ];

  beforeEach(() => {
    mockAxios = new MockAdapter(axios);
  });

  afterEach(() => {
    mockAxios.restore();
  });

  const createWrapper = ({
    resourceId = 1,
    panelType = 'project',
    explorePagesAvailable = false,
  } = {}) => {
    wrapper = shallowMountExtended(FeatureLibraryModal, {
      propsData: { sections: defaultSections },
      provide: { panelType, resourceId, explorePagesAvailable },
      stubs: {
        GlModal: stubComponent(GlModal, {
          template: `<div><slot v-if="!$attrs['hide-header']" name="modal-header"></slot><slot></slot></div>`,
        }),
      },
    });
  };

  describe('Explore page call to action', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();
    const cta = { type: 'upgrade', text: 'Upgrade to Premium', url: 'https://example.com/premium' };
    const page = (plan, pageCta) => ({
      plan,
      title: `Explore ${plan} features`,
      cta: pageCta,
      highlights: [],
      credits: [],
      categories: [],
    });

    const findUpgradeCta = () => wrapper.findComponent(FeatureLibraryUpgradeCta);
    const openExplorePage = async (title) => {
      wrapper
        .findAllComponents(FeatureLibraryExplorePageButton)
        .wrappers.find((w) => w.props('title') === title)
        .vm.$emit('select');
      await nextTick();
    };

    beforeEach(async () => {
      mockAxios.onGet(CATALOG_URL).reply(HTTP_STATUS_OK, {
        current_plan_context: { base_plan: 'free', trial: false },
        pages: [page('premium', cta), page('ultimate', null)],
      });
      createWrapper({ explorePagesAvailable: true });
      wrapper.findComponent(GlModal).vm.$emit('show');
      await waitForPromises();
    });

    describe('when a page has a call to action', () => {
      beforeEach(() => openExplorePage('Explore premium features'));

      it('renders it in the header', () => {
        expect(findUpgradeCta().props('cta')).toEqual(cta);
      });

      it.each(['upgrade', 'talk_to_sales'])('tracks a click on a "%s" call to action', (type) => {
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
        findUpgradeCta().vm.$emit('click', type);

        expect(trackEventSpy).toHaveBeenCalledWith(
          'click_upgrade_cta_in_feature_library_modal',
          { label: 'premium', property: type },
          undefined,
        );
      });

      it('removes it when going back to the list', async () => {
        wrapper.findComponentByTestId('feature-library-back').vm.$emit('click');
        await nextTick();

        expect(findUpgradeCta().exists()).toBe(false);
      });
    });

    describe('when a page has no call to action', () => {
      beforeEach(() => openExplorePage('Explore ultimate features'));

      it('renders none', () => {
        expect(findUpgradeCta().exists()).toBe(false);
      });
    });
  });
});
