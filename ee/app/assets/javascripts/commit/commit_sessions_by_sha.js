// Sessions for a batch of commit rows, as { [sha]: { count, nodes: [{ id, webPath }] } }.
// Look up the whole batch at once, never one row at a time.
export default () => ({});
