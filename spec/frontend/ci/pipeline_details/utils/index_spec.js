import setWindowLocation from 'helpers/set_window_location_helper';
import {
  createJobsHash,
  generateJobNeedsDict,
  getInitialFilterParams,
  getPipelineDefaultTab,
} from '~/ci/pipeline_details/utils';
import { validPipelineTabNames, pipelineTabName } from '~/ci/pipeline_details/constants';

describe('utils functions', () => {
  const jobName1 = 'build_1';
  const jobName2 = 'build_2';
  const jobName3 = 'test_1';
  const jobName4 = 'deploy_1';
  const job1 = { name: jobName1, script: 'echo hello', stage: 'build' };
  const job2 = { name: jobName2, script: 'echo build', stage: 'build' };
  const job3 = {
    name: jobName3,
    script: 'echo test',
    stage: 'test',
    needs: [jobName1, jobName2],
  };
  const job4 = {
    name: jobName4,
    script: 'echo deploy',
    stage: 'deploy',
    needs: [jobName3],
  };
  const userDefinedStage = 'myStage';

  const pipelineGraphData = {
    stages: [
      {
        name: userDefinedStage,
        groups: [],
      },
      {
        name: job4.stage,
        groups: [
          {
            name: jobName4,
            jobs: [{ ...job4 }],
          },
        ],
      },
      {
        name: job1.stage,
        groups: [
          {
            name: jobName1,
            jobs: [{ ...job1 }],
          },
          {
            name: jobName2,
            jobs: [{ ...job2 }],
          },
        ],
      },
      {
        name: job3.stage,
        groups: [
          {
            name: jobName3,
            jobs: [{ ...job3 }],
          },
        ],
      },
    ],
  };

  describe('createJobsHash', () => {
    it('returns an empty object if there are no jobs received as argument', () => {
      expect(createJobsHash([])).toEqual({});
    });

    it('returns a hash with the jobname as key and all its data as value', () => {
      const jobs = {
        [jobName1]: { jobs: [job1], name: jobName1, needs: [] },
        [jobName2]: { jobs: [job2], name: jobName2, needs: [] },
        [jobName3]: { jobs: [job3], name: jobName3, needs: job3.needs },
        [jobName4]: { jobs: [job4], name: jobName4, needs: job4.needs },
      };

      expect(createJobsHash(pipelineGraphData.stages)).toEqual(jobs);
    });
  });

  describe('generateJobNeedsDict', () => {
    it('generates an empty object if it receives no jobs', () => {
      expect(generateJobNeedsDict({})).toEqual({});
    });

    it('generates a dict with empty needs if there are no dependencies', () => {
      const smallGraph = {
        [jobName1]: job1,
        [jobName2]: job2,
      };

      expect(generateJobNeedsDict(smallGraph)).toEqual({
        [jobName1]: [],
        [jobName2]: [],
      });
    });

    it('generates a dict where key is a job and its value is an array of all its needs', () => {
      const jobsWithNeeds = {
        [jobName1]: job1,
        [jobName2]: job2,
        [jobName3]: job3,
        [jobName4]: job4,
      };

      expect(generateJobNeedsDict(jobsWithNeeds)).toEqual({
        [jobName1]: [],
        [jobName2]: [],
        [jobName3]: [jobName1, jobName2],
        [jobName4]: [jobName3, jobName1, jobName2],
      });
    });

    it('removes needs which are not in the data', () => {
      const nonexistentJobName = 'job5';
      const jobsWithNeeds = {
        [jobName1]: job1,
        [jobName2]: job2,
        [jobName3]: job3,
        [jobName4]: {
          name: jobName4,
          script: 'echo deploy',
          stage: 'deploy',
          needs: [nonexistentJobName],
        },
      };

      expect(generateJobNeedsDict(jobsWithNeeds)).toEqual({
        [jobName1]: [],
        [jobName2]: [],
        [jobName3]: [jobName1, jobName2],
        [jobName4]: [],
      });
    });

    it('handles parallel jobs by adding the group name as a need', () => {
      const size = 3;
      const jobOptimize1 = 'optimize_1';
      const jobPrepareA = 'prepare_a';
      const jobPrepareA1 = `${jobPrepareA} 1/${size}`;
      const jobPrepareA2 = `${jobPrepareA} 2/${size}`;
      const jobPrepareA3 = `${jobPrepareA} 3/${size}`;

      const jobsParallel = {
        [jobOptimize1]: {
          jobs: [job1],
          name: [jobOptimize1],
          needs: [jobPrepareA1, jobPrepareA2, jobPrepareA3],
        },
        [jobPrepareA]: { jobs: [], name: jobPrepareA, needs: [], size },
        [jobPrepareA1]: { jobs: [], name: jobPrepareA, needs: [], size },
        [jobPrepareA2]: { jobs: [], name: jobPrepareA, needs: [], size },
        [jobPrepareA3]: { jobs: [], name: jobPrepareA, needs: [], size },
      };

      expect(generateJobNeedsDict(jobsParallel)).toEqual({
        [jobOptimize1]: [
          jobPrepareA1,
          // This is the important part, the `jobPrepareA` group name has been
          // added to our list of needs.
          jobPrepareA,
          jobPrepareA2,
          jobPrepareA3,
        ],
        [jobPrepareA]: [],
        [jobPrepareA1]: [],
        [jobPrepareA2]: [],
        [jobPrepareA3]: [],
      });
    });
  });

  describe('getInitialFilterParams', () => {
    describe.each([true, false, undefined])(
      'with pipelineNameFilter set to %s',
      (pipelineNameFilter) => {
        it.each([
          ['name[]=Nightly+build', ['Nightly build']],
          ['name[value]=Nightly+build', { value: 'Nightly build' }],
        ])('ignores the non-scalar name in %s and keeps other filters', (query, name) => {
          setWindowLocation(
            `https://gitlab.com/group/project/-/pipelines?${query}&ref=release%2B1`,
          );

          expect(
            getInitialFilterParams({ name, status: 'failed' }, { pipelineNameFilter }),
          ).toEqual({
            status: 'failed',
            ref: 'release+1',
          });
        });
      },
    );

    it.each([undefined, false])(
      'ignores server and URL names with the flag %s',
      (pipelineNameFilter) => {
        setWindowLocation(
          'https://gitlab.com/group/project/-/pipelines?name=Nightly+build&ref=release%2B1',
        );
        const params = {
          name: 'Server name',
          username: 'root',
          status: 'failed',
          source: 'schedule',
        };

        expect(getInitialFilterParams(params, { pipelineNameFilter })).toEqual({
          username: 'root',
          status: 'failed',
          source: 'schedule',
          ref: 'release+1',
        });
      },
    );

    it('ignores a name when feature flag options are not supplied', () => {
      setWindowLocation('https://gitlab.com/group/project/-/pipelines?name=Nightly+build');

      expect(getInitialFilterParams({ name: 'Server name', status: 'success' })).toEqual({
        status: 'success',
      });
    });

    it('keeps a pipeline name supplied by the server', () => {
      setWindowLocation('https://gitlab.com/group/project/-/pipelines');
      expect(
        getInitialFilterParams(
          { name: 'Nightly build', status: 'success' },
          { pipelineNameFilter: true },
        ),
      ).toEqual({
        name: 'Nightly build',
        status: 'success',
      });
    });

    it.each([
      'Nightly build',
      '  Nightly build  ',
      'Any',
      'build+test',
      'Release "candidate" / тест',
      '100% ready',
      'тест 🧪 & ? = # % + \\ path',
      '\uFEFF',
      ' \uFEFF ',
    ])('restores the exact pipeline name %s from the URL', (name) => {
      setWindowLocation(
        `https://gitlab.com/group/project/-/pipelines?name=${encodeURIComponent(name)}`,
      );

      expect(getInitialFilterParams({ status: 'failed' }, { pipelineNameFilter: true })).toEqual({
        name,
        status: 'failed',
      });
    });

    it('ignores an empty pipeline name and unsupported params', () => {
      setWindowLocation('https://gitlab.com/group/project/-/pipelines?name=');

      expect(
        getInitialFilterParams({ name: '', unsupported: 'value' }, { pipelineNameFilter: true }),
      ).toEqual({});
    });

    it.each([' ', '\t\n', '\u00a0', '\u0085', '\u1680\u2000\u2028\u2029\u202f\u205f\u3000'])(
      'ignores a blank name %j from the URL and server',
      (name) => {
        setWindowLocation(
          `https://gitlab.com/group/project/-/pipelines?name=${encodeURIComponent(name)}`,
        );

        expect(
          getInitialFilterParams({ name, status: 'failed' }, { pipelineNameFilter: true }),
        ).toEqual({ status: 'failed' });
      },
    );

    it('decodes spaces in a shared pipeline name URL', () => {
      setWindowLocation('https://gitlab.com/group/project/-/pipelines?name=Nightly+build');

      expect(getInitialFilterParams({}, { pipelineNameFilter: true })).toEqual({
        name: 'Nightly build',
      });
    });

    it('merges server params with validated result', () => {
      setWindowLocation('https://gitlab.com/group/project/-/pipelines');
      expect(getInitialFilterParams({ status: 'success' })).toEqual({ status: 'success' });
    });

    it('overrides params with ref from URL when ref is present', () => {
      setWindowLocation('https://gitlab.com/group/project/-/pipelines?ref=main');
      expect(getInitialFilterParams({})).toEqual({ ref: 'main' });
    });

    it('preserves plus in ref from URL (branch names containing +)', () => {
      setWindowLocation('https://gitlab.com/group/project/-/pipelines?ref=release%2F4.5%2B4');
      expect(getInitialFilterParams({})).toEqual({ ref: 'release/4.5+4' });
    });
  });

  describe('getPipelineDefaultTab', () => {
    const baseUrl = 'http://gitlab.com/user/multi-projects-small/-/pipelines/332/';
    it('returns pipeline tab name if there is only the base url', () => {
      expect(getPipelineDefaultTab(baseUrl)).toBe(pipelineTabName);
    });

    it('returns null if there was no valid last url part', () => {
      expect(getPipelineDefaultTab(`${baseUrl}something`)).toBe(null);
    });

    it('returns the correct tab name if present', () => {
      validPipelineTabNames.forEach((tabName) => {
        expect(getPipelineDefaultTab(`${baseUrl}${tabName}`)).toBe(tabName);
      });
    });

    it('returns the right value even with query params', () => {
      const [tabName] = validPipelineTabNames;
      expect(getPipelineDefaultTab(`${baseUrl}${tabName}?query="something"&query2="else"`)).toBe(
        tabName,
      );
    });
  });
});
