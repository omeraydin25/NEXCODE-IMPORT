import { GlButton, GlSprintf, GlLink } from '@gitlab/ui';
import Vue from 'vue';
// eslint-disable-next-line no-restricted-imports
import Vuex from 'vuex';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { useConfigurePathHelpers } from 'helpers/configure_path_helpers';
import GeoSiteReplicableTitle from 'ee/geo_sites/components/details/geo_site_replicable_title.vue';
import GeoSiteReplicationDetails from 'ee/geo_sites/components/details/secondary_site/geo_site_replication_details.vue';
import GeoSiteReplicationDetailsResponsive from 'ee/geo_sites/components/details/secondary_site/geo_site_replication_details_responsive.vue';
import GeoSiteReplicationStatusMobile from 'ee/geo_sites/components/details/secondary_site/geo_site_replication_status_mobile.vue';
import {
  MOCK_SECONDARY_SITE,
  MOCK_SORTED_REPLICABLE_TYPES,
  MOCK_UPLOADS_GROUP_TYPE,
  MOCK_UPLOAD_PARTITION_TYPES,
} from 'ee_jest/geo_sites/mock_data';

Vue.use(Vuex);

describe('GeoSiteReplicationDetails', () => {
  let wrapper;

  const mockSync = {
    dataTypeTitle: MOCK_SORTED_REPLICABLE_TYPES[1].dataTypeTitle,
    namePlural: MOCK_SORTED_REPLICABLE_TYPES[1].namePlural,
    titlePlural: MOCK_SORTED_REPLICABLE_TYPES[1].titlePlural,
    replicationEnabled: true,
    values: { total: 100, success: 0 },
  };

  const mockVerif = {
    dataTypeTitle: MOCK_SORTED_REPLICABLE_TYPES[1].dataTypeTitle,
    namePlural: MOCK_SORTED_REPLICABLE_TYPES[1].namePlural,
    titlePlural: MOCK_SORTED_REPLICABLE_TYPES[1].titlePlural,
    verificationEnabled: true,
    values: { total: 50, success: 50 },
  };

  const defaultProps = {
    site: MOCK_SECONDARY_SITE,
  };

  const createComponent = (props, getters) => {
    const store = new Vuex.Store({
      getters: {
        groupedSyncInfo: () => () => [],
        groupedVerificationInfo: () => () => [],
        groupedReplicableTypes: () => MOCK_SORTED_REPLICABLE_TYPES,
        ...getters,
      },
    });

    wrapper = shallowMountExtended(GeoSiteReplicationDetails, {
      store,
      propsData: {
        ...defaultProps,
        ...props,
      },
      stubs: { GeoSiteReplicationDetailsResponsive, GeoSiteReplicableTitle, GlSprintf },
    });
  };

  const findGeoMobileReplicationDetails = () =>
    wrapper.findComponentByTestId('geo-replication-details-mobile');
  const findGeoMobileReplicationStatus = () =>
    findGeoMobileReplicationDetails().findComponent(GeoSiteReplicationStatusMobile);
  const findGeoDesktopReplicationDetails = () =>
    wrapper.findComponentByTestId('geo-replication-details-desktop');
  const findCollapseButton = () => wrapper.findComponent(GlButton);
  const findReplicableComponent = () => wrapper.findByTestId('replicable-component');
  const findReplicableComponentLink = () => findReplicableComponent().findComponent(GlLink);

  describe('template', () => {
    describe('when un-collapsed', () => {
      beforeEach(() => {
        createComponent();
      });

      it('renders the collapse button correctly', () => {
        expect(findCollapseButton().exists()).toBe(true);
        expect(findCollapseButton().attributes('icon')).toBe('chevron-down');
      });

      it('renders mobile replication details with correct visibility class', () => {
        expect(findGeoMobileReplicationDetails().exists()).toBe(true);
        expect(findGeoMobileReplicationDetails().classes()).toStrictEqual(['@md/panel:!gl-hidden']);
      });

      it('renders mobile replication details with mobile component slot', () => {
        expect(findGeoMobileReplicationStatus().exists()).toBe(true);
      });

      it('renders desktop details with correct visibility class', () => {
        expect(findGeoDesktopReplicationDetails().exists()).toBe(true);
        expect(findGeoDesktopReplicationDetails().classes()).toStrictEqual([
          'gl-hidden',
          '@md/panel:gl-block',
        ]);
      });
    });

    describe('when collapsed', () => {
      beforeEach(() => {
        createComponent();
        findCollapseButton().vm.$emit('click');
      });

      it('renders the collapse button correctly', () => {
        expect(findCollapseButton().exists()).toBe(true);
        expect(findCollapseButton().attributes('icon')).toBe('chevron-right');
      });

      it('does not render mobile replication details', () => {
        expect(findGeoMobileReplicationDetails().exists()).toBe(false);
      });

      it('does not render desktop replication details', () => {
        expect(findGeoDesktopReplicationDetails().exists()).toBe(false);
      });
    });

    const replicationUrl = `/admin/geo/sites/${MOCK_SECONDARY_SITE.id}/replication/${MOCK_SORTED_REPLICABLE_TYPES[1].namePlural}`;

    const mockExpectedNoValues = {
      dataTypeTitle: MOCK_SORTED_REPLICABLE_TYPES[1].dataTypeTitle,
      namePlural: MOCK_SORTED_REPLICABLE_TYPES[1].namePlural,
      titlePlural: MOCK_SORTED_REPLICABLE_TYPES[1].titlePlural,
      replicationView: replicationUrl,
      syncValues: undefined,
      verificationValues: undefined,
    };

    const mockExpectedOnlySync = {
      dataTypeTitle: MOCK_SORTED_REPLICABLE_TYPES[1].dataTypeTitle,
      namePlural: MOCK_SORTED_REPLICABLE_TYPES[1].namePlural,
      titlePlural: MOCK_SORTED_REPLICABLE_TYPES[1].titlePlural,
      replicationView: replicationUrl,
      syncValues: { total: 100, success: 0 },
      verificationValues: undefined,
    };

    const mockExpectedOnlyVerif = {
      dataTypeTitle: MOCK_SORTED_REPLICABLE_TYPES[1].dataTypeTitle,
      namePlural: MOCK_SORTED_REPLICABLE_TYPES[1].namePlural,
      titlePlural: MOCK_SORTED_REPLICABLE_TYPES[1].titlePlural,
      replicationView: replicationUrl,
      syncValues: undefined,
      verificationValues: { total: 50, success: 50 },
    };

    const mockExpectedBothTypes = {
      dataTypeTitle: MOCK_SORTED_REPLICABLE_TYPES[1].dataTypeTitle,
      namePlural: MOCK_SORTED_REPLICABLE_TYPES[1].namePlural,
      titlePlural: MOCK_SORTED_REPLICABLE_TYPES[1].titlePlural,
      replicationView: replicationUrl,
      syncValues: { total: 100, success: 0 },
      verificationValues: { total: 50, success: 50 },
    };

    describe.each`
      description                    | mockSyncData  | mockVerificationData | expectedProps
      ${'with no data'}              | ${[]}         | ${[]}                | ${[mockExpectedNoValues]}
      ${'with no verification data'} | ${[mockSync]} | ${[]}                | ${[mockExpectedOnlySync]}
      ${'with no sync data'}         | ${[]}         | ${[mockVerif]}       | ${[mockExpectedOnlyVerif]}
      ${'with all data'}             | ${[mockSync]} | ${[mockVerif]}       | ${[mockExpectedBothTypes]}
    `('$description', ({ mockSyncData, mockVerificationData, expectedProps }) => {
      beforeEach(() => {
        createComponent(null, {
          groupedSyncInfo: () => () => mockSyncData,
          groupedVerificationInfo: () => () => mockVerificationData,
          groupedReplicableTypes: () => [MOCK_SORTED_REPLICABLE_TYPES[1]],
        });
      });

      it('passes the correct props to the mobile replication details', () => {
        expect(findGeoMobileReplicationDetails().props()).toStrictEqual({
          replicationItems: expectedProps,
          siteId: MOCK_SECONDARY_SITE.id,
          expandedGroups: [],
        });
      });

      it('passes the correct props to the desktop replication details', () => {
        expect(findGeoDesktopReplicationDetails().props()).toStrictEqual({
          replicationItems: expectedProps,
          siteId: MOCK_SECONDARY_SITE.id,
          expandedGroups: [],
        });
      });
    });

    describe('with a replicable group', () => {
      const [groupUploads, projectUploads] = MOCK_UPLOAD_PARTITION_TYPES;
      const childInfo = (replicable, values) => ({ namePlural: replicable.namePlural, values });

      beforeEach(() => {
        createComponent(null, {
          groupedReplicableTypes: () => [MOCK_UPLOADS_GROUP_TYPE],
          groupedSyncInfo: () => () => [
            {
              namePlural: MOCK_UPLOADS_GROUP_TYPE.namePlural,
              values: { total: 30, success: 20, failed: 5 },
              children: [
                childInfo(groupUploads, { total: 10, success: 10, failed: 0 }),
                childInfo(projectUploads, { total: 20, success: 10, failed: 5 }),
              ],
            },
          ],
          groupedVerificationInfo: () => () => [
            {
              namePlural: MOCK_UPLOADS_GROUP_TYPE.namePlural,
              values: { total: 20, success: 20, failed: 0 },
              children: [
                childInfo(groupUploads, null),
                childInfo(projectUploads, { total: 20, success: 20, failed: 0 }),
              ],
            },
          ],
        });
      });

      it('passes a group item without a replication view and its children with their own views', () => {
        const replicationPath = (namePlural) =>
          `/admin/geo/sites/${MOCK_SECONDARY_SITE.id}/replication/${namePlural}`;

        expect(findGeoDesktopReplicationDetails().props('replicationItems')).toStrictEqual([
          {
            dataTypeTitle: MOCK_UPLOADS_GROUP_TYPE.dataTypeTitle,
            namePlural: MOCK_UPLOADS_GROUP_TYPE.namePlural,
            titlePlural: MOCK_UPLOADS_GROUP_TYPE.titlePlural,
            replicationView: null,
            syncValues: { total: 30, success: 20, failed: 5 },
            verificationValues: { total: 20, success: 20, failed: 0 },
            children: [
              {
                dataTypeTitle: groupUploads.dataTypeTitle,
                namePlural: groupUploads.namePlural,
                titlePlural: groupUploads.titlePlural,
                replicationView: replicationPath(groupUploads.namePlural),
                syncValues: { total: 10, success: 10, failed: 0 },
                verificationValues: null,
              },
              {
                dataTypeTitle: projectUploads.dataTypeTitle,
                namePlural: projectUploads.namePlural,
                titlePlural: projectUploads.titlePlural,
                replicationView: replicationPath(projectUploads.namePlural),
                syncValues: { total: 20, success: 10, failed: 5 },
                verificationValues: { total: 20, success: 20, failed: 0 },
              },
            ],
          },
        ]);
      });

      describe('when a group is toggled in one layout', () => {
        beforeEach(() => {
          findGeoDesktopReplicationDetails().vm.$emit('toggle-group', {
            namePlural: MOCK_UPLOADS_GROUP_TYPE.namePlural,
          });
        });

        it('expands the group in both the desktop and mobile layouts', () => {
          expect(findGeoDesktopReplicationDetails().props('expandedGroups')).toStrictEqual([
            MOCK_UPLOADS_GROUP_TYPE.namePlural,
          ]);
          expect(findGeoMobileReplicationDetails().props('expandedGroups')).toStrictEqual([
            MOCK_UPLOADS_GROUP_TYPE.namePlural,
          ]);
        });

        it('collapses the group in both layouts when toggled again', async () => {
          await findGeoMobileReplicationDetails().vm.$emit('toggle-group', {
            namePlural: MOCK_UPLOADS_GROUP_TYPE.namePlural,
          });

          expect(findGeoDesktopReplicationDetails().props('expandedGroups')).toStrictEqual([]);
          expect(findGeoMobileReplicationDetails().props('expandedGroups')).toStrictEqual([]);
        });
      });
    });

    describe('component links', () => {
      describe('when replication is disabled', () => {
        beforeEach(() => {
          createComponent(null, {
            groupedReplicableTypes: () => [
              { ...MOCK_SORTED_REPLICABLE_TYPES[2], replicationEnabled: false },
            ],
          });
        });

        it('renders replicable component title', () => {
          expect(findReplicableComponent().text()).toBe(
            MOCK_SORTED_REPLICABLE_TYPES[2].titlePlural,
          );
        });

        it(`does not render GlLink to secondary replication view`, () => {
          expect(findReplicableComponentLink().exists()).toBe(false);
        });
      });
    });

    describe.each`
      description              | relativeUrl  | expectedUrl
      ${'with relativeUrl'}    | ${'/gitlab'} | ${`/gitlab${replicationUrl}`}
      ${'without relativeUrl'} | ${''}        | ${replicationUrl}
    `(
      'component links $description when replication is enabled',
      ({ relativeUrl, expectedUrl }) => {
        useConfigurePathHelpers(relativeUrl);

        beforeEach(() => {
          createComponent(null, {
            groupedSyncInfo: () => () => [mockSync],
            groupedReplicableTypes: () => [
              { ...MOCK_SORTED_REPLICABLE_TYPES[1], replicationEnabled: true },
            ],
          });
        });

        it(`renders GlLink to secondary replication view`, () => {
          expect(findReplicableComponentLink().exists()).toBe(true);
          expect(findReplicableComponentLink().attributes('href')).toBe(expectedUrl);
        });
      },
    );
  });
});
