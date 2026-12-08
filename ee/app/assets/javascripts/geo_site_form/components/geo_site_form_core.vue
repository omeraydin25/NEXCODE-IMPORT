<script>
import { GlFormGroup, GlFormInput, GlSprintf } from '@gitlab/ui';
// eslint-disable-next-line no-restricted-imports
import { mapActions, mapState } from 'vuex';
import { s__ } from '~/locale';
import { VALIDATION_FIELD_KEYS } from '../constants';
import { validateName, validateUrl } from '../validations';

export default {
  name: 'GeoSiteFormCore',
  components: {
    GlFormGroup,
    GlFormInput,
    GlSprintf,
  },
  props: {
    siteData: {
      type: Object,
      required: true,
    },
  },
  computed: {
    ...mapState(['formErrors']),
    internalUrlDescription() {
      return this.siteData.primary
        ? s__('Geo|The URL of the primary site that is used internally by the secondary sites.')
        : s__('Geo|The URL of the secondary site that is used internally by the primary site.');
    },
  },
  methods: {
    ...mapActions(['setError']),
    checkName() {
      this.setError({ key: VALIDATION_FIELD_KEYS.NAME, error: validateName(this.siteData.name) });
    },
    checkUrl() {
      this.setError({ key: VALIDATION_FIELD_KEYS.URL, error: validateUrl(this.siteData.url) });
    },
  },
};
</script>

<template>
  <section>
    <gl-form-group
      :label="__('Name')"
      label-for="site-name-field"
      :state="Boolean(formErrors.name)"
      :invalid-feedback="formErrors.name"
    >
      <template #description>
        <!-- This property geo_node_name in the gitlab.rb is yet to be updated -->
        <!-- https://gitlab.com/gitlab-org/gitlab/-/issues/335944 -->
        <gl-sprintf
          :message="
            s__(
              'Geo|Must match with the %{codeStart}geo_node_name%{codeEnd} in %{codeStart}/etc/gitlab/gitlab.rb%{codeEnd}.',
            )
          "
        >
          <template #code="{ content }">
            <code>{{ content }}</code>
          </template>
        </gl-sprintf>
      </template>
      <div :class="{ 'is-invalid': Boolean(formErrors.name) }" class="gl-flex gl-items-center">
        <!-- eslint-disable vue/no-mutating-props -->
        <gl-form-input
          id="site-name-field"
          v-model="siteData.name"
          class="gl-col-sm-6 !gl-pr-8"
          :class="{ 'is-invalid': Boolean(formErrors.name) }"
          data-testid="site-name-field"
          type="text"
          @update="checkName"
        />
        <!-- eslint-enable vue/no-mutating-props -->
        <span class="gl-z-2 !-gl-m-7 gl-text-subtle">{{ 255 - siteData.name.length }}</span>
      </div>
    </gl-form-group>
    <section class="form-row">
      <gl-form-group
        class="gl-col-12 gl-col-sm-6"
        :label="s__('Geo|External URL')"
        label-for="site-url-field"
        :state="Boolean(formErrors.url)"
        :invalid-feedback="formErrors.url"
      >
        <template #description>
          <gl-sprintf
            :message="
              s__(
                'Geo|Must match with the %{codeStart}external_url%{codeEnd} in %{codeStart}/etc/gitlab/gitlab.rb%{codeEnd}.',
              )
            "
          >
            <template #code="{ content }">
              <code>{{ content }}</code>
            </template>
          </gl-sprintf>
        </template>
        <div :class="{ 'is-invalid': Boolean(formErrors.url) }" class="gl-flex gl-items-center">
          <!-- eslint-disable vue/no-mutating-props -->
          <gl-form-input
            id="site-url-field"
            v-model="siteData.url"
            class="!gl-pr-8"
            :class="{ 'is-invalid': Boolean(formErrors.url) }"
            data-testid="site-url-field"
            type="text"
            @update="checkUrl"
          />
          <!-- eslint-enable vue/no-mutating-props -->
          <span class="gl-z-2 !-gl-m-7 gl-text-subtle">{{ 255 - siteData.url.length }}</span>
        </div>
      </gl-form-group>
      <gl-form-group
        class="gl-col-12 gl-col-sm-6"
        :label="s__('Geo|Internal URL (optional)')"
        label-for="site-internal-url-field"
        :description="internalUrlDescription"
      >
        <div class="gl-flex gl-items-center">
          <!-- eslint-disable vue/no-mutating-props -->
          <gl-form-input
            id="site-internal-url-field"
            v-model="siteData.internalUrl"
            class="!gl-pr-8"
            type="text"
          />
          <!-- eslint-enable vue/no-mutating-props -->
          <span class="gl-z-2 !-gl-m-7 gl-text-subtle">{{
            255 - siteData.internalUrl.length
          }}</span>
        </div>
      </gl-form-group>
    </section>
  </section>
</template>
