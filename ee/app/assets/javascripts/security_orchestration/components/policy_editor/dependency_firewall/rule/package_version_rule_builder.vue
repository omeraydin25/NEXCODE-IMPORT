<script>
import { GlButton, GlFormCharacterCount, GlFormGroup, GlFormInput } from '@gitlab/ui';
import { s__, __, n__, sprintf } from '~/locale';
import HelpPopover from '~/vue_shared/components/help_popover.vue';
import FieldRow from '../components/field_row.vue';
import { isValidReferenceLink } from '../utils';
import { PACKAGE_VERSION_REASON_MAX_LENGTH, PACKAGE_VERSION_LINK_MAX_LENGTH } from '../constants';

const OPTIONAL_ENTRY_KEYS = ['reason', 'reference_link'];

export default {
  name: 'PackageVersionRuleBuilder',
  components: {
    GlButton,
    GlFormCharacterCount,
    GlFormGroup,
    GlFormInput,
    FieldRow,
    HelpPopover,
  },
  i18n: {
    optionalText: __('(optional)'),
  },
  props: {
    initRule: {
      type: Object,
      required: true,
    },
    isActive: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['changed'],
  reasonMaxLength: PACKAGE_VERSION_REASON_MAX_LENGTH,
  linkMaxLength: PACKAGE_VERSION_LINK_MAX_LENGTH,
  computed: {
    deniedList() {
      return this.initRule.denied || [];
    },
    hasIncompleteRow() {
      return this.deniedList.some(({ name, version }) => !name || !version);
    },
    showIncompleteRow() {
      return this.isActive && (this.hasIncompleteRow || this.deniedList.length === 0);
    },
    hasInvalidLink() {
      return this.deniedList.some((entry) => this.isLinkInvalid(entry));
    },
    showInvalidLink() {
      return this.isActive && this.hasInvalidLink;
    },
    versionHelp() {
      return {
        content: sprintf(
          s__(
            'SecurityOrchestration|An exact version, such as %{exact}, a wildcard, such as %{wildcard}, or a range, such as %{range}.',
          ),
          {
            exact: '4.17.20',
            wildcard: '1.*',
            range: '>=1.0.0 <2.0.0',
          },
        ),
      };
    },
    reasonHelp() {
      return {
        content: sprintf(
          n__(
            'SecurityOrchestration|Shown to developers when this package is blocked. Up to %{max} character.',
            'SecurityOrchestration|Shown to developers when this package is blocked. Up to %{max} characters.',
            PACKAGE_VERSION_REASON_MAX_LENGTH,
          ),
          {
            max: PACKAGE_VERSION_REASON_MAX_LENGTH,
          },
        ),
      };
    },
    linkHelp() {
      return {
        content: s__(
          'SecurityOrchestration|Stored with the rule. Must start with http:// or https://.',
        ),
      };
    },
    invalidLinkMessage() {
      return sprintf(
        n__(
          'SecurityOrchestration|Enter a link of up to %{max} character that starts with http:// or https://.',
          'SecurityOrchestration|Enter a link of up to %{max} characters that starts with http:// or https://.',
          PACKAGE_VERSION_LINK_MAX_LENGTH,
        ),
        { max: PACKAGE_VERSION_LINK_MAX_LENGTH },
      );
    },
  },
  methods: {
    emitDenied(denied) {
      this.$emit('changed', { ...this.initRule, denied });
    },
    updateEntry(index, key, value) {
      this.emitDenied(
        this.deniedList.map((entry, i) => {
          if (i !== index) return entry;

          const updated = { ...entry, [key]: value };
          if (OPTIONAL_ENTRY_KEYS.includes(key) && !value) delete updated[key];
          return updated;
        }),
      );
    },
    addRow() {
      this.emitDenied([...this.deniedList, { name: '', version: '' }]);
    },
    removeRow(index) {
      this.emitDenied(this.deniedList.filter((_, i) => i !== index));
    },
    isFieldInvalid(entry, key) {
      return this.isActive && !entry[key];
    },
    isReasonTooLong(entry) {
      return (entry.reason || '').length > PACKAGE_VERSION_REASON_MAX_LENGTH;
    },
    isLinkInvalid(entry) {
      return (
        Boolean(entry.reference_link) &&
        (!isValidReferenceLink(entry.reference_link) ||
          entry.reference_link.length > PACKAGE_VERSION_LINK_MAX_LENGTH)
      );
    },
    fieldId(field, index) {
      return `package-version-${field}-input-${index}`;
    },
    labelTextId(field, index) {
      return `package-version-${field}-label-${index}`;
    },
    countTextId(index) {
      return `package-version-reason-count-${index}`;
    },
    entryAriaLabel(index) {
      return sprintf(s__('SecurityOrchestration|Package (row %{row})'), { row: index + 1 });
    },
    removeAriaLabel({ name, version }) {
      const packageLabel = [name, version].filter(Boolean).join(' ');

      return packageLabel
        ? sprintf(s__('SecurityOrchestration|Remove %{package}'), { package: packageLabel }, false)
        : __('Remove');
    },
    remainingCountText(count) {
      return n__('%d character remaining.', '%d characters remaining.', count);
    },
    overLimitText(count) {
      return n__('%d character over limit.', '%d characters over limit.', count);
    },
  },
};
</script>

<template>
  <div class="gl-w-full">
    <field-row
      :label="s__('SecurityOrchestration|Deny these packages')"
      label-id="package-version-packages-label"
      last
      data-testid="packages-field"
    >
      <div
        class="gl-flex gl-flex-col gl-gap-5"
        role="group"
        aria-labelledby="package-version-packages-label"
      >
        <div class="gl-flex gl-flex-col gl-gap-5">
          <div
            v-for="(entry, index) in deniedList"
            :key="index"
            role="group"
            :aria-label="entryAriaLabel(index)"
            class="gl-border-b gl-flex gl-flex-col gl-gap-4 gl-pb-5 last:gl-border-b-0 last:gl-pb-0"
            :data-testid="`package-version-entry-${index}`"
          >
            <div class="gl-flex gl-flex-wrap gl-items-end gl-gap-3">
              <gl-form-group
                :label="s__('SecurityOrchestration|Package name')"
                :label-for="fieldId('name', index)"
                class="gl-mb-0 gl-w-full @md/panel:gl-w-auto @md/panel:gl-grow"
              >
                <gl-form-input
                  :id="fieldId('name', index)"
                  :value="entry.name"
                  trim
                  :aria-invalid="isFieldInvalid(entry, 'name') ? 'true' : null"
                  :aria-describedby="
                    isFieldInvalid(entry, 'name') ? 'package-version-incomplete-row' : null
                  "
                  :data-testid="`package-version-name-${index}`"
                  @input="updateEntry(index, 'name', $event)"
                />
              </gl-form-group>
              <gl-form-group
                :label-for="fieldId('version', index)"
                class="gl-mb-0 gl-w-full @md/panel:gl-w-auto @md/panel:gl-grow"
              >
                <template #label>
                  <span :id="labelTextId('version', index)">{{
                    s__('SecurityOrchestration|Package version')
                  }}</span>
                  <help-popover
                    icon="information-o"
                    trigger-class="!gl-text-subtle"
                    :aria-label="s__('SecurityOrchestration|Package version help')"
                    :options="versionHelp"
                    :data-testid="`package-version-version-help-${index}`"
                  />
                </template>
                <gl-form-input
                  :id="fieldId('version', index)"
                  :value="entry.version"
                  trim
                  :aria-labelledby="labelTextId('version', index)"
                  :aria-invalid="isFieldInvalid(entry, 'version') ? 'true' : null"
                  :aria-describedby="
                    isFieldInvalid(entry, 'version') ? 'package-version-incomplete-row' : null
                  "
                  :data-testid="`package-version-version-${index}`"
                  @input="updateEntry(index, 'version', $event)"
                />
              </gl-form-group>
              <gl-button
                icon="close"
                :aria-label="removeAriaLabel(entry)"
                data-testid="remove-package-row"
                @click="removeRow(index)"
              />
            </div>

            <gl-form-group :label-for="fieldId('reason', index)" class="gl-mb-0 gl-w-full">
              <template #label>
                <span :id="labelTextId('reason', index)"
                  >{{ s__('SecurityOrchestration|Reason') }}
                  <span class="optional-label" data-testid="optional-label">{{
                    $options.i18n.optionalText
                  }}</span></span
                >
                <help-popover
                  icon="information-o"
                  trigger-class="!gl-text-subtle"
                  :aria-label="s__('SecurityOrchestration|Reason help')"
                  :options="reasonHelp"
                  :data-testid="`package-version-reason-help-${index}`"
                />
              </template>
              <gl-form-input
                :id="fieldId('reason', index)"
                :value="entry.reason"
                trim
                :aria-labelledby="labelTextId('reason', index)"
                :maxlength="$options.reasonMaxLength"
                :aria-invalid="isActive && isReasonTooLong(entry) ? 'true' : null"
                :aria-describedby="countTextId(index)"
                :data-testid="`package-version-reason-${index}`"
                @input="updateEntry(index, 'reason', $event)"
              />
              <gl-form-character-count
                :class="{ 'gl-sr-only': !isReasonTooLong(entry) }"
                :value="entry.reason || ''"
                :limit="$options.reasonMaxLength"
                :count-text-id="countTextId(index)"
              >
                <template #remaining-count-text="{ count }">{{
                  remainingCountText(count)
                }}</template>
                <template #over-limit-text="{ count }">{{ overLimitText(count) }}</template>
              </gl-form-character-count>
            </gl-form-group>

            <gl-form-group :label-for="fieldId('link', index)" class="gl-mb-0 gl-w-full">
              <template #label>
                <span :id="labelTextId('link', index)"
                  >{{ s__('SecurityOrchestration|Reference link') }}
                  <span class="optional-label" data-testid="optional-label">{{
                    $options.i18n.optionalText
                  }}</span></span
                >
                <help-popover
                  icon="information-o"
                  trigger-class="!gl-text-subtle"
                  :aria-label="s__('SecurityOrchestration|Reference link help')"
                  :options="linkHelp"
                  :data-testid="`package-version-link-help-${index}`"
                />
              </template>
              <gl-form-input
                :id="fieldId('link', index)"
                :value="entry.reference_link"
                trim
                :aria-labelledby="labelTextId('link', index)"
                :placeholder="s__('SecurityOrchestration|Starts with http:// or https://')"
                :maxlength="$options.linkMaxLength"
                :aria-invalid="isActive && isLinkInvalid(entry) ? 'true' : null"
                :aria-describedby="
                  isActive && isLinkInvalid(entry) ? 'package-version-invalid-link' : null
                "
                :data-testid="`package-version-link-${index}`"
                @input="updateEntry(index, 'reference_link', $event)"
              />
            </gl-form-group>
          </div>
        </div>

        <gl-button icon="plus" class="gl-self-start" data-testid="add-package-row" @click="addRow">
          {{ s__('SecurityOrchestration|Add another') }}
        </gl-button>

        <p
          v-if="showIncompleteRow"
          id="package-version-incomplete-row"
          role="alert"
          class="gl-mb-0 gl-text-danger"
          data-testid="incomplete-package-row"
        >
          {{ s__('SecurityOrchestration|Enter a name and version for every package.') }}
        </p>

        <p
          v-if="showInvalidLink"
          id="package-version-invalid-link"
          role="alert"
          class="gl-mb-0 gl-text-danger"
          data-testid="invalid-package-link"
        >
          {{ invalidLinkMessage }}
        </p>
      </div>
    </field-row>
  </div>
</template>
