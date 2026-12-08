// The sessions to list in the Duo side panel for a commit, as an array of workflow nodes.
// Fails until it requests Commit.agentSessions, so the list never shows the wrong sessions:
// https://gitlab.com/gitlab-org/gitlab/-/work_items/642333
export const fetchCommitSessions = () => Promise.reject(new Error());
