import { shallowMount } from '@vue/test-utils';
import { GlCollapsibleListbox, GlFormGroup } from '@gitlab/ui';
import MockAdapter from 'axios-mock-adapter';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import axios from '~/lib/utils/axios_utils';
import { createAlert } from '~/alert';
import { HTTP_STATUS_OK } from '~/lib/utils/http_status';
import CompareDropdown from '~/merge_requests/components/compare_dropdown.vue';

jest.mock('~/alert');

let wrapper;
let mock;

function factory(propsData = {}, mountComponent = shallowMount) {
  wrapper = mountComponent(CompareDropdown, {
    attachTo: document.body,
    propsData: {
      endpoint: '/gitlab-org/gitlab/target_projects',
      default: { value: 1, text: 'gitlab-org/gitlab' },
      label: 'Target project',
      dropdownHeader: 'Select',
      inputId: 'input_id',
      inputName: 'input_name',
      isProject: true,
      ...propsData,
    },
  });
}

const findDropdown = () => wrapper.findComponent(GlCollapsibleListbox);
const findToggle = () => wrapper.find('[data-testid="base-dropdown-toggle"]');
const findHiddenInput = () => wrapper.find('[data-testid="target-project-input"]');

describe('Merge requests compare dropdown component', () => {
  beforeEach(() => {
    mock = new MockAdapter(axios);
    mock.onGet('/gitlab-org/gitlab/target_projects').reply(HTTP_STATUS_OK, [
      {
        id: 10,
        name: 'Gitlab Test',
        full_path: '/root/gitlab-test',
        full_name: 'Administrator / Gitlab Test',
        refs_url: '/root/gitlab-test/refs',
      },
      {
        id: 1,
        name: 'Gitlab Test',
        full_path: '/gitlab-org/gitlab-test',
        full_name: 'Gitlab Org / Gitlab Test',
        refs_url: '/gitlab-org/gitlab-test/refs',
      },
    ]);
  });

  afterEach(() => {
    mock.restore();
  });

  describe('with aria-describedby', () => {
    beforeEach(() => {
      factory({ ariaDescribedby: 'error_explanation' });
    });

    it('creates a hidden input with the current project ID and description', () => {
      expect(findHiddenInput().attributes()).toMatchObject({
        id: 'input_id',
        name: 'input_name',
        type: 'hidden',
        value: '1',
        'aria-describedby': 'error_explanation',
      });
    });
  });

  describe('labels', () => {
    beforeEach(() => {
      factory({}, mountExtended);
    });

    it('labels the dropdown button and displays the selected value', () => {
      const toggle = wrapper.findByRole('button', { name: 'Target project' });

      expect(toggle.text()).toBe('gitlab-org/gitlab');
      // Jest's accessible-name calculation omits the text from the self-reference.
      expect(toggle.attributes('aria-labelledby').split(' ')).toContain(toggle.attributes('id'));
    });

    it('hides the label visually', () => {
      expect(wrapper.findComponent(GlFormGroup).props('labelSrOnly')).toBe(true);
    });
  });

  describe('when an option is selected', () => {
    beforeEach(async () => {
      factory({}, mountExtended);

      await findToggle().trigger('click');
      await waitForPromises();
      await wrapper.find('[role="option"]').trigger('click');
    });

    it('updates the toggle text', () => {
      expect(findToggle().text()).toBe('root/gitlab-test');
    });

    it('updates the form value', () => {
      expect(findHiddenInput().element.value).toBe('10');
    });
  });

  describe('when nothing is selected', () => {
    beforeEach(() => {
      factory(
        {
          default: { value: '', text: '' },
          label: 'Source branch',
          dropdownHeader: 'Select source branch',
          isProject: false,
        },
        mountExtended,
      );
    });

    it('shows the dropdown header', () => {
      expect(findToggle().text()).toBe('Select source branch');
      expect(findDropdown().props('headerText')).toBe('Select source branch');
    });
  });

  it('renders list of projects', async () => {
    factory({}, mountExtended);

    wrapper.find('[data-testid="base-dropdown-toggle"]').trigger('click');

    await waitForPromises();
    const items = wrapper.findAll('[role="option"]');
    expect(items).toHaveLength(2);
    expect(items.at(0).text()).toBe('root/gitlab-test');
    expect(items.at(1).text()).toBe('gitlab-org/gitlab-test');
  });

  it('searches projects', async () => {
    factory();

    findDropdown().vm.$emit('shown');

    await waitForPromises();

    findDropdown().vm.$emit('search', 'test');

    jest.advanceTimersByTime(500);
    await waitForPromises();

    expect(mock.history.get[1].params).toEqual({ search: 'test' });
  });

  it('aborts the previous request when a new fetch starts', async () => {
    const abortSpy = jest.spyOn(AbortController.prototype, 'abort');

    factory();

    findDropdown().vm.$emit('shown');

    await waitForPromises();

    findDropdown().vm.$emit('search', 'test');

    jest.advanceTimersByTime(500);
    await waitForPromises();

    expect(abortSpy).toHaveBeenCalledTimes(1);
  });

  it('does not call `createAlert` when request is aborted', async () => {
    factory();

    findDropdown().vm.$emit('shown');

    await waitForPromises();

    findDropdown().vm.$emit('search', 'test');

    jest.advanceTimersByTime(500);
    await waitForPromises();

    expect(createAlert).not.toHaveBeenCalled();
  });

  it('renders static data', async () => {
    factory(
      {
        endpoint: undefined,
        staticData: [
          {
            value: '10',
            text: 'GitLab Org',
          },
        ],
      },
      mountExtended,
    );

    wrapper.find('[data-testid="base-dropdown-toggle"]').trigger('click');

    await waitForPromises();

    expect(wrapper.findAll('[role="option"]')).toHaveLength(1);
  });
});
