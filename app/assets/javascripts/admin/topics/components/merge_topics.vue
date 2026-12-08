<script>
import { GlAlert, GlButton, GlModal, GlModalDirective, GlSprintf } from '@gitlab/ui';
import { __, s__ } from '~/locale';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import csrf from '~/lib/utils/csrf';
import TopicSelect from './topic_select.vue';

const formId = 'merge-topics-form';

export default {
  name: 'MergeTopics',
  components: {
    GlAlert,
    GlButton,
    GlModal,
    GlSprintf,
    TopicSelect,
  },
  directives: {
    GlModal: GlModalDirective,
  },
  inject: ['path'],
  data() {
    return {
      sourceTopic: {},
      targetTopic: {},
    };
  },
  computed: {
    sourceTopicId() {
      return getIdFromGraphQLId(this.sourceTopic?.id);
    },
    targetTopicId() {
      return getIdFromGraphQLId(this.targetTopic?.id);
    },
    validSelectedTopics() {
      return (
        Object.keys(this.sourceTopic).length &&
        Object.keys(this.targetTopic).length &&
        this.sourceTopic !== this.targetTopic
      );
    },
    actionPrimary() {
      return {
        text: __('Merge'),
        attributes: {
          variant: 'danger',
          disabled: !this.validSelectedTopics,
          type: 'submit',
          form: formId,
        },
      };
    },
  },
  methods: {
    selectSourceTopic(topic) {
      this.sourceTopic = topic;
    },
    selectTargetTopic(topic) {
      this.targetTopic = topic;
    },
  },
  i18n: {
    title: s__('MergeTopics|Merge topics'),
  },
  formId,
  modal: {
    id: 'merge-topics',
    actionSecondary: {
      text: __('Cancel'),
      attributes: {
        variant: 'default',
      },
    },
  },
  csrf,
};
</script>
<template>
  <div>
    <gl-button v-gl-modal="$options.modal.id" category="secondary">{{
      $options.i18n.title
    }}</gl-button>
    <gl-modal
      :title="$options.i18n.title"
      :action-primary="actionPrimary"
      :action-secondary="$options.modal.actionSecondary"
      :modal-id="$options.modal.id"
      size="sm"
    >
      <p>
        {{
          s__(
            'MergeTopics|Move all assigned projects from the source topic to the target topic and remove the source topic.',
          )
        }}
      </p>
      <topic-select
        :selected-topic="sourceTopic"
        :label-text="s__('MergeTopics|Source topic')"
        @click="selectSourceTopic"
      />
      <topic-select
        :selected-topic="targetTopic"
        :label-text="s__('MergeTopics|Target topic')"
        @click="selectTargetTopic"
      />
      <gl-alert
        v-if="validSelectedTopics"
        :title="s__('MergeTopics|Merging topics will cause the following:')"
        :dismissible="false"
        variant="danger"
      >
        <ul>
          <li>
            <gl-sprintf :message="s__('MergeTopics|%{sourceTopic} will be removed')">
              <template #sourceTopic>
                <strong>{{ sourceTopic.name }}</strong>
              </template>
            </gl-sprintf>
          </li>
          <li>
            <gl-sprintf
              :message="s__('MergeTopics|All assigned projects will be moved to %{targetTopic}')"
            >
              <template #targetTopic>
                <strong>{{ targetTopic.name }}</strong>
              </template>
            </gl-sprintf>
          </li>
        </ul>
        {{ s__('MergeTopics|This action cannot be undone.') }}
      </gl-alert>
      <form :id="$options.formId" method="post" :action="path">
        <input type="hidden" name="_method" value="post" />
        <input type="hidden" name="authenticity_token" :value="$options.csrf.token" />
        <input type="hidden" name="source_topic_id" :value="sourceTopicId" />
        <input type="hidden" name="target_topic_id" :value="targetTopicId" />
      </form>
    </gl-modal>
  </div>
</template>
