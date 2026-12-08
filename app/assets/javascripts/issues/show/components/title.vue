<script>
import SafeHtml from '~/vue_shared/directives/safe_html';
import animateMixin from '../mixins/animate';

export default {
  name: 'ShowTitle',
  directives: {
    SafeHtml,
  },
  mixins: [animateMixin],
  props: {
    issuableRef: {
      type: [String, Number],
      required: true,
    },
    titleHtml: {
      type: String,
      required: true,
    },
    titleText: {
      type: String,
      required: true,
    },
    inHeading: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  data() {
    return {
      preAnimation: false,
      pulseAnimation: false,
      titleEl: document.querySelector('title'),
    };
  },
  computed: {
    animationClasses() {
      return {
        'issue-realtime-pre-pulse': this.preAnimation,
        'issue-realtime-trigger-pulse': this.pulseAnimation,
      };
    },
  },
  watch: {
    titleHtml() {
      this.setPageTitle();
      this.animateChange();
    },
  },
  methods: {
    setPageTitle() {
      const currentPageTitleScope = this.titleEl.innerText.split('·');
      currentPageTitleScope[0] = `${this.titleText} (${this.issuableRef}) `;
      this.titleEl.textContent = currentPageTitleScope.join('·');
    },
  },
};
</script>

<template>
  <span
    v-if="inHeading"
    v-safe-html="titleHtml"
    :class="animationClasses"
    class="gl-break-words"
    data-testid="issue-title"
    dir="auto"
  ></span>
  <div v-else class="gl-flex gl-flex-col gl-items-start gl-gap-3 gl-pt-3 @md/panel:gl-flex-row">
    <h1
      v-safe-html="titleHtml"
      :class="animationClasses"
      class="title gl-heading-1 !gl-m-0"
      data-testid="issue-title"
      dir="auto"
    ></h1>
    <slot name="actions"></slot>
  </div>
</template>
