# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::BackgroundMigration::EnableInheritedDuoAutoMode, feature_category: :duo_agent_platform do
  let(:organizations) { table(:organizations) }
  let(:namespaces) { table(:namespaces) }
  let(:namespace_settings) { table(:namespace_settings) }
  let(:projects) { table(:projects) }
  let(:project_settings) { table(:project_settings) }
  let(:application_settings) { table(:application_settings) }

  let(:organization) { organizations.create!(name: 'Default', path: 'default') }
  let(:cutoff) { 1.day.ago.utc }
  let(:before_cutoff) { 2.days.ago }
  let(:after_cutoff) { 1.hour.ago }

  let(:instance_enabled) { true }
  let(:instance_locked) { false }

  subject(:migration) { build_migration(start_id: namespaces.minimum(:id), end_id: namespaces.maximum(:id)) }

  before do
    application_settings.create!(duo_auto_mode_enabled: instance_enabled, lock_duo_auto_mode_enabled: instance_locked)
  end

  def build_migration(start_id:, end_id:)
    described_class.new(
      start_id: start_id,
      end_id: end_id,
      batch_table: :namespaces,
      batch_column: :id,
      sub_batch_size: 100,
      pause_ms: 0,
      job_arguments: [cutoff.iso8601(6)],
      connection: ApplicationRecord.connection
    )
  end

  def create_namespace(parent: nil, type: 'Group', value: nil, locked: false, updated_at: before_cutoff)
    path = "ns-#{SecureRandom.hex(4)}"
    namespace = namespaces.create!(name: path, path: path, type: type, parent_id: parent&.id,
      organization_id: organization.id)
    namespace.update!(traversal_ids: (parent ? parent.traversal_ids : []) + [namespace.id])
    namespace_settings.create!(namespace_id: namespace.id, duo_auto_mode_enabled: value,
      lock_duo_auto_mode_enabled: locked, created_at: before_cutoff, updated_at: updated_at)
    namespace
  end

  def create_project(namespace, value: false, created_at: before_cutoff, updated_at: created_at)
    path = "project-#{SecureRandom.hex(4)}"
    project_namespace = namespaces.create!(name: path, path: path, type: 'Project', parent_id: namespace.id,
      organization_id: organization.id)
    project_namespace.update!(traversal_ids: namespace.traversal_ids + [project_namespace.id])
    project = projects.create!(name: path, path: path, namespace_id: namespace.id,
      project_namespace_id: project_namespace.id, organization_id: organization.id)
    project_settings.create!(project_id: project.id, duo_auto_mode_enabled: value,
      created_at: created_at, updated_at: updated_at)
    project
  end

  def namespace_value(namespace)
    namespace_settings.find_by(namespace_id: namespace.id).duo_auto_mode_enabled
  end

  def project_value(project)
    project_settings.find_by(project_id: project.id).duo_auto_mode_enabled
  end

  describe '#perform' do
    it 'moves a hierarchy that only holds the old default', :aggregate_failures do
      top = create_namespace(value: false)
      sub = create_namespace(parent: top, value: false)
      inherited = create_namespace(parent: sub, value: nil)
      projects = [create_project(top), create_project(sub), create_project(inherited)]

      migration.perform

      expect([namespace_value(top), namespace_value(sub), namespace_value(inherited)]).to all(be_nil)
      expect(projects.map { |project| project_value(project) }).to all(be true)
    end

    it 'turns on projects across several project batches' do
      stub_const("#{described_class}::PROJECTS_BATCH_SIZE", 1)
      top = create_namespace(value: false)
      projects = [create_project(top), create_project(top)]

      migration.perform

      expect(projects.map { |project| project_value(project) }).to all(be true)
    end

    it 'turns on projects in a personal namespace', :aggregate_failures do
      user_namespace = create_namespace(type: 'User', value: false)
      project = create_project(user_namespace)

      migration.perform

      expect(namespace_value(user_namespace)).to be_nil
      expect(project_value(project)).to be true
    end

    it 'keeps true values', :aggregate_failures do
      top = create_namespace(value: true)
      project = create_project(top, value: true)

      migration.perform

      expect(namespace_value(top)).to be true
      expect(project_value(project)).to be true
    end

    it 'keeps Always off and everything under it', :aggregate_failures do
      top = create_namespace(value: false, locked: true)
      sub = create_namespace(parent: top, value: false)
      projects = [create_project(top), create_project(sub)]

      migration.perform

      expect([namespace_value(top), namespace_value(sub)]).to all(be false)
      expect(projects.map { |project| project_value(project) }).to all(be false)
    end

    it 'keeps opt-outs under a true ancestor', :aggregate_failures do
      top = create_namespace(value: true)
      sub = create_namespace(parent: top, value: false)
      subsub = create_namespace(parent: sub, value: false)
      projects = [create_project(top), create_project(sub), create_project(subsub)]

      migration.perform

      expect([namespace_value(sub), namespace_value(subsub)]).to all(be false)
      expect(projects.map { |project| project_value(project) }).to all(be false)
    end

    context 'with changes made after the instance moved to on by default' do
      it 'keeps a group set to off and everything cascaded from it', :aggregate_failures do
        top = create_namespace(value: false, updated_at: after_cutoff)
        sub = create_namespace(parent: top, value: false)
        projects = [create_project(top), create_project(sub)]

        migration.perform

        expect([namespace_value(top), namespace_value(sub)]).to all(be false)
        expect(projects.map { |project| project_value(project) }).to all(be false)
      end

      it 'keeps a project turned off after it was created' do
        project = create_project(create_namespace(value: false), updated_at: after_cutoff)

        migration.perform

        expect(project_value(project)).to be false
      end

      it 'moves a project created after the cutoff under a group that holds the old default', :aggregate_failures do
        top = create_namespace(value: false)
        project = create_project(top, created_at: after_cutoff, updated_at: after_cutoff + 1.minute)

        migration.perform

        expect(namespace_value(top)).to be_nil
        expect(project_value(project)).to be true
      end

      context 'when the project was turned off soon after it was created under an inheriting namespace' do
        it 'keeps it off in a group' do
          project = create_project(create_namespace(value: nil), created_at: after_cutoff,
            updated_at: after_cutoff + 10.minutes)

          migration.perform

          expect(project_value(project)).to be false
        end

        it 'keeps it off in a personal namespace' do
          project = create_project(create_namespace(type: 'User', value: nil), created_at: after_cutoff,
            updated_at: after_cutoff + 10.minutes)

          migration.perform

          expect(project_value(project)).to be false
        end

        it 'keeps it off when another namespace in the sub-batch is reset', :aggregate_failures do
          reset_group = create_namespace(value: false)
          project = create_project(create_namespace(value: nil), created_at: after_cutoff,
            updated_at: after_cutoff + 10.minutes)

          migration.perform

          expect(namespace_value(reset_group)).to be_nil
          expect(project_value(project)).to be false
        end
      end
    end

    it 'gives the same result whichever namespace is processed first', :aggregate_failures do
      top = create_namespace(value: false)
      sub = create_namespace(parent: top, value: false)
      project = create_project(sub)

      build_migration(start_id: sub.id, end_id: sub.id).perform
      migration.perform

      expect([namespace_value(top), namespace_value(sub)]).to all(be_nil)
      expect(project_value(project)).to be true
    end

    it 'skips a sub-batch that only holds project namespaces', :aggregate_failures do
      top = create_namespace(value: false)
      project = create_project(top)
      project_namespace_id = project.project_namespace_id
      namespace_settings.create!(namespace_id: project_namespace_id, duo_auto_mode_enabled: false,
        lock_duo_auto_mode_enabled: false, created_at: before_cutoff, updated_at: before_cutoff)

      build_migration(start_id: project_namespace_id, end_id: project_namespace_id).perform

      expect(namespace_settings.find_by(namespace_id: project_namespace_id).duo_auto_mode_enabled).to be false
      expect(project_value(project)).to be false
    end

    context 'when the instance is no longer on by default' do
      using RSpec::Parameterized::TableSyntax

      where(:instance_enabled, :instance_locked) do
        false | false
        false | true
        true  | true
      end

      with_them do
        it 'does not change anything', :aggregate_failures do
          top = create_namespace(value: false)
          project = create_project(top)

          migration.perform

          expect(namespace_value(top)).to be false
          expect(project_value(project)).to be false
        end
      end
    end
  end
end
