import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import SecretDetails from 'ee/ci/secrets/components/secret_details/secret_details.vue';
import { ENTITY_GROUP, ENTITY_PROJECT } from 'ee/ci/secrets/constants';
import { mockGroupSecret, mockProjectSecret } from '../../mock_data';

describe('SecretDetails component', () => {
  let wrapper;

  const findBranches = () => wrapper.findByTestId('secret-details-branches');
  const findDescription = () => wrapper.findByTestId('secret-details-description');
  const findName = () => wrapper.findByTestId('secret-details-name');
  const findCopyNameButton = () => wrapper.findComponentByTestId('secret-details-copy-name');
  const findCopyEnvironmentButton = () =>
    wrapper.findComponentByTestId('secret-details-copy-environment');
  const findRotationReminder = () => wrapper.findByTestId('secret-details-rotation-reminder');
  const findHealthStatus = () => wrapper.findComponentByTestId('secret-details-health-status');
  const findEnvironments = () => wrapper.findByTestId('secret-details-environments');

  const createComponent = ({ customSecret, context = ENTITY_PROJECT } = {}) => {
    const secretData = context === ENTITY_PROJECT ? mockProjectSecret() : mockGroupSecret();
    wrapper = shallowMountExtended(SecretDetails, {
      propsData: {
        secret: {
          ...secretData,
          ...customSecret,
        },
      },
    });
  };

  describe.each`
    context           | name                | description                   | branches                     | customSecret
    ${ENTITY_PROJECT} | ${'PROJECT_SECRET'} | ${'This is a project secret'} | ${'main'}                    | ${{}}
    ${ENTITY_GROUP}   | ${'GROUP_SECRET'}   | ${'This is a group secret'}   | ${'Protected branches only'} | ${{ protected: true }}
  `(
    'secret details template for $context context',
    ({ context, name, description, branches, customSecret }) => {
      beforeEach(() => {
        createComponent({ context, customSecret });
      });

      it('renders and formats secret information', () => {
        expect(findName().text()).toBe(name);
        expect(findDescription().text()).toBe(description);
        expect(findEnvironments().text()).toBe('staging');
        expect(findBranches().text()).toBe(branches);
      });

      it('renders copy buttons for the name and the environment', () => {
        expect(findCopyNameButton().props()).toMatchObject({
          text: name,
          title: 'Copy secret name',
        });
        expect(findCopyEnvironmentButton().props()).toMatchObject({
          text: 'staging',
          title: 'Copy environment',
        });
      });

      it('renders "*" environment as "All (default)"', () => {
        createComponent({ context, customSecret: { environment: '*' } });

        expect(findEnvironments().text()).toBe('All (default)');
      });

      describe('when environment is null', () => {
        beforeEach(() => {
          createComponent({ context, customSecret: { environment: null } });
        });

        it('renders "None"', () => {
          expect(findEnvironments().text()).toBe('None');
        });

        it('does not render the environment copy button', () => {
          expect(findCopyEnvironmentButton().exists()).toBe(false);
        });
      });

      describe('with rotation info', () => {
        beforeEach(() => {
          createComponent({
            context,
            customSecret: {
              rotationInfo: {
                rotationIntervalDays: 7,
                nextReminderAt: '2025-10-08T00:00:00Z',
                status: 'APPROACHING',
              },
            },
          });
        });

        it('renders rotation reminder information', () => {
          expect(findRotationReminder().text()).toBe('Oct 8, 2025 (Repeats every 7 days)');
        });
      });

      describe('with required fields only', () => {
        beforeEach(() => {
          createComponent({
            context,
            customSecret: {
              description: undefined,
            },
          });
        });

        it("renders 'None' for optional fields that don't have values", () => {
          expect(findDescription().text()).toBe('None');
          expect(findRotationReminder().text()).toBe('None');
        });
      });

      describe('health status', () => {
        it.each`
          status                  | text                 | variant      | tooltip
          ${'COMPLETED'}          | ${'Healthy'}         | ${'success'} | ${'Secret created or updated successfully.'}
          ${'CREATE_STALE'}       | ${'Needs attention'} | ${'danger'}  | ${'Secret creation failed. Delete the secret and try again.'}
          ${'UPDATE_STALE'}       | ${'Needs attention'} | ${'danger'}  | ${'Secret update failed. Delete the secret and try again.'}
          ${'CREATE_IN_PROGRESS'} | ${'Creating'}        | ${'neutral'} | ${'Secret is being created.'}
          ${'UPDATE_IN_PROGRESS'} | ${'Updating'}        | ${'neutral'} | ${'Secret is being updated.'}
        `('renders $status status', ({ status, text, tooltip, variant }) => {
          createComponent({ customSecret: { status }, context });

          expect(findHealthStatus().text()).toBe(text);
          expect(findHealthStatus().props('variant')).toBe(variant);
          expect(findHealthStatus().attributes('title')).toBe(tooltip);
        });
      });
    },
  );

  describe('branches field', () => {
    it.each`
      context           | customSecret            | expectedText
      ${ENTITY_PROJECT} | ${{ branch: '*' }}      | ${'All (default)'}
      ${ENTITY_PROJECT} | ${{ branch: 'main' }}   | ${'main'}
      ${ENTITY_GROUP}   | ${{ protected: true }}  | ${'Protected branches only'}
      ${ENTITY_GROUP}   | ${{ protected: false }} | ${'All (default)'}
    `(
      'renders "$expectedText" for $customSecret in $context context',
      ({ context, customSecret, expectedText }) => {
        createComponent({ context, customSecret });

        expect(findBranches().text()).toBe(expectedText);
      },
    );
  });
});
