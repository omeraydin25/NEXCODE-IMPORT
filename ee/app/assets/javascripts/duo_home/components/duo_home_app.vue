<script>
import { defineAsyncComponent } from 'vue';
import BaseLayout from '~/vue_shared/components/base_layout.vue';

const REDUCED_MOTION_QUERY = `(prefers-reduced-motion: reduce)`;
const CHAT_INPUT_SELECTOR = '.agentic-chat-input';

const loadFailureFallback = (unavailableEvent) => ({
  name: 'DuoHomeLoadFailureFallback',
  mounted() {
    this.$emit(unavailableEvent);
  },
  render(h) {
    return h('div');
  },
});

// transitionend bubbles, so only the element's own transform counts; an
// interrupted transition fires transitioncancel instead.
const whenTransformLands = (element, done) => {
  // With transitions switched off (the disable_animations setting), none ever ends.
  const durations = window.getComputedStyle(element).transitionDuration.split(',');
  if (durations.every((duration) => parseFloat(duration) === 0)) {
    done();
    return;
  }

  const land = (event) => {
    if (event.target !== element || event.propertyName !== 'transform') return;

    element.removeEventListener('transitionend', land);
    element.removeEventListener('transitioncancel', land);
    done();
  };

  element.addEventListener('transitionend', land);
  element.addEventListener('transitioncancel', land);
};

export default {
  name: 'DuoHomeApp',
  components: {
    BaseLayout,
    // A failed chunk load falls back to a stub that reports the surface unavailable.
    DuoHomeChat: defineAsyncComponent(() =>
      import('./duo_home_chat.vue').catch(() => loadFailureFallback('chat-unavailable')),
    ),
    DuoHomeSessions: defineAsyncComponent(() =>
      import('./duo_home_sessions.vue').catch(() => loadFailureFallback('sessions-unavailable')),
    ),
  },
  data() {
    return {
      chatStarted: false,
      chatUnavailable: false,
      sessionsUnavailable: false,
      sessionCount: 0,
      prefersReducedMotion: window.matchMedia?.(REDUCED_MOTION_QUERY).matches ?? false,
      travelling: false,
      travelOffset: null,
      settling: false,
      settleOffset: null,
    };
  },
  computed: {
    showEmbeddedChat() {
      return !this.chatUnavailable;
    },
    distractionFree() {
      return this.chatStarted;
    },
    // Only sessions that need the user are shown. With none, the page is the
    // prompt alone, centred in the column.
    hasSessions() {
      return !this.sessionsUnavailable && this.sessionCount > 0;
    },
    centred() {
      return !this.chatStarted && !this.hasSessions;
    },
    motionStyle() {
      return {
        ...(this.travelOffset && { '--duo-home-travel-offset': this.travelOffset }),
        ...(this.settleOffset && { '--duo-home-settle-offset': this.settleOffset }),
      };
    },
  },
  methods: {
    // Sessions arrive after the first paint, so the prompt glides between the
    // centred and the top position instead of jumping when they land.
    async onSessionsCount(count) {
      const wasCentred = this.centred;
      const { prompt } = this.$refs;
      const before = prompt?.getBoundingClientRect().top;

      this.sessionCount = count;

      if (this.centred === wasCentred || this.prefersReducedMotion || before === undefined) return;

      this.settling = true;
      await this.$nextTick();

      const moved = before - prompt.getBoundingClientRect().top;
      if (!moved) {
        this.settling = false;
        return;
      }

      this.settleOffset = `${moved}px`;
      await this.$nextTick();
      prompt.getBoundingClientRect();
      this.settleOffset = null;
      await this.$nextTick();

      whenTransformLands(prompt, () => {
        this.settling = false;
      });
    },
    // An emptied thread (/new, /reset, or /clear) is the landing page again.
    onChatCleared() {
      if (!this.chatStarted) return;

      this.travelOffset = null;
      this.travelling = false;
      this.chatStarted = false;
    },
    // Layout cannot be transitioned, so the composer's travel down the re-flowed
    // column is played back as a transform: measured here, played by duo_home.scss.
    // Only transforms animate, so the feed's rows are never re-laid-out mid-flight.
    async onChatStarted() {
      // The chat emits this for every message the user sends, not just the
      // first. Only the first one moves the page, and re-running the travel
      // would slide the whole conversation on every send.
      if (this.chatStarted) return;

      const input = this.$el.querySelector(CHAT_INPUT_SELECTOR);
      const before = input?.getBoundingClientRect().top;

      this.travelling = !this.prefersReducedMotion && before !== undefined;
      this.chatStarted = true;
      await this.$nextTick();

      if (!this.travelling) return;

      const travelled = before - input.getBoundingClientRect().top;
      if (!travelled) {
        this.travelling = false;
        return;
      }

      // Invert: draw the composer back where it was before the new layout paints.
      this.travelOffset = `${travelled}px`;
      await this.$nextTick();

      // Reading the box commits the inverted position, so releasing it below
      // animates instead of collapsing into the same frame.
      input.getBoundingClientRect();

      this.travelOffset = null;
      await this.$nextTick();

      whenTransformLands(input, () => {
        this.travelling = false;
      });
    },
  },
};
</script>

<template>
  <div
    class="duo-home-app"
    :class="{
      'is-chatting': chatStarted,
      'is-travelling': travelling,
      'is-travel-inverted': Boolean(travelOffset),
      'is-centred': centred,
      'is-settling': settling,
      'is-settle-inverted': Boolean(settleOffset),
    }"
    :style="motionStyle"
  >
    <div class="gl-h-full gl-px-6">
      <base-layout :heading="s__('DuoHome|GitLab Duo home')" page-heading-sr-only>
        <template #content>
          <div
            class="duo-home-column gl-relative gl-mx-auto gl-flex gl-w-full gl-max-w-75 gl-flex-col gl-pb-9"
            data-testid="duo-home-column"
          >
            <section
              v-if="showEmbeddedChat"
              ref="prompt"
              class="duo-home-prompt gl-flex gl-shrink-0 gl-flex-col"
              :class="{ 'gl-min-h-0 gl-grow': chatStarted }"
              data-testid="duo-home-embedded-chat"
            >
              <duo-home-chat
                :class="{ 'gl-h-full gl-min-h-20 gl-grow': chatStarted }"
                @chat-started="onChatStarted"
                @chat-cleared="onChatCleared"
                @chat-unavailable="chatUnavailable = true"
              />
            </section>
            <section v-else class="gl-shrink-0" data-testid="duo-home-chat-placeholder">
              <h2 class="gl-mb-2 gl-mt-0 gl-text-base gl-font-semibold gl-text-default">
                {{ s__('DuoHome|Chat with GitLab Duo') }}
              </h2>
              <p class="gl-m-0 gl-text-subtle">
                {{ s__("DuoHome|GitLab Duo Chat couldn't load. Refresh the page to try again.") }}
              </p>
            </section>
            <transition name="duo-home-feed">
              <section
                v-if="!distractionFree"
                v-show="hasSessions"
                class="duo-home-feed gl-mt-12 gl-flex gl-min-h-0 gl-grow gl-flex-col @md:gl-mt-9"
                :aria-label="s__('DuoHome|Sessions')"
                data-testid="duo-home-sessions"
              >
                <duo-home-sessions
                  class="gl-h-full"
                  @sessions-unavailable="sessionsUnavailable = true"
                  @sessions-available="sessionsUnavailable = false"
                  @sessions-count="onSessionsCount"
                />
              </section>
            </transition>
          </div>
        </template>
      </base-layout>
    </div>
  </div>
</template>
