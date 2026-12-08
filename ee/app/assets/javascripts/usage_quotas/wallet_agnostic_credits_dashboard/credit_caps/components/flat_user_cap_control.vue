<script>
import {
  GlBadge,
  GlButton,
  GlCard,
  GlFormGroup,
  GlFormInputGroup,
  GlInputGroupText,
  GlToggle,
} from '@gitlab/ui';
import { normalizeCapAmount } from '../utils';

export default {
  name: 'CreditCapsFlatUserCapControl',
  components: {
    GlBadge,
    GlButton,
    GlCard,
    GlFormGroup,
    GlFormInputGroup,
    GlInputGroupText,
    GlToggle,
  },
  props: {
    flatUserCap: {
      type: Number,
      required: false,
      default: undefined,
    },
    flatUserCapEnabled: {
      type: Boolean,
      required: false,
      default: undefined,
    },
    dailyCap: {
      type: Number,
      required: false,
      default: null,
    },
    dailyCapEnabled: {
      type: Boolean,
      required: false,
      default: null,
    },
    showDailyCap: {
      type: Boolean,
      required: false,
      default: false,
    },
    isSaving: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['save'],
  data() {
    return {
      draftFlatUserCap: this.flatUserCap,
      draftFlatUserCapEnabled: this.flatUserCapEnabled,
      draftDailyCap: this.dailyCap,
      draftDailyCapEnabled: this.dailyCapEnabled,
    };
  },
  computed: {
    isMonthlyAmountRequired() {
      if (!this.showDailyCap || this.draftFlatUserCapEnabled) return true;

      // Saving needs at least one amount.
      return normalizeCapAmount(this.draftDailyCap) === null;
    },
  },
  watch: {
    flatUserCap(val) {
      this.draftFlatUserCap = val;
    },
    flatUserCapEnabled(val) {
      this.draftFlatUserCapEnabled = val;
    },
    dailyCap(val) {
      this.draftDailyCap = val;
    },
    dailyCapEnabled(val) {
      this.draftDailyCapEnabled = val;
    },
  },
  methods: {
    onSubmit() {
      // An emptied amount keeps the saved one, so enforcement can be turned off without an amount.
      if (normalizeCapAmount(this.draftFlatUserCap) === null) {
        this.draftFlatUserCap = this.flatUserCap ?? null;
      }
      if (normalizeCapAmount(this.draftDailyCap) === null)
        this.draftDailyCap = this.dailyCap ?? null;

      const flatUserCap = normalizeCapAmount(this.draftFlatUserCap);
      const dailyCap = this.showDailyCap ? normalizeCapAmount(this.draftDailyCap) : null;
      const values = {
        ...(flatUserCap === null
          ? {}
          : { flatUserCap, flatUserCapEnabled: this.draftFlatUserCapEnabled ?? false }),
        ...(dailyCap === null
          ? {}
          : { dailyCap, dailyCapEnabled: this.draftDailyCapEnabled ?? false }),
      };

      if (Object.keys(values).length) this.$emit('save', values);
    },
  },
};
</script>

<template>
  <gl-card data-testid="flat-user-cap-control">
    <template #header>
      <div class="gl-flex gl-items-center gl-justify-between gl-gap-3">
        <div>
          <h2 class="gl-heading-scale-500 gl-mb-1">{{ s__('UsageBilling|Default caps') }}</h2>
          <p class="gl-mb-0 gl-text-sm gl-text-subtle">
            <template v-if="showDailyCap">
              {{
                s__(
                  'UsageBilling|Apply to all users unless an override replaces them. Daily caps count all usage, including usage covered by included credits. Usage is recorded with a short delay, so users might slightly exceed a cap.',
                )
              }}
            </template>
            <template v-else>
              {{ s__('UsageBilling|Apply to all users unless an override replaces them.') }}
            </template>
          </p>
        </div>

        <div class="gl-flex gl-flex-wrap gl-justify-end gl-gap-2">
          <gl-badge
            :variant="flatUserCapEnabled ? 'info' : 'neutral'"
            data-testid="cap-status-badge"
          >
            <template v-if="flatUserCapEnabled">{{
              s__('UsageBilling|Monthly cap enabled')
            }}</template>
            <template v-else>{{ s__('UsageBilling|Monthly cap disabled') }}</template>
          </gl-badge>
          <gl-badge
            v-if="showDailyCap"
            :variant="dailyCapEnabled ? 'info' : 'neutral'"
            data-testid="daily-cap-status-badge"
          >
            <template v-if="dailyCapEnabled">{{ s__('UsageBilling|Daily cap enabled') }}</template>
            <template v-else>{{ s__('UsageBilling|Daily cap disabled') }}</template>
          </gl-badge>
        </div>
      </div>
    </template>

    <template #default>
      <form @submit.prevent="onSubmit">
        <div class="gl-flex gl-flex-wrap gl-gap-5" data-testid="monthly-cap-row">
          <gl-form-group :label="s__('UsageBilling|Monthly cap')" class="gl-mb-0">
            <label for="flat-user-cap-input" class="gl-sr-only">
              {{ s__('UsageBilling|Monthly cap amount in credits') }}
            </label>
            <gl-form-input-group
              id="flat-user-cap-input"
              v-model.number="draftFlatUserCap"
              :required="isMonthlyAmountRequired"
              :placeholder="showDailyCap ? s__('UsageBilling|Not set') : null"
              type="number"
              min="0"
              step="1"
              :disabled="isSaving"
              data-testid="cap-amount-input"
              class="gl-w-48"
            >
              <template #append>
                <gl-input-group-text>{{ s__('UsageBilling|credits') }}</gl-input-group-text>
              </template>
            </gl-form-input-group>
            <p class="gl-mb-0 gl-mt-2 gl-text-sm gl-text-subtle">
              {{ s__('UsageBilling|Per user, per month. Resets on the 1st.') }}
            </p>
          </gl-form-group>

          <gl-form-group :label="s__('UsageBilling|Monthly status')" class="gl-mb-0">
            <div class="gl-flex gl-h-7 gl-items-center gl-gap-3">
              <gl-toggle
                v-model="draftFlatUserCapEnabled"
                class="gl-h-7"
                :label="s__('UsageBilling|Enforce monthly cap')"
                label-position="left"
                :disabled="isSaving"
                data-testid="cap-enabled-toggle"
              />
            </div>
            <p class="gl-mb-0 gl-mt-2 gl-text-sm gl-text-subtle">
              {{ s__('UsageBilling|When off, usage is tracked but not blocked.') }}
            </p>
          </gl-form-group>
        </div>

        <div
          v-if="showDailyCap"
          class="gl-mt-5 gl-flex gl-flex-wrap gl-gap-5"
          data-testid="daily-cap-row"
        >
          <gl-form-group :label="s__('UsageBilling|Daily cap')" class="gl-mb-0">
            <label for="daily-user-cap-input" class="gl-sr-only">
              {{ s__('UsageBilling|Daily cap amount in credits') }}
            </label>
            <gl-form-input-group
              id="daily-user-cap-input"
              v-model.number="draftDailyCap"
              :required="draftDailyCapEnabled"
              :placeholder="s__('UsageBilling|Not set')"
              type="number"
              min="0"
              step="1"
              :disabled="isSaving"
              data-testid="daily-cap-amount-input"
              class="gl-w-48"
            >
              <template #append>
                <gl-input-group-text>{{ s__('UsageBilling|credits') }}</gl-input-group-text>
              </template>
            </gl-form-input-group>
            <p class="gl-mb-0 gl-mt-2 gl-text-sm gl-text-subtle">
              {{ s__('UsageBilling|Per user, per day. Resets at 00:00 UTC.') }}
            </p>
          </gl-form-group>

          <gl-form-group :label="s__('UsageBilling|Daily status')" class="gl-mb-0">
            <div class="gl-flex gl-h-7 gl-items-center gl-gap-3">
              <gl-toggle
                v-model="draftDailyCapEnabled"
                class="gl-h-7"
                :label="s__('UsageBilling|Enforce daily cap')"
                label-position="left"
                :disabled="isSaving"
                data-testid="daily-cap-enabled-toggle"
              />
            </div>
            <p class="gl-mb-0 gl-mt-2 gl-text-sm gl-text-subtle">
              {{
                s__(
                  'UsageBilling|When off, usage is tracked but no daily caps are enforced, including overrides.',
                )
              }}
            </p>
          </gl-form-group>
        </div>

        <div class="gl-mt-5">
          <gl-button
            variant="confirm"
            type="submit"
            :loading="isSaving"
            data-testid="save-button"
            >{{ s__('UsageBilling|Save') }}</gl-button
          >
        </div>
      </form>
    </template>
  </gl-card>
</template>
