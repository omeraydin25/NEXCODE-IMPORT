<script>
import { GlFormGroup, GlSprintf, GlDatepicker, GlLink } from '@gitlab/ui';
import { helpPagePath } from '~/helpers/help_page_helper';
import { localeDateFormat, setUTCTime } from '~/lib/utils/datetime_utility';

export default {
  name: 'PersonalAccessTokenExpirationDate',
  components: {
    GlFormGroup,
    GlSprintf,
    GlDatepicker,
    GlLink,
  },
  inject: ['accessTokenMaxDate', 'accessTokenMinDate'],
  props: {
    value: {
      type: Date,
      required: false,
      default: null,
    },
    error: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: ['input'],
  data() {
    const maxExpirationDate = this.accessTokenMaxDate && setUTCTime(this.accessTokenMaxDate);
    const minExpirationDate = setUTCTime(this.accessTokenMinDate);

    return {
      maxExpirationDate,
      minExpirationDate,
    };
  },
  computed: {
    expirationDate: {
      get() {
        return this.value;
      },
      set(val) {
        this.$emit('input', val);
      },
    },
    formattedMaxDate() {
      return localeDateFormat.asDate.format(this.maxExpirationDate);
    },
    daysBetween() {
      const today = setUTCTime(new Date());
      const diffInMilliseconds = this.maxExpirationDate - today;
      return Math.floor(diffInMilliseconds / (1000 * 60 * 60 * 24));
    },
  },
  methods: {},
  tokenLifetimeHelpPage: helpPagePath('administration/settings/account_and_limit_settings', {
    anchor: 'limit-the-lifetime-of-access-tokens',
  }),
};
</script>

<template>
  <gl-form-group
    :label="s__('AccessTokens|Expiration date')"
    label-for="token-expiration"
    :invalid-feedback="error"
    :state="!error"
    data-testid="expiration-date-field"
  >
    <template #description>
      <span v-if="maxExpirationDate">
        <gl-sprintf
          :message="
            s__(
              'AccessTokens|An administrator has set the %{linkStart}maximum expiration date%{linkEnd} to %{days} days (%{maxDate}).',
            )
          "
        >
          <template #days>{{ daysBetween }}</template>
          <template #maxDate>{{ formattedMaxDate }}</template>
          <template #link="{ content }">
            <gl-link :href="$options.tokenLifetimeHelpPage" target="_blank">{{ content }}</gl-link>
          </template>
        </gl-sprintf>
      </span>
      <span v-else>
        {{ __('Clear the date to create access tokens without expiration.') }}
      </span>
    </template>

    <gl-datepicker
      v-model="expirationDate"
      input-id="token-expiration"
      :show-clear-button="!maxExpirationDate"
      :max-date="maxExpirationDate"
      :min-date="minExpirationDate"
      :state="!error"
      @clear="expirationDate = null"
    />
  </gl-form-group>
</template>
