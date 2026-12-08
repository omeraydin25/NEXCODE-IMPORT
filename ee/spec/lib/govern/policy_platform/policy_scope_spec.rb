# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyPlatform::PolicyScope, feature_category: :security_policy_management do
  let(:v1) { ::Gitlab::PolicyPlatform::V1 }

  describe '.to_message' do
    where(:scope) { [[nil], [{}]] }

    with_them do
      it 'returns nil' do
        expect(described_class.to_message(scope)).to be_nil
      end
    end

    it 'leaves an empty criterion unset', :aggregate_failures do
      message = described_class.to_message('match_mode' => 'any', 'projects' => {}, 'groups' => {})

      expect(message.projects).to be_nil
      expect(message.groups).to be_nil
    end

    it 'keeps the ids beside the typed project exclusions' do
      message = described_class.to_message(
        'projects' => { 'including' => [{ 'id' => 1 }], 'excluding' => [2, { 'type' => 'archived' }] }
      )

      expect(message.projects).to have_attributes(
        including: [1], excluding: [2], exclude_personal: false, exclude_archived: true
      )
    end

    it 'accepts symbol keys' do
      message = described_class.to_message(projects: { including: [{ id: 1 }] })

      expect(message.projects.including).to eq([1])
    end

    it 'coerces a numeric string id to an integer', :aggregate_failures do
      message = described_class.to_message(
        'projects' => { 'including' => ['42'], 'excluding' => [{ 'id' => '7' }] }, 'groups' => { 'including' => ['3'] }
      )

      expect(message.projects).to have_attributes(including: [42], excluding: [7])
      expect(message.groups.including).to eq([3])
    end

    context 'with a scope the message cannot carry' do
      where(:scope, :message) do
        [
          [[], /policy_scope must be an object/],
          ['', /policy_scope must be an object/],
          [{ 'project' => {} }, /policy_scope has unknown keys: project/],
          [{ 'projects' => [] }, /policy_scope.projects must be an object/],
          [{ 'groups' => '' }, /policy_scope.groups must be an object/],
          [{ 'projects' => { 'include' => [1] } }, /policy_scope.projects has unknown keys: include/],
          [{ 'groups' => { 'including' => 5 } }, /policy_scope.groups entries must be a list/],
          [{ 'compliance_frameworks' => [nil] }, /compliance_frameworks ids must be integers/],
          [{ 'groups' => { 'including' => ['4x'] } }, /policy_scope.groups ids must be integers/],
          [{ 'groups' => { 'including' => [0] } }, /policy_scope.groups ids must be positive/],
          [{ 'projects' => { 'excluding' => ['-5'] } }, /policy_scope.projects ids must be positive/],
          [{ 'compliance_frameworks' => [{ 'type' => 'personal' }] }, /compliance_frameworks ids must be integers/],
          [{ 'groups' => { 'excluding' => [{ 'name' => 'x' }] } }, /policy_scope.groups ids must be integers/],
          [{ 'projects' => { 'including' => [{ 'type' => 'personal' }] } }, /projects ids must be integers/],
          [{ 'projects' => { 'excluding' => [{ 'type' => 'forked' }] } }, /cannot exclude forked projects/],
          [{ 'projects' => { 'excluding' => [{ 'id' => 1, 'type' => 'archived' }] } }, /by type or by id/]
        ]
      end

      with_them do
        it 'raises ValidationError' do
          expect { described_class.to_message(scope) }
            .to raise_error(Govern::PolicyPlatform::ValidationError, message)
        end
      end
    end
  end

  describe '.from_message' do
    it 'omits projects when the message has no project criteria' do
      message = v1::PolicyScope.new(match_mode: :MATCH_MODE_ANY)

      expect(described_class.from_message(message)).to eq('match_mode' => 'any')
    end

    context 'with project criteria' do
      where(:exclude_personal, :exclude_archived, :excluding) do
        [
          [true, true, [2, { 'type' => 'personal' }, { 'type' => 'archived' }]],
          [true, false, [2, { 'type' => 'personal' }]],
          [false, true, [2, { 'type' => 'archived' }]],
          [false, false, [2]]
        ]
      end

      with_them do
        it 'appends a typed entry for each set exclusion flag' do
          message = v1::PolicyScope.new(
            projects: v1::ProjectCriteria.new(
              including: [1], excluding: [2], exclude_personal: exclude_personal, exclude_archived: exclude_archived
            )
          )

          expect(described_class.from_message(message))
            .to eq('projects' => { 'including' => [1], 'excluding' => excluding })
        end
      end
    end
  end
end
