import { showDisableTwoFactorModal, hideDisableTwoFactorModal } from 'ee/members/store/actions';
import * as types from 'ee/members/store/mutation_types';
import testAction from 'helpers/vuex_action_helper';

describe('Vuex members actions', () => {
  describe('disable two factor confirmation modal', () => {
    const state = {
      disableTwoFactorModalData: null,
      disableTwoFactorModalVisible: false,
    };

    describe('showDisableTwoFactorModal', () => {
      it(`commits ${types.SHOW_DISABLE_TWO_FACTOR_MODAL} mutation`, () => {
        const modalData = { userID: 5, name: 'John Malone' };
        return testAction(showDisableTwoFactorModal, modalData, state, [
          {
            type: types.SHOW_DISABLE_TWO_FACTOR_MODAL,
            payload: modalData,
          },
        ]);
      });
    });

    describe('hideDisableTwoFactorModal', () => {
      it(`commits ${types.HIDE_DISABLE_TWO_FACTOR_MODAL} mutation`, () => {
        return testAction(hideDisableTwoFactorModal, {}, state, [
          {
            type: types.HIDE_DISABLE_TWO_FACTOR_MODAL,
          },
        ]);
      });
    });
  });
});
