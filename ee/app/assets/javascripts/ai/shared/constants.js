/**
 * Category of the additional context item that tells the Duo Workflow Service to run a
 * flow instead of asking the model what to do.
 *
 * It rides additional context because a dedicated field on the start request would not
 * survive Workhorse, which drops proto fields it does not know. Internal envelopes must
 * also be listed in `INTERNAL_CONTEXT_CATEGORIES` on the Rails side, or reading the
 * checkpoint back fails on the non-null `AiAdditionalContextCategory` enum.
 */
export const SLASH_COMMAND_CONTEXT_CATEGORY = 'duo_chat_command';
