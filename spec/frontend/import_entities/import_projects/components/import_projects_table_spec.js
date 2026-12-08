import { GlLoadingIcon, GlButton, GlIntersectionObserver, GlSearchBoxByClick } from '@gitlab/ui';
import { shallowMount } from '@vue/test-utils';
import Vue, { nextTick } from 'vue';
import { createTestingPinia } from '@pinia/testing';
import { PiniaVuePlugin } from 'pinia';
import { STATUSES } from '~/import_entities/constants';
import ImportProjectsTable from '~/import_entities/import_projects/components/import_projects_table.vue';
import ProviderRepoTableRow from '~/import_entities/import_projects/components/provider_repo_table_row.vue';
import AdvancedSettingsPanel from '~/import_entities/import_projects/components/advanced_settings.vue';
import { useImportProjects } from '~/import_entities/import_projects/store';

Vue.use(PiniaVuePlugin);

describe('ImportProjectsTable', () => {
  let wrapper;
  let store;
  let pinia;

  const USER_NAMESPACE = 'root';

  const findFilterField = () =>
    wrapper
      .findAllComponents(GlSearchBoxByClick)
      .wrappers.find((w) => w.attributes('placeholder') === 'Filter by name');

  const providerTitle = 'THE PROVIDER';
  const providerRepo = {
    importSource: {
      id: 10,
      sanitizedName: 'sanitizedName',
      fullName: 'fullName',
    },
    importedProject: null,
  };

  const findImportAllButton = () =>
    wrapper.findAllComponents(GlButton).wrappers.find((w) => w.props('variant') === 'confirm');
  const findImportAllModal = () => wrapper.findComponent({ ref: 'importAllModal' });
  const findIntersectionObserver = () => wrapper.findComponent(GlIntersectionObserver);

  const importAllModalShowFn = jest.fn();

  function createComponent({
    state: initialState,
    slots,
    filterable,
    paginatable,
    optionalStages,
  } = {}) {
    pinia = createTestingPinia();
    store = useImportProjects();
    Object.assign(store, { defaultTargetNamespace: USER_NAMESPACE, ...initialState });

    wrapper = shallowMount(ImportProjectsTable, {
      pinia,
      propsData: {
        providerTitle,
        filterable,
        paginatable,
        optionalStages,
      },
      slots,
      stubs: {
        GlModal: { template: '<div>Modal!</div>', methods: { show: importAllModalShowFn } },
      },
    });
  }

  it('renders a loading icon while repos are loading', () => {
    createComponent({ state: { isLoadingRepos: true } });

    expect(wrapper.findComponent(GlLoadingIcon).exists()).toBe(true);
  });

  it('renders a table with provider repos', () => {
    const repositories = [
      { importSource: { id: 1 }, importedProject: null },
      { importSource: { id: 2 }, importedProject: { importStatus: STATUSES.FINISHED } },
      { importSource: { id: 3, incompatible: true }, importedProject: {} },
    ];

    createComponent({
      state: { repositories },
    });

    expect(wrapper.findComponent(GlLoadingIcon).exists()).toBe(false);
    expect(wrapper.find('table').exists()).toBe(true);
    expect(
      wrapper
        .findAll('th')
        .wrappers.find((w) => w.text() === `From ${providerTitle}`)
        .exists(),
    ).toBe(true);

    expect(wrapper.findAllComponents(ProviderRepoTableRow)).toHaveLength(repositories.length);
  });

  it.each`
    hasIncompatibleRepos | count | buttonText
    ${false}             | ${1}  | ${'Import 1 repository'}
    ${true}              | ${1}  | ${'Import 1 compatible repository'}
    ${false}             | ${5}  | ${'Import 5 repositories'}
    ${true}              | ${5}  | ${'Import 5 compatible repositories'}
  `(
    'import all button has "$buttonText" text when hasIncompatibleRepos is $hasIncompatibleRepos and repos count is $count',
    ({ hasIncompatibleRepos, buttonText, count }) => {
      const repositories = Array.from({ length: count }, (_, index) => ({
        importSource: { id: index, sanitizedName: 'sanitizedName' },
        importedProject: null,
      }));
      if (hasIncompatibleRepos) {
        repositories.push({ importSource: { id: 'incompatible', incompatible: true } });
      }

      createComponent({
        state: { repositories },
      });

      expect(findImportAllButton().text()).toBe(buttonText);
    },
  );

  it.each`
    importingRepoCount | buttonMessage
    ${1}               | ${'Importing 1 repository'}
    ${5}               | ${'Importing 5 repositories'}
  `(
    'sets the button text to "$buttonMessage" when importing repos',
    ({ importingRepoCount, buttonMessage }) => {
      const repositories = Array.from({ length: importingRepoCount }, (_, index) => ({
        importSource: { id: index },
        importedProject: { importStatus: STATUSES.STARTED },
      }));

      createComponent({
        state: { repositories },
      });

      expect(findImportAllButton().text()).toBe(buttonMessage);
    },
  );

  it('renders an empty state if there are no repositories available', () => {
    createComponent({ state: { repositories: [] } });

    expect(wrapper.findComponent(ProviderRepoTableRow).exists()).toBe(false);
    expect(wrapper.text()).toContain(`No ${providerTitle} repositories found`);
  });

  it('opens confirmation modal when import all button is clicked', async () => {
    createComponent({ state: { repositories: [providerRepo] } });

    findImportAllButton().vm.$emit('click');
    await nextTick();

    expect(importAllModalShowFn).toHaveBeenCalled();
  });

  it('triggers importAll action when modal is confirmed', async () => {
    createComponent();

    findImportAllModal().vm.$emit('ok');
    await nextTick();

    expect(store.importAll).toHaveBeenCalledWith({ optionalStages: {} });
  });

  it('shows loading spinner when import is in progress', () => {
    createComponent({
      state: {
        repositories: [
          { importSource: { id: 1 }, importedProject: { importStatus: STATUSES.STARTED } },
        ],
      },
    });

    expect(findImportAllButton().props().loading).toBe(true);
  });

  it('renders filtering input field by default', () => {
    createComponent();

    expect(findFilterField().exists()).toBe(true);
  });

  it('does not render filtering input field when filterable is false', () => {
    createComponent({ filterable: false });

    expect(findFilterField()).toBeUndefined();
  });

  describe('when paginatable is set to true', () => {
    const initState = {
      pageInfo: { page: 1, hasNextPage: false },
      repositories: [
        { importSource: { id: 1 }, importedProject: null, importStatus: STATUSES.NONE },
      ],
    };

    describe('with hasNextPage false', () => {
      beforeEach(() => {
        createComponent({
          state: initState,
          paginatable: true,
        });
      });

      it('does not render intersection observer component', () => {
        expect(findIntersectionObserver().exists()).toBe(false);
      });
    });

    describe('with hasNextPage true', () => {
      beforeEach(() => {
        createComponent({
          state: { ...initState, pageInfo: { page: 1, hasNextPage: true } },
          paginatable: true,
        });
      });

      it('renders intersection observer component', () => {
        expect(findIntersectionObserver().exists()).toBe(true);
      });

      it('calls fetchRepos again when intersection observer appears', async () => {
        findIntersectionObserver().vm.$emit('appear');

        await nextTick();

        expect(store.fetchRepos).toHaveBeenCalledTimes(2);
      });
    });
  });

  it('calls fetchRepos on mount', () => {
    createComponent();

    expect(store.fetchRepos).toHaveBeenCalledTimes(1);
  });

  it.each`
    hasIncompatibleRepos | shouldRenderSlot | action
    ${false}             | ${false}         | ${'does not render'}
    ${true}              | ${true}          | ${'render'}
  `(
    '$action incompatible-repos-warning slot if hasIncompatibleRepos is $hasIncompatibleRepos',
    ({ hasIncompatibleRepos, shouldRenderSlot }) => {
      const INCOMPATIBLE_TEXT = 'INCOMPATIBLE!';
      const repositories = hasIncompatibleRepos
        ? [{ importSource: { id: 1, incompatible: true } }]
        : [];

      createComponent({
        state: { repositories },
        slots: {
          'incompatible-repos-warning': INCOMPATIBLE_TEXT,
        },
      });

      expect(wrapper.text().includes(INCOMPATIBLE_TEXT)).toBe(shouldRenderSlot);
    },
  );

  it('renders the repositories hint when no notice slot is passed', () => {
    createComponent();

    expect(wrapper.find('p').text()).toBe('Select the repositories you want to import');
  });

  it('renders the repositories notice slot in place of the hint', () => {
    createComponent({ slots: { 'repositories-notice': 'CUSTOM NOTICE' } });

    expect(wrapper.find('p').text()).toBe('CUSTOM NOTICE');
  });

  it('should not render advanced settings panel when no optional steps are passed', () => {
    createComponent();

    expect(wrapper.findComponent(AdvancedSettingsPanel).exists()).toBe(false);
  });

  it('should render advanced settings panel when no optional steps are passed', () => {
    const OPTIONAL_STAGES = [{ name: 'step1', label: 'Step 1', selected: true }];
    createComponent({ optionalStages: OPTIONAL_STAGES });

    expect(wrapper.findComponent(AdvancedSettingsPanel).exists()).toBe(true);
    expect(wrapper.findComponent(AdvancedSettingsPanel).props('stages')).toStrictEqual(
      OPTIONAL_STAGES,
    );
    expect(wrapper.findComponent(AdvancedSettingsPanel).props('value')).toStrictEqual({
      step1: true,
    });
  });

  it('keeps the advanced settings panel collapsed when the user collapsed it before an import starts', async () => {
    const OPTIONAL_STAGES = [{ name: 'step1', label: 'Step 1', selected: true }];
    const repo = { importSource: { id: 10, fullName: 'fullName' }, importedProject: null };
    createComponent({
      state: { repositories: [repo] },
      optionalStages: OPTIONAL_STAGES,
    });
    expect(wrapper.findComponent(AdvancedSettingsPanel).props('expanded')).toBe(true);

    wrapper.findComponent(AdvancedSettingsPanel).vm.$emit('update:expanded', false);
    await nextTick();
    expect(wrapper.findComponent(AdvancedSettingsPanel).props('expanded')).toBe(false);

    store.repositories[0].importedProject = {
      importStatus: STATUSES.SCHEDULING,
      fullPath: `/${USER_NAMESPACE}/newName`,
    };
    await nextTick();

    expect(findImportAllButton().props('loading')).toBe(true);
    expect(wrapper.findComponent(AdvancedSettingsPanel).props('expanded')).toBe(false);
  });

  describe('when a row cannot keep updates on', () => {
    const repo = { importSource: { id: 10, fullName: 'fullName' }, importedProject: null };

    beforeEach(() => {
      createComponent({ state: { repositories: [repo] } });
    });

    it('disables import all while the importable row is in the sync error state', async () => {
      wrapper.findComponent(ProviderRepoTableRow).vm.$emit('sync-blocked-change', true);
      await nextTick();

      expect(findImportAllButton().props('disabled')).toBe(true);
    });

    it('enables import all again once the row is allowed', async () => {
      wrapper.findComponent(ProviderRepoTableRow).vm.$emit('sync-blocked-change', true);
      wrapper.findComponent(ProviderRepoTableRow).vm.$emit('sync-blocked-change', false);
      await nextTick();

      expect(findImportAllButton().props('disabled')).toBe(false);
    });
  });
});
