import { GlFormGroup, GlFormInput } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import RepositorySizeLimitField from 'ee/groups_projects/components/repository_size_limit_field.vue';

describe('RepositorySizeLimitField', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = mountExtended(RepositorySizeLimitField, {
      propsData: {
        fieldNamePrefix: 'project',
        ...props,
      },
    });
  };

  const findFormGroup = () => wrapper.findComponent(GlFormGroup);
  const findInput = () => wrapper.findComponent(GlFormInput);

  it.each`
    fieldNamePrefix | expectedName                        | expectedId
    ${'project'}    | ${'project[repository_size_limit]'} | ${'project_repository_size_limit'}
    ${'group'}      | ${'group[repository_size_limit]'}   | ${'group_repository_size_limit'}
  `(
    'renders a number input bound to $expectedName for $fieldNamePrefix',
    ({ fieldNamePrefix, expectedName, expectedId }) => {
      createComponent({ fieldNamePrefix, value: 100 });

      const input = findInput();
      expect(input.attributes('name')).toBe(expectedName);
      expect(input.attributes('id')).toBe(expectedId);
      expect(input.attributes('type')).toBe('number');
      expect(input.props('value')).toBe(100);
      expect(wrapper.find('label').attributes('for')).toBe(expectedId);
    },
  );

  it('emits `input` when the value changes', () => {
    createComponent({ value: 100 });

    findInput().vm.$emit('input', 200);

    expect(wrapper.emitted('input')).toEqual([[200]]);
  });

  it.each`
    fieldNamePrefix | lfsEnabled | expectedText
    ${'group'}      | ${true}    | ${'Max size for repositories within this group, including LFS files. Learn more.'}
    ${'group'}      | ${false}   | ${'Max size for repositories within this group. Learn more.'}
    ${'project'}    | ${true}    | ${"Max size of this project's repository, including LFS files. Learn more."}
    ${'project'}    | ${false}   | ${"Max size of this project's repository. Learn more."}
  `(
    'renders the $fieldNamePrefix help text when lfsEnabled is $lfsEnabled',
    ({ fieldNamePrefix, lfsEnabled, expectedText }) => {
      createComponent({ fieldNamePrefix, lfsEnabled });

      const description = findFormGroup().find('small');

      expect(description.text()).toMatchInterpolatedText(expectedText);
      expect(description.find('a').attributes('href')).toBe(
        '/help/administration/settings/account_and_limit_settings#repository-size-limit',
      );
    },
  );
});
