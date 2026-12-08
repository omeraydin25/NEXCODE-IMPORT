<script>
import { GlAttributeList } from '@gitlab/ui';
import { s__ } from '~/locale';
import { formatDate } from '~/lib/utils/datetime_utility';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import { LONG_DATE_FORMAT_WITH_TZ } from '~/vue_shared/constants';

const EM_DASH = '—';

// GlAttributeList validates that every item's `text` is a String, so ids and
// other non-string values have to be coerced before they reach it.
const displayValue = (value) =>
  value === null || value === undefined || value === '' ? EM_DASH : String(value);

export default {
  name: 'SummarySection',
  components: {
    CrudComponent,
    GlAttributeList,
  },
  props: {
    event: {
      type: Object,
      required: true,
    },
    targetType: {
      type: String,
      required: false,
      default: '',
    },
    targetDetails: {
      type: String,
      required: false,
      default: '',
    },
  },
  computed: {
    items() {
      const { event } = this;

      const rows = [
        {
          label: s__('AgentArtifacts|Author ID'),
          text: displayValue(event.author?.id ? getIdFromGraphQLId(event.author.id) : null),
        },
        {
          label: s__('AgentArtifacts|Author name'),
          text: displayValue(event.author?.name),
        },
      ];

      if (event.humanAuthor) {
        rows.push(
          {
            label: s__('AgentArtifacts|Human author ID'),
            text: displayValue(
              event.humanAuthor.id ? getIdFromGraphQLId(event.humanAuthor.id) : null,
            ),
          },
          {
            label: s__('AgentArtifacts|Human author name'),
            text: displayValue(event.humanAuthor.name),
          },
        );
      }

      rows.push(
        {
          label: s__('AgentArtifacts|Target type'),
          text: displayValue(this.targetType),
        },
        {
          label: s__('AgentArtifacts|Target details'),
          text: displayValue(this.targetDetails),
        },
        {
          label: s__('AgentArtifacts|Event type'),
          text: displayValue(event.eventName),
        },
        {
          label: s__('AgentArtifacts|IP address'),
          text: displayValue(event.ipAddress),
        },
        {
          label: s__('AgentArtifacts|Timestamp'),
          text: displayValue(
            event.createdAt ? formatDate(event.createdAt, LONG_DATE_FORMAT_WITH_TZ) : null,
          ),
        },
      );

      return rows;
    },
  },
};
</script>

<template>
  <crud-component :title="s__('AgentArtifacts|Summary')" is-collapsible>
    <div class="gl-@container">
      <gl-attribute-list layout="horizontal" :items="items" />
    </div>
  </crud-component>
</template>
