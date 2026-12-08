<script>
import { GlDatepicker, GlFormGroup } from '@gitlab/ui';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { newWorkItemId } from '~/work_items/utils';
import WorkItemSidebarWidget from '~/work_items/components/shared/work_item_sidebar_widget.vue';
import { CUSTOM_FIELDS_TYPE_DATE, I18N_WORK_ITEM_ERROR_UPDATING } from '~/work_items/constants';
import updateWorkItemCustomFieldsMutation from 'ee/work_items/graphql/update_work_item_custom_fields.mutation.graphql';
import { localeDateFormat, newDate, toISODateFormat } from '~/lib/utils/datetime_utility';
import { sprintf } from '~/locale';

export default {
  name: 'WorkItemCustomFieldsDate',
  components: {
    GlDatepicker,
    GlFormGroup,
    WorkItemSidebarWidget,
  },
  props: {
    workItemId: {
      type: String,
      required: true,
    },
    workItemType: {
      type: String,
      required: false,
      default: '',
    },
    canUpdate: {
      type: Boolean,
      required: false,
      default: false,
    },
    customField: {
      type: Object,
      required: true,
    },
  },
  emits: ['error', 'update-widget-draft'],
  data() {
    return {
      isUpdating: false,
      date: null,
    };
  },
  computed: {
    customFieldId() {
      return this.customField.customField?.id;
    },
    customFieldName() {
      return this.customField.customField?.name;
    },
    savedValue() {
      return this.customField.value ?? null;
    },
    formattedValue() {
      return this.savedValue ? localeDateFormat.asDate.format(newDate(this.savedValue)) : null;
    },
    inputId() {
      return `custom-field-date-input-${getIdFromGraphQLId(this.customFieldId)}`;
    },
    displayWidget() {
      return this.customField.customField?.fieldType === CUSTOM_FIELDS_TYPE_DATE;
    },
  },
  watch: {
    savedValue: {
      immediate: true,
      handler() {
        this.resetDate();
      },
    },
  },
  methods: {
    cancelEditing(stopEditing) {
      this.resetDate();
      stopEditing();
    },
    clearDate() {
      this.date = null;
    },
    resetDate() {
      this.date = newDate(this.savedValue);
    },
    focusDatepicker() {
      // Focus after the Edit click ends. Otherwise Pikaday closes the calendar on that same click.
      requestAnimationFrame(() => this.$refs.datepicker?.focus());
    },
    async updateDate() {
      if (!this.canUpdate) return;

      const dateValue = this.date ? toISODateFormat(this.date) : null;

      if (dateValue === this.savedValue) {
        return;
      }

      this.isUpdating = true;

      if (this.workItemId === newWorkItemId(this.workItemType)) {
        this.$emit('update-widget-draft', {
          customField: {
            id: this.customFieldId,
            dateValue,
          },
        });

        this.isUpdating = false;
        return;
      }

      await this.$apollo
        .mutate({
          mutation: updateWorkItemCustomFieldsMutation,
          variables: {
            input: {
              id: this.workItemId,
              customFieldsWidget: [
                {
                  customFieldId: this.customFieldId,
                  dateValue,
                },
              ],
            },
          },
        })
        .then(({ data }) => {
          if (data.workItemUpdate.errors.length) {
            throw new Error(data.workItemUpdate.errors.join('\n'));
          }
        })
        .catch((error) => {
          this.resetDate();
          this.$emit(
            'error',
            sprintf(I18N_WORK_ITEM_ERROR_UPDATING, {
              workItemType: this.workItemType,
            }),
          );
          Sentry.captureException(error);
        })
        .finally(() => {
          this.isUpdating = false;
        });
    },
  },
};
</script>

<template>
  <work-item-sidebar-widget
    v-if="displayWidget"
    :can-update="canUpdate"
    :is-updating="isUpdating"
    @start-editing="focusDatepicker"
    @stop-editing="updateDate"
  >
    <template #title>
      {{ customFieldName }}
    </template>
    <template #content>
      <div v-if="formattedValue" data-testid="custom-field-value">{{ formattedValue }}</div>
      <div v-else class="gl-text-subtle" data-testid="custom-field-value">{{ __('None') }}</div>
    </template>
    <template #editing-content="{ stopEditing }">
      <div class="gl-pt-2" @keydown.exact.esc.stop="cancelEditing(stopEditing)">
        <gl-form-group
          :label="customFieldName"
          :label-for="inputId"
          label-sr-only
          class="work-item-date-input gl-m-0"
        >
          <gl-datepicker
            ref="datepicker"
            v-model="date"
            class="work-item-datepicker gl-max-w-20"
            container="body"
            :disabled="isUpdating"
            :input-id="inputId"
            show-clear-button
            :target="null"
            data-testid="custom-field-date-picker"
            @clear="clearDate"
          />
        </gl-form-group>
      </div>
    </template>
  </work-item-sidebar-widget>
</template>
