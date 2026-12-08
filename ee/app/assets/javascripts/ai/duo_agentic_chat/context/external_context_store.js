// Only duo_agentic_chat_state_manager_light.vue still calls this. Nothing registers
// external context here any more, so it has nothing to return.
export function getExternalContextItems() {
  return [];
}
