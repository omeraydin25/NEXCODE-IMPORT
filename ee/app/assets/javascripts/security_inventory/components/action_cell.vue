<script>
import {
  GlDisclosureDropdown,
  GlDisclosureDropdownGroup,
  GlDisclosureDropdownItem,
} from '@gitlab/ui';
import { projectSecurityConfigurationPath } from '~/lib/utils/path_helpers/project';
import { s__ } from '~/locale';
import { groupSecurityVulnerabilitiesPath } from 'ee/lib/utils/path_helpers/group';
import { projectSecurityVulnerabilityReportIndexPath } from 'ee/lib/utils/path_helpers/project';
import { isSubGroup } from '../utils';

export default {
  name: 'ActionCell',
  components: {
    GlDisclosureDropdown,
    GlDisclosureDropdownGroup,
    GlDisclosureDropdownItem,
  },
  inject: ['canManageAttributes', 'canApplyProfiles'],
  props: {
    item: {
      type: Object,
      required: true,
    },
  },
  emits: ['open-scanners-drawer', 'open-attributes-drawer'],
  methods: {
    securityConfigurationPath(item) {
      if (!item?.fullPath) return '#';
      return projectSecurityConfigurationPath(item.fullPath);
    },
    vulnerabilityReportPath(item) {
      if (!item?.fullPath) return '#';

      return isSubGroup(item)
        ? groupSecurityVulnerabilitiesPath(item.fullPath)
        : projectSecurityVulnerabilityReportIndexPath(item.fullPath);
    },
    firstSectionActions(item) {
      const isGroup = isSubGroup(item);

      const items = [];

      if (this.canApplyProfiles) {
        if (isGroup) {
          items.push({
            text: s__('SecurityInventory|Manage security scanners for subgroup projects'),
            action: () => this.$emit('open-scanners-drawer', item.id),
          });
        }
      }

      return items;
    },
    secondSectionActions(item) {
      const hasWebPath = Boolean(item?.webPath);
      const isGroup = isSubGroup(item);

      const items = [];

      items.push({
        text: isGroup
          ? s__('SecurityInventory|View subgroup')
          : s__('SecurityInventory|View project'),
        href: hasWebPath ? item.webPath : '#',
      });
      items.push({
        text: s__('SecurityInventory|View vulnerability report'),
        href: this.vulnerabilityReportPath(item),
      });

      if (!isGroup) {
        items.push({
          text: s__('SecurityInventory|Manage security configuration'),
          href: this.securityConfigurationPath(item),
        });
        if (this.canManageAttributes) {
          items.push({
            text: s__('SecurityInventory|Edit security attributes'),
            action: () => this.$emit('open-attributes-drawer', item),
          });
        }
      }

      return items;
    },
  },
};
</script>
<template>
  <gl-disclosure-dropdown
    category="tertiary"
    variant="default"
    size="small"
    icon="ellipsis_v"
    no-caret
  >
    <gl-disclosure-dropdown-item
      v-for="(action, index) in firstSectionActions(item)"
      :key="`primary-action-${index}`"
      :item="action"
    />
    <gl-disclosure-dropdown-group :bordered="firstSectionActions(item).length > 0">
      <gl-disclosure-dropdown-item
        v-for="(action, index) in secondSectionActions(item)"
        :key="`secondary-action-${index}`"
        :item="action"
      />
    </gl-disclosure-dropdown-group>
  </gl-disclosure-dropdown>
</template>
