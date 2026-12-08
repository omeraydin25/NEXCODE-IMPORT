import {
  createDuoChatCommand,
  parseDuoChatCommand,
  DUO_CHAT_COMMAND_CONTEXT_SET,
  DUO_CHAT_EVENT_SESSION_SHOW,
  DUO_CHAT_EVENT_TYPES,
} from '@gitlab-mfe/context';
import { captureException } from '~/sentry/sentry_browser_wrapper';
import { eventHub, SHOW_SESSION } from './events/panel';

/**
 * The host side of the Duo Chat contract, and the only module features outside
 * `duo_agentic_chat/` use to talk to the chat.
 *
 * Module state is deliberate: features are spread across the page and there is one
 * chat panel per page. Only the panel initializer connects a channel, and it owns
 * the disconnect.
 */

const SENTRY_TAGS = { feature_category: 'chat_engine' };

let connectedChannel = null;
let channelSubscriptions = [];
const pendingCommands = [];
// Context is state, not a one-off message: a chat that connects or remounts later
// gets the latest value for each category.
const contextByCategory = new Map();
const eventListeners = new Map(DUO_CHAT_EVENT_TYPES.map((type) => [type, new Set()]));

const notifyListeners = ({ type, payload }) => {
  // A copy, so a listener added while notifying does not receive this event.
  [...eventListeners.get(type)].forEach(({ listener }) => {
    try {
      listener(payload);
    } catch (error) {
      captureException(error, { tags: SENTRY_TAGS });
    }
  });
};

const forwardSessionShowToPanel = ({ payload }) => {
  eventHub.$emit(SHOW_SESSION, { id: payload.id });
};

// The channel queues a command dispatched from inside a command handler, so delivery
// order matches dispatch order without a guard here.
const flushPendingCommands = () => {
  while (pendingCommands.length && connectedChannel) {
    connectedChannel.dispatch(pendingCommands.shift());
  }
};

const validateCommand = (command) => {
  const result = parseDuoChatCommand(command);

  if (!result.success) {
    captureException(result.error, { tags: SENTRY_TAGS, extra: { command } });
  }

  return result.success;
};

/**
 * Connects the chat's channel. The current context is sent first, then any commands
 * dispatched before this, in order.
 *
 * @param {Object} channel - From `createDuoChatChannel`.
 * @returns {Function} Disconnects the channel, if it is still the connected one.
 */
export const connectDuoChat = (channel) => {
  channelSubscriptions.forEach((dispose) => dispose());

  connectedChannel = channel;
  channelSubscriptions = [
    ...DUO_CHAT_EVENT_TYPES.map((type) => channel.on(type, notifyListeners)),
    channel.on(DUO_CHAT_EVENT_SESSION_SHOW, forwardSessionShowToPanel),
  ];

  pendingCommands.unshift(
    ...[...contextByCategory].map(([category, content]) =>
      createDuoChatCommand(DUO_CHAT_COMMAND_CONTEXT_SET, { category, content }),
    ),
  );
  flushPendingCommands();

  return () => {
    if (connectedChannel !== channel) return;

    channelSubscriptions.forEach((dispose) => dispose());
    channelSubscriptions = [];
    connectedChannel = null;
  };
};

// Same as the JSON.stringify the chat applies when sending: drops `undefined` values,
// turns dates into strings. Values JSON cannot represent at all return `undefined`.
const toJson = (value) => {
  try {
    const json = JSON.stringify(value);
    return json === undefined ? undefined : JSON.parse(json);
  } catch {
    return undefined;
  }
};

/**
 * Sets the context the chat sends with each turn for this category, replacing what
 * was there. Pass `null` to remove it, for example when the feature is destroyed.
 *
 * @param {String} category - The additional-context category, e.g. `permissions_form_context`.
 * @param {*} content - Any JSON-serializable value, or `null`.
 * @returns {Boolean} Whether the context was valid.
 */
export const setDuoChatContext = (category, content) => {
  const json = content == null ? null : toJson(content);
  const command = createDuoChatCommand(DUO_CHAT_COMMAND_CONTEXT_SET, { category, content: json });

  if (!validateCommand(command)) return false;

  if (json === null) {
    contextByCategory.delete(category);
  } else {
    contextByCategory.set(category, json);
  }

  // While disconnected, connectDuoChat sends the latest value, so nothing is queued.
  if (connectedChannel) {
    pendingCommands.push(command);
    flushPendingCommands();
  }

  return true;
};

/**
 * @param {String} type - One of the `DUO_CHAT_COMMAND_*` constants.
 * @param {Object} payload
 * @returns {Boolean} Whether the command was valid. An invalid command is never sent.
 */
export const dispatchDuoChatCommand = (type, payload = {}) => {
  // Context is state, so it goes through the same path that keeps the latest value.
  if (type === DUO_CHAT_COMMAND_CONTEXT_SET) {
    return setDuoChatContext(payload.category, payload.content);
  }

  const command = createDuoChatCommand(type, payload);

  if (!validateCommand(command)) return false;

  pendingCommands.push(command);
  flushPendingCommands();

  return true;
};

/**
 * @param {String} type - One of the `DUO_CHAT_EVENT_*` constants.
 * @param {Function} listener - Called with the event payload.
 * @returns {Function} Removes this registration only.
 */
export const onDuoChatEvent = (type, listener) => {
  const listeners = eventListeners.get(type);

  if (!listeners) {
    throw new Error(`Unknown Duo Chat event type: ${type}`);
  }

  const registration = { listener };
  listeners.add(registration);

  return () => listeners.delete(registration);
};
