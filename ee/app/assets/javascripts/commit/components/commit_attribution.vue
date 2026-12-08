<script>
import { GlLink, GlSprintf, GlTruncate } from '@gitlab/ui';
import { isLoggedIn } from '~/lib/utils/common_utils';
import { isValidDate, newDate } from '~/lib/utils/datetime_utility';
import { __, s__ } from '~/locale';
import TimeagoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import UserAvatarImage from '~/vue_shared/components/user_avatar/user_avatar_image.vue';
import timeagoMixin from '~/vue_shared/mixins/timeago';

export const LAYOUT_INLINE = 'inline';
export const LAYOUT_STACKED = 'stacked';

const isPerson = (value) => typeof value?.name === 'string';

export default {
  name: 'CommitAttribution',
  components: {
    GlLink,
    GlSprintf,
    GlTruncate,
    TimeagoTooltip,
    UserAvatarImage,
  },
  mixins: [timeagoMixin],
  props: {
    // { name, email, date, avatarUrl?, webPath?, userId? }
    author: {
      type: Object,
      required: true,
      validator: isPerson,
    },
    committer: {
      type: Object,
      required: true,
      validator: isPerson,
    },
    layout: {
      type: String,
      required: false,
      default: LAYOUT_INLINE,
      validator: (value) => [LAYOUT_INLINE, LAYOUT_STACKED].includes(value),
    },
  },
  computed: {
    isStacked() {
      return this.layout === LAYOUT_STACKED;
    },
    isSamePerson() {
      return this.author.name === this.committer.name && this.author.email === this.committer.email;
    },
    isSameTimeAgo() {
      // Commit dates can fall outside what Date supports, like in TimeagoTooltip.
      const parsable = [this.author.date, this.committer.date].every((date) =>
        isValidDate(newDate(date)),
      );
      if (!parsable) return false;

      return this.timeFormatted(this.author.date) === this.timeFormatted(this.committer.date);
    },
    inlineMessage() {
      if (this.isSamePerson) return __('%{author} authored %{authoredDate}');
      if (this.isSameTimeAgo) {
        return s__(
          'CommitAttribution|%{author} authored and %{committerGroupStart}%{committer} committed %{committedDate}%{committerGroupEnd}',
        );
      }

      return s__(
        'CommitAttribution|%{author} authored %{authoredDate} and %{committerGroupStart}%{committer} committed %{committedDate}%{committerGroupEnd}',
      );
    },
    rows() {
      if (this.isSamePerson) {
        return [{ key: 'author', person: this.author, message: this.inlineMessage }];
      }

      return [
        {
          key: 'author',
          person: this.author,
          message: this.isSameTimeAgo
            ? s__('CommitAttribution|%{author} authored')
            : __('%{author} authored %{authoredDate}'),
        },
        {
          key: 'committer',
          person: this.committer,
          message: s__('CommitAttribution|%{committer} committed %{committedDate}'),
        },
      ];
    },
  },
  methods: {
    nameComponent(person) {
      return person.webPath ? 'gl-link' : 'span';
    },
    // User popovers only open for signed-in users.
    hasUserPopover(person) {
      return Boolean(person.webPath && person.userId && isLoggedIn());
    },
    // The hooks the user popovers look for, as on the flag-off author lines.
    userPopoverAttrs(person) {
      if (!this.hasUserPopover(person)) return {};
      return { class: 'js-user-link', 'data-user-id': person.userId };
    },
  },
};
</script>

<template>
  <div v-if="isStacked" class="gl-flex gl-flex-col gl-gap-3" data-testid="commit-attribution">
    <div
      v-for="{ key, person, message } in rows"
      :key="key"
      class="gl-flex gl-min-w-0 gl-items-center gl-gap-3"
      :data-testid="`commit-${key}-row`"
    >
      <!-- Falls back to the default avatar, so names line up until committers have avatars:
           https://gitlab.com/gitlab-org/gitlab/-/issues/551775 -->
      <user-avatar-image
        :img-src="person.avatarUrl"
        img-alt=""
        :size="16"
        class="gl-flex gl-shrink-0"
      />
      <span
        class="gl-flex gl-min-w-0 gl-items-baseline gl-gap-x-2 gl-whitespace-nowrap gl-text-subtle"
      >
        <gl-sprintf :message="message">
          <template #[key]>
            <span class="gl-flex gl-min-w-0">
              <component
                :is="nameComponent(person)"
                v-bind="userPopoverAttrs(person)"
                :href="person.webPath"
                :variant="person.webPath ? 'meta' : null"
                class="gl-flex gl-min-w-0"
                :data-testid="`commit-${key}-name`"
              >
                <gl-truncate :text="person.name" :with-tooltip="!hasUserPopover(person)" />
              </component>
            </span>
          </template>
          <template #authoredDate>
            <timeago-tooltip :time="author.date" tooltip-placement="bottom" />
          </template>
          <template #committedDate>
            <timeago-tooltip :time="committer.date" tooltip-placement="bottom" />
          </template>
        </gl-sprintf>
      </span>
    </div>
  </div>
  <span v-else data-testid="commit-attribution">
    <gl-sprintf :message="inlineMessage">
      <template #author>
        <component
          :is="nameComponent(author)"
          v-bind="userPopoverAttrs(author)"
          :href="author.webPath"
          :variant="author.webPath ? 'meta' : null"
          class="gl-inline-flex gl-max-w-30 gl-align-baseline !gl-text-inherit"
          data-testid="commit-author-name"
        >
          <gl-truncate :text="author.name" :with-tooltip="!hasUserPopover(author)" />
        </component>
      </template>
      <template #authoredDate>
        <timeago-tooltip
          :time="author.date"
          tooltip-placement="bottom"
          css-class="gl-whitespace-nowrap"
        />
      </template>
      <template #committerGroup="{ content }">
        <!-- Wraps as one unit, so a line breaks before the committer rather than after their name. -->
        <span class="gl-inline-block" data-testid="commit-committer-group">
          <gl-sprintf :message="content">
            <template #committer>
              <user-avatar-image
                v-if="committer.avatarUrl"
                :img-src="committer.avatarUrl"
                img-alt=""
                :size="16"
                class="gl-mr-1 gl-align-middle"
              />
              <component
                :is="nameComponent(committer)"
                :href="committer.webPath"
                :variant="committer.webPath ? 'meta' : null"
                class="gl-inline-flex gl-max-w-30 gl-align-baseline !gl-text-inherit"
                data-testid="commit-committer-name"
              >
                <gl-truncate :text="committer.name" with-tooltip />
              </component>
            </template>
            <template #committedDate>
              <timeago-tooltip
                :time="committer.date"
                tooltip-placement="bottom"
                css-class="gl-whitespace-nowrap"
              />
            </template>
          </gl-sprintf>
        </span>
      </template>
    </gl-sprintf>
  </span>
</template>
