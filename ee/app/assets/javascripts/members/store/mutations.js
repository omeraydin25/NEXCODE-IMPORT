import CEMutations from '~/members/store/mutations';
import * as types from './mutation_types';

export default {
  ...CEMutations,
  [types.SHOW_DISABLE_TWO_FACTOR_MODAL](state, modalData) {
    state.disableTwoFactorModalData = modalData;
    state.disableTwoFactorModalVisible = true;
  },
  [types.HIDE_DISABLE_TWO_FACTOR_MODAL](state) {
    state.disableTwoFactorModalData = null;
    state.disableTwoFactorModalVisible = false;
  },
};
