<script>
import {
  GlAlert,
  GlAvatar,
  GlAvatarLabeled,
  GlButton,
  GlCollapsibleListbox,
  GlIcon,
} from '@gitlab/ui';
import { debounce } from 'lodash-es';
import { n__, s__, sprintf } from '~/locale';
import { fetchPolicies } from '~/lib/graphql';
import { TYPENAME_GROUP } from '~/graphql_shared/constants';
import { convertToGraphQLId, getIdFromGraphQLId } from '~/graphql_shared/utils';
import { DEFAULT_DEBOUNCE_AND_THROTTLE_MS } from '~/lib/utils/constants';
import { isPositiveInteger } from '~/lib/utils/number_utils';
import { getParameterByName, setUrlParams, updateHistory } from '~/lib/utils/url_utility';
import getMemoryGroups from '../graphql/queries/get_memory_groups.query.graphql';

const URL_PARAM = 'group_id';
// Seven two-line rows fit before the menu scrolls, so search starts at eight.
const SEARCH_MIN_GROUPS = 8;
// The server only matches partial terms from three characters up.
const SEARCH_MIN_CHARS = 3;

const i18n = {
  loadError: s__('DuoUserMemory|Unable to load your top-level groups. Refresh the page.'),
  linkUnavailable: s__('DuoUserMemory|The top-level group in the link is not available to you.'),
  selectGroup: s__('DuoUserMemory|Select a top-level group'),
  memoryFor: s__('DuoUserMemory|Memory for: %{name}'),
  accessLost: s__('DuoUserMemory|You no longer have access to this top-level group.'),
};

export default {
  name: 'MemoryGroupSelector',
  components: { GlAlert, GlAvatar, GlAvatarLabeled, GlButton, GlCollapsibleListbox, GlIcon },
  i18n,
  AVATAR_SIZE: 24,
  // Moves the menu by the button's padding and border, so it lines up with the avatar.
  // 8 is the listbox's own default gap below the toggle.
  DROPDOWN_OFFSET: { mainAxis: 8, crossAxis: 13 },
  props: {
    defaultGroupId: { type: String, required: false, default: null },
  },
  emits: ['change'],
  data() {
    return {
      groups: [],
      totalCount: null,
      selectedGroup: null,
      search: '',
      alert: null,
      initialized: false,
      isOpen: false,
    };
  },
  apollo: {
    groups: {
      query: getMemoryGroups,
      variables() {
        return { search: this.search };
      },
      update: (data) => data?.groups?.nodes ?? [],
      result({ data }) {
        // The count of a filtered search must not change the menu shape.
        if (!this.search) this.totalCount = data?.groups?.count ?? null;
      },
      error() {
        this.showAlert(i18n.loadError);
      },
    },
  },
  computed: {
    items() {
      return this.groups.map(({ id, name, fullPath, avatarUrl }) => ({
        value: id,
        text: name,
        fullPath,
        avatarUrl,
        entityId: getIdFromGraphQLId(id),
      }));
    },
    selectedId() {
      return this.selectedGroup?.id ?? null;
    },
    selectedEntityId() {
      return this.selectedId ? getIdFromGraphQLId(this.selectedId) : null;
    },
    singleGroup() {
      return this.totalCount === 1 ? this.groups[0] : null;
    },
    searchable() {
      return this.totalCount >= SEARCH_MIN_GROUPS;
    },
    groupCountText() {
      const count = this.totalCount ?? 0;
      return sprintf(n__('DuoUserMemory|%{count} group', 'DuoUserMemory|%{count} groups', count), {
        count,
      });
    },
    toggleText() {
      if (!this.selectedGroup) return i18n.selectGroup;
      return sprintf(i18n.memoryFor, { name: this.selectedGroup.name }, false);
    },
  },
  watch: {
    singleGroup: 'selectSingleGroup',
  },
  created() {
    this.onSearch = debounce((search) => {
      this.search = search.length >= SEARCH_MIN_CHARS ? search : '';
    }, DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
    this.init();
  },
  beforeUnmount() {
    this.onSearch.cancel();
  },
  methods: {
    async init() {
      try {
        this.setGroup(await this.findInitialGroup());
      } catch {
        this.showAlert(i18n.loadError);
      }
      this.initialized = true;
      this.selectSingleGroup();
    },
    // The group in the URL wins. If the user cannot see it, warn and use the Default group.
    async findInitialGroup() {
      const urlId = getParameterByName(URL_PARAM);
      if (urlId) {
        const group = isPositiveInteger(urlId)
          ? await this.findGroup(convertToGraphQLId(TYPENAME_GROUP, urlId))
          : null;
        if (group) return group;
        this.showAlert(i18n.linkUnavailable, 'warning');
      }
      return this.defaultGroupId ? this.findGroup(this.defaultGroupId) : null;
    },
    selectSingleGroup() {
      if (this.initialized && this.singleGroup && !this.selectedGroup) {
        this.setGroup(this.singleGroup);
      }
    },
    async findGroup(id) {
      const { data } = await this.$apollo.query({
        query: getMemoryGroups,
        variables: { ids: [id] },
        fetchPolicy: fetchPolicies.NETWORK_ONLY,
      });
      return data?.groups?.nodes?.[0] ?? null;
    },
    setGroup(group) {
      this.selectedGroup = group;
      const id = group ? getIdFromGraphQLId(group.id) : null;
      updateHistory({ url: setUrlParams({ [URL_PARAM]: id }), replace: true });
      this.$emit('change', group);
    },
    showAlert(message, variant = 'danger') {
      this.alert = { message, variant };
    },
    onSelect(id) {
      if (id === this.selectedId) return;
      const group = this.groups.find((g) => g.id === id);
      if (!group) return;
      this.alert = null;
      this.setGroup(group);
    },
    // eslint-disable-next-line vue/no-unused-properties -- public API, called through a template ref
    async recheckAccess() {
      const group = this.selectedGroup;
      if (!group) return;
      // A failed check is not proof of lost access, so keep the group.
      if (await this.findGroup(group.id).catch(() => true)) return;
      // The user picked another group during the check, so the result is not about it.
      if (this.selectedGroup?.id !== group.id) return;
      this.showAlert(i18n.accessLost);
      this.setGroup(null);
      this.$apollo.queries.groups.refetch();
    },
  },
};
</script>

<template>
  <div class="gl-border-b gl-mb-5 gl-pb-5">
    <gl-alert v-if="alert" :variant="alert.variant" class="gl-mb-4" @dismiss="alert = null">
      {{ alert.message }}
    </gl-alert>
    <gl-avatar-labeled
      v-if="singleGroup && selectedGroup"
      :label="toggleText"
      :src="selectedGroup.avatarUrl"
      :entity-id="selectedEntityId"
      :entity-name="selectedGroup.name"
      :size="$options.AVATAR_SIZE"
      shape="rect"
      data-testid="single-group"
    />
    <gl-collapsible-listbox
      v-else
      :items="items"
      :selected="selectedId"
      :header-text="s__('DuoUserMemory|Switch top-level group')"
      :search-placeholder="s__('DuoUserMemory|Search groups')"
      :no-results-text="__('No results found')"
      :searching="$apollo.queries.groups.loading"
      :searchable="searchable"
      :dropdown-offset="$options.DROPDOWN_OFFSET"
      is-check-centered
      @search="onSearch"
      @select="onSelect"
      @shown="isOpen = true"
      @hidden="isOpen = false"
    >
      <template #toggle>
        <gl-button
          category="tertiary"
          aria-haspopup="listbox"
          :aria-expanded="String(isOpen)"
          data-testid="group-toggle"
        >
          <gl-avatar
            v-if="selectedGroup"
            :src="selectedGroup.avatarUrl"
            :entity-id="selectedEntityId"
            :entity-name="selectedGroup.name"
            :size="$options.AVATAR_SIZE"
            shape="rect"
            :alt="''"
            class="gl-mr-2 gl-align-middle"
            data-testid="group-toggle-avatar"
          />
          {{ toggleText }}
          <gl-icon name="chevron-down" class="gl-ml-2" />
        </gl-button>
      </template>
      <template #list-item="{ item }">
        <gl-avatar-labeled
          :label="item.text"
          :sub-label="item.fullPath"
          :src="item.avatarUrl"
          :entity-id="item.entityId"
          :entity-name="item.text"
          :size="$options.AVATAR_SIZE"
          shape="rect"
        />
      </template>
      <template #footer>
        <div
          class="gl-border-t gl-px-4 gl-py-3 gl-text-sm gl-text-subtle"
          data-testid="group-count"
        >
          {{ groupCountText }}
        </div>
      </template>
    </gl-collapsible-listbox>
  </div>
</template>
