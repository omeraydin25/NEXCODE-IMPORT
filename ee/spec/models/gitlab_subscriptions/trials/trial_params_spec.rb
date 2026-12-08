# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::Trials::TrialParams, feature_category: :acquisition do
  using RSpec::Parameterized::TableSyntax

  let(:trial_user) { { namespace_id: 1, sync_to_gl: true, trial_type: 'ultimate_with_dap' } }
  let(:payload) { { uid: 1, trial_user: trial_user } }

  describe '.violations' do
    subject(:violations) { described_class.violations(payload) }

    it { is_expected.to be_empty }

    it 'accepts string keys and the params GitLab sends' do
      trial_user_with_optional = trial_user.merge(
        gitlab_com_trial: true, add_on_name: 'duo_enterprise', glm_source: 'x', glm_content: 'y',
        namespace: { id: 1, name: 'Group', path: 'group', kind: 'group', trial_ends_on: nil, plan: 'free' }
      )

      expect(described_class.violations(payload.merge(trial_user: trial_user_with_optional).deep_stringify_keys))
        .to be_empty
    end

    it 'reports a payload that is not a hash' do
      expect(described_class.violations(nil)).to eq(['value at root is not an object'])
    end

    it 'reports a missing uid and trial_user' do
      expect(described_class.violations({})).to eq(['object at root is missing required properties: uid, trial_user'])
    end

    it 'reports the trial_user params CustomersDot needs to apply the trial' do
      expect(described_class.violations(payload.merge(trial_user: {})))
        .to eq(['object at `/trial_user` is missing required properties: namespace_id, sync_to_gl, trial_type'])
    end

    where(:changes, :expected) do
      { uid: '1' }            | []
      { uid: nil }            | ['value at `/uid` is not one of the types: ["integer", "string"]']
      { uid: -1 }             | ['number at `/uid` is less than: 0']
      { unknown_param: true } | ['object property at `/unknown_param` is a disallowed additional property']
    end

    with_them do
      let(:payload) { super().merge(changes) }

      it { is_expected.to eq(expected) }
    end

    context 'with trial_user changes' do
      # rubocop:disable Layout/LineLength -- one row per schema message
      where(:trial_user_changes, :expected) do
        { namespace_id: '1' }                          | []
        { namespace_id: nil }                          | ['value at `/trial_user/namespace_id` is not one of the types: ["integer", "string"]']
        { namespace_id: 'abc' }                        | ['string at `/trial_user/namespace_id` does not match pattern: ^\d+$']
        { sync_to_gl: false }                          | ['value at `/trial_user/sync_to_gl` is not: true']
        { trial_type: 'ultimate_on_premium_with_dap' } | []
        { trial_type: 'ultimate' }                     | ['value at `/trial_user/trial_type` is not one of: ["ultimate_with_dap", "ultimate_on_premium_with_dap"]']
        { namespace: { name: 'Group' } }               | ['object at `/trial_user/namespace` is missing required properties: id']
        { namespace: { id: 1, unknown: true } }        | ['object property at `/trial_user/namespace/unknown` is a disallowed additional property']
        { unknown_param: true }                        | ['object property at `/trial_user/unknown_param` is a disallowed additional property']
      end
      # rubocop:enable Layout/LineLength

      with_them do
        let(:trial_user) { super().merge(trial_user_changes) }

        it { is_expected.to eq(expected) }
      end
    end
  end
end
