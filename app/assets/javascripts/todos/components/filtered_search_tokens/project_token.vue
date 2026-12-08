<script>
import Api from '~/api';
import { glListenersMixin } from '~/lib/utils/vue3compat/gl_listeners_mixin';
import searchTodosProjectsQuery from '../queries/search_todos_projects.query.graphql';
import AsyncToken from './async_token.vue';

export default {
  name: 'ProjectToken',
  components: {
    AsyncToken,
  },
  mixins: [glListenersMixin],
  methods: {
    fetchProjects(search = '') {
      return this.$apollo
        .query({
          query: searchTodosProjectsQuery,
          variables: { search },
        })
        .then(({ data }) => data.projects.nodes);
    },
    fetchProject(projectId) {
      return Api.project(projectId).then(({ data }) => data);
    },
    displayValue(project) {
      return project?.name;
    },
  },
};
</script>

<template>
  <async-token
    :fetch-suggestions="fetchProjects"
    :suggestions-fetch-error="__('There was a problem fetching projects.')"
    :fetch-active-token-value="fetchProject"
    v-bind="$attrs"
    v-on="glListeners()"
  >
    <template #token-value="{ inputValue, activeTokenValue }">
      {{ activeTokenValue ? displayValue(activeTokenValue) : inputValue }}
    </template>
    <template #suggestion-display-name="{ suggestion }">
      {{ suggestion.fullPath }}
    </template>
  </async-token>
</template>
