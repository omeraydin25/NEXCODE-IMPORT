import { createPipelineHeaderApp } from '~/ci/pipeline_details/pipeline_header';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';

jest.mock('~/lib/utils/vue3compat/init_vue_app', () => ({ initVueApp: jest.fn() }));

describe('createPipelineHeaderApp', () => {
  it('provides the mounted merge request URL to the pipeline header', () => {
    window.gon.gitlab_url = 'https://gitlab.example.com/git';
    const el = document.createElement('div');
    el.id = 'js-pipeline-header';
    el.dataset.mergeRequestPath = '/git/group/project/-/merge_requests/5';
    document.body.appendChild(el);

    createPipelineHeaderApp('#js-pipeline-header');

    const [[options]] = initVueApp.mock.calls;
    expect(options.provide.paths.mergeRequestPath).toBe(
      'https://gitlab.example.com/git/group/project/-/merge_requests/5',
    );
  });
});
