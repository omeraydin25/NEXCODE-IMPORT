<script>
import { GlAlert, GlFormGroup, GlCollapsibleListbox } from '@gitlab/ui';
import { debounce } from 'lodash-es';
import { normalizeHeaders } from '@gitlab/frontend-utils';
import { s__, __ } from '~/locale';
import { parseIntPagination } from '~/lib/utils/common_utils';
import { DEBOUNCE_DELAY } from '~/vue_shared/components/filtered_search_bar/constants';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import currentUserNamespace from '~/projects/settings/graphql/queries/current_user_namespace.query.graphql';

export const i18n = {
  GROUPS: __('Groups'),
  USERS: __('Users'),
  ERROR_MESSAGE: s__(
    'ProjectTransfer|An error occurred fetching the transfer locations, please refresh the page and try again.',
  ),
  ALERT_DISMISS_LABEL: __('Dismiss'),
  NO_RESULTS_TEXT: __('No results found.'),
};

export default {
  name: 'TransferLocations',
  components: {
    GlAlert,
    GlFormGroup,
    GlCollapsibleListbox,
  },
  inject: {
    resourceId: {},
    resourcePath: { default: undefined },
  },
  props: {
    value: {
      type: Object,
      required: false,
      default: null,
    },
    groupTransferLocationsApiMethod: {
      type: Function,
      required: true,
    },
    showUserTransferLocations: {
      type: Boolean,
      required: false,
      default: true,
    },
    additionalDropdownItems: {
      type: Array,
      required: false,
      default() {
        return [];
      },
    },
  },
  emits: ['input'],
  data() {
    return {
      searchTerm: '',
      userTransferLocations: [],
      groupTransferLocations: [],
      filteredAdditionalDropdownItems: this.additionalDropdownItems,
      isLoading: false,
      isSearchLoading: false,
      hasError: false,
      page: 1,
      totalPages: 1,
      initialTransferLocationsLoaded: false,
    };
  },
  computed: {
    selectedText() {
      return this.value?.humanName || s__('NamespaceTransfer|Select namespace');
    },
    hasNextPageOfGroups() {
      return this.page < this.totalPages;
    },
    showAdditionalDropdownItems() {
      return !this.isLoading && this.filteredAdditionalDropdownItems.length;
    },
    isLoadingMoreGroups() {
      return this.isLoading && this.initialTransferLocationsLoaded;
    },
    optionGroups() {
      return [
        {
          prefix: 'additional',
          text: __('Other'),
          textSrOnly: true,
          items: this.showAdditionalDropdownItems ? this.filteredAdditionalDropdownItems : [],
        },
        { prefix: 'user', text: this.$options.i18n.USERS, items: this.userTransferLocations },
        {
          prefix: 'group',
          text: this.$options.i18n.GROUPS,
          textSrOnly: !this.showUserTransferLocations,
          items: this.groupTransferLocations,
        },
      ].filter(({ items }) => items.length);
    },
    listboxItems() {
      return this.optionGroups.map(({ prefix, text, textSrOnly, items }) => ({
        text,
        textSrOnly,
        options: items.map((item) => ({ value: `${prefix}-${item.id}`, text: item.humanName })),
      }));
    },
    itemsByValue() {
      return new Map(
        this.optionGroups.flatMap(({ prefix, items }) =>
          items.map((item) => [`${prefix}-${item.id}`, item]),
        ),
      );
    },
    selectedValue() {
      if (!this.value) {
        return null;
      }

      return [...this.itemsByValue].find(([, item]) => item.id === this.value.id)?.[0] ?? null;
    },
  },
  watch: {
    searchTerm() {
      this.page = 1;

      this.debouncedSearch();
    },
  },
  methods: {
    handleSelect(value) {
      this.$emit('input', this.itemsByValue.get(value));
    },
    handleSearch(searchTerm) {
      this.searchTerm = searchTerm.trim();
    },
    async handleShow() {
      if (this.initialTransferLocationsLoaded) {
        return;
      }

      this.isLoading = true;

      [this.groupTransferLocations, this.userTransferLocations] = await Promise.all([
        this.getGroupTransferLocations(),
        this.getUserTransferLocations(),
      ]);

      this.isLoading = false;
      this.initialTransferLocationsLoaded = true;
    },
    async getGroupTransferLocations() {
      try {
        const { data: groupTransferLocations, headers } =
          await this.groupTransferLocationsApiMethod(this.resourceId, {
            page: this.page,
            search: this.searchTerm,
          });

        const { totalPages } = parseIntPagination(normalizeHeaders(headers));
        this.totalPages = totalPages;

        return groupTransferLocations.map(({ id, full_name: humanName, full_path: fullPath }) => ({
          id,
          humanName,
          newPath: this.resourcePath ? `${fullPath}/${this.resourcePath}` : undefined,
        }));
      } catch {
        this.handleError();

        return [];
      }
    },
    async getUserTransferLocations() {
      if (!this.showUserTransferLocations) {
        return [];
      }

      try {
        const {
          data: {
            currentUser: { namespace },
          },
        } = await this.$apollo.query({
          query: currentUserNamespace,
        });

        if (!namespace) {
          return [];
        }

        return [
          {
            id: getIdFromGraphQLId(namespace.id),
            humanName: namespace.fullName,
            newPath: this.resourcePath ? `${namespace.fullPath}/${this.resourcePath}` : undefined,
          },
        ];
      } catch {
        this.handleError();

        return [];
      }
    },
    async handleLoadMoreGroups() {
      this.isLoading = true;
      this.page += 1;

      const groupTransferLocations = await this.getGroupTransferLocations();
      this.groupTransferLocations.push(...groupTransferLocations);

      this.isLoading = false;
    },
    debouncedSearch: debounce(async function debouncedSearch() {
      this.isSearchLoading = true;

      this.groupTransferLocations = await this.getGroupTransferLocations();

      this.filteredAdditionalDropdownItems = this.additionalDropdownItems.filter((dropdownItem) =>
        dropdownItem.humanName.toLowerCase().includes(this.searchTerm.toLowerCase()),
      );

      this.isSearchLoading = false;
    }, DEBOUNCE_DELAY),
    handleError() {
      this.hasError = true;
    },
    handleAlertDismiss() {
      this.hasError = false;
    },
  },
  i18n,
};
</script>
<template>
  <div>
    <gl-alert
      v-if="hasError"
      variant="danger"
      :dismiss-label="$options.i18n.ALERT_DISMISS_LABEL"
      @dismiss="handleAlertDismiss"
      >{{ $options.i18n.ERROR_MESSAGE }}</gl-alert
    >
    <gl-form-group :label="s__('NamespaceTransfer|Select destination namespace')">
      <gl-collapsible-listbox
        :items="listboxItems"
        :selected="selectedValue"
        :toggle-text="selectedText"
        :searching="isSearchLoading || (isLoading && !initialTransferLocationsLoaded)"
        :infinite-scroll="hasNextPageOfGroups"
        :infinite-scroll-loading="isLoadingMoreGroups"
        :no-results-text="$options.i18n.NO_RESULTS_TEXT"
        data-testid="transfer-locations-dropdown"
        searchable
        block
        class="gl-form-input-xl"
        @shown="handleShow"
        @search="handleSearch"
        @select="handleSelect"
        @bottom-reached="handleLoadMoreGroups"
      />
    </gl-form-group>
  </div>
</template>
