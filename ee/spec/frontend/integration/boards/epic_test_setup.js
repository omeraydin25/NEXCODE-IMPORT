import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { mountBoardApp } from './test_setup';
// Imported after test_setup, so its vuedraggable mock also reaches the epic boards bundle.
// eslint-disable-next-line import-x/order
import initEpicBoardsApp from 'ee/epic_boards';

/**
 * Boots the group epic boards page bundle.
 *
 * @param {Object} options
 * @param {string} options.fullPath - the board's group.
 * @param {string} options.boardId - the board's global id.
 */
export const mountEpicBoardApp = ({ fullPath, boardId }) =>
  mountBoardApp({
    boardType: 'group',
    fullPath,
    boardsPath: 'epic_boards',
    bootstrap: initEpicBoardsApp,
    dataset: {
      boardId: getIdFromGraphQLId(boardId).toString(),
      epicFeatureAvailable: 'true',
      canCreateEpic: 'true',
    },
  });
