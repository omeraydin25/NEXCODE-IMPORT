import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';

export default {
  mixins: [glFeatureFlagsMixin()],
  computed: {
    duoCodeReviewLevelChoiceEnabled() {
      return Boolean(this.glFeatures.duoCodeReviewStandardFlow);
    },
  },
};
