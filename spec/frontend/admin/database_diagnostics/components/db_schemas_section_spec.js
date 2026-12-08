import { nextTick } from 'vue';
import { GlTableLite } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import DbSchemasSection from '~/admin/database_diagnostics/components/db_schemas_section.vue';
import { searchPathInformationResults } from '../mock_data';

describe('DbSchemasSection component', () => {
  let wrapper;

  const { schemas } = searchPathInformationResults.databases.main;

  const findTable = () => wrapper.findComponent(GlTableLite);
  const findCurrentBadges = () => findTable().findAll('.gl-badge');
  const findCountBadge = () => wrapper.findByTestId('schemas-count');
  const findToggle = () => wrapper.findComponentByTestId('schemas-toggle');
  const findDetails = () => wrapper.findComponentByTestId('schemas-details');

  const createComponent = (props = {}) => {
    wrapper = mountExtended(DbSchemasSection, {
      propsData: {
        schemas,
        ...props,
      },
    });
  };

  describe('with schemas', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders a table of schemas', () => {
      expect(findTable().exists()).toBe(true);
      expect(findTable().props('items')).toEqual(schemas);
    });

    it('renders a Current badge for the current schema only', () => {
      const currentSchemas = schemas.filter((schema) => schema.current);

      expect(findCurrentBadges()).toHaveLength(currentSchemas.length);
      expect(findCurrentBadges().at(0).text()).toBe('Current');
    });

    it('shows the number of schemas in the header', () => {
      expect(findCountBadge().text()).toBe(String(schemas.length));
    });

    it('keeps the schemas table collapsed by default', () => {
      expect(findDetails().props('visible')).toBe(false);
    });

    it('reveals the schemas table once expanded', async () => {
      findToggle().vm.$emit('click');
      await nextTick();

      expect(findDetails().props('visible')).toBe(true);
    });
  });

  describe('without schemas', () => {
    beforeEach(() => {
      createComponent({ schemas: [] });
    });

    it('shows no count but keeps the empty table behind the Details toggle', () => {
      expect(findCountBadge().exists()).toBe(false);
      expect(findToggle().exists()).toBe(true);
      expect(findTable().props('items')).toEqual([]);
    });
  });
});
