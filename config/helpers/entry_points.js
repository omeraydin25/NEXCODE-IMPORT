const baseEntryPoints = {
  main: './entrypoints/main.js',
  sentry: './sentry/index.js',
  coverage_persistence: './entrypoints/coverage_persistence.js',
  test_utils: './entrypoints/test_utils.js',
  performance_bar: './entrypoints/performance_bar.js',
  jira_connect_app: './entrypoints/jira_connect_app.js',
  sandboxed_mermaid_v12: './lib/mermaid_v12.js',
  redirect_listbox: './entrypoints/behaviors/redirect_listbox.js',
  sandboxed_swagger: './lib/swagger.js',
  super_sidebar: './entrypoints/super_sidebar.js',
  tracker: './entrypoints/tracker.js',
  graphql_explorer: './entrypoints/graphql_explorer.js',
  duo_panel: './entrypoints/duo_panel.js',
};

/**
 * Entry name of a page entry, from its `index.js` path relative to a JS root:
 * `pages/projects/jobs/show/index.js` -> `pages.projects.jobs.show`.
 */
const pageEntryName = (indexPath) => indexPath.replace(/\/index\.js$/, '').replace(/\//g, '.');

module.exports = { baseEntryPoints, pageEntryName };
