import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { parseBoolean } from '@gitlab/frontend-utils';
import { createAlert } from '~/alert';
import { apolloProvider } from '~/graphql_shared/issuable_client';
import { convertToGraphQLId } from '~/graphql_shared/utils';
import { getLocationHash } from '~/lib/utils/url_utility';
import { __ } from '~/locale';
import { pinia } from '~/pinia/instance';
import { useNotes } from '~/notes/store/legacy_notes';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import NotesApp from './components/notes_app.vue';
import { getNotesFilterData } from './utils/get_notes_filter_data';

export default ({ editorAiActions = [] } = {}) => {
  const el = document.getElementById('js-vue-notes');
  if (!el) {
    return;
  }

  Vue.use(VueApollo);

  const notesFilterProps = getNotesFilterData(el);
  const showTimelineViewToggle = parseBoolean(el.dataset.showTimelineViewToggle);

  const notesDataset = el.dataset;
  const parsedUserData = JSON.parse(notesDataset.currentUserData);
  const noteableData = JSON.parse(notesDataset.noteableData);
  let currentUserData = {};

  noteableData.noteableType = notesDataset.noteableType;
  noteableData.targetType = notesDataset.targetType;
  noteableData.discussion_locked = parseBoolean(noteableData.discussion_locked);

  if (parsedUserData) {
    currentUserData = {
      id: parsedUserData.id,
      name: parsedUserData.name,
      username: parsedUserData.username,
      avatar_url: parsedUserData.avatar_path || parsedUserData.avatar_url,
      path: parsedUserData.path,
      can_add_timeline_events: parseBoolean(notesDataset.canAddTimelineEvents),
    };
  }

  const notesData = JSON.parse(notesDataset.notesData);

  const notesStore = useNotes();
  notesStore.setNotesData(notesData);
  notesStore.setNoteableData(noteableData);
  notesStore.setUserData(currentUserData);
  notesStore.setTargetNoteHash(getLocationHash());
  notesStore.fetchNotes().catch((error) =>
    createAlert({
      message: __('Something went wrong while fetching comments. Please try again.'),
      captureError: true,
      error,
    }),
  );

  initVueApp({
    el,
    name: 'NotesRoot',
    pinia,
    apolloProvider,
    provide: {
      showTimelineViewToggle,
      inDetailLayout: parseBoolean(notesDataset.detailLayout),
      reportAbusePath: notesDataset.reportAbusePath,
      newCommentTemplatePaths: JSON.parse(notesDataset.newCommentTemplatePaths),
      resourceGlobalId: convertToGraphQLId(noteableData.noteableType, noteableData.id),
      legacyEditorAiActions: editorAiActions.map((factory) => factory(noteableData)),
      newCustomEmojiPath: notesDataset.newCustomEmojiPath,
    },
    component: NotesApp,
    props: {
      noteableData,
      notesData,
      ...notesFilterProps,
    },
  });
};
