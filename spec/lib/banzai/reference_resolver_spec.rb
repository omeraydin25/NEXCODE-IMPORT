# frozen_string_literal: true

require 'spec_helper'
require 'parser/current'

RSpec.describe Banzai::ReferenceResolver, feature_category: :markdown do
  let_it_be_with_reload(:organization) { create(:organization) }
  let_it_be(:other_organization) { create(:organization) }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:project) { create(:project, group: group, organization: organization) }
  let_it_be(:user) { create(:user, organization: organization) }
  let_it_be(:other_group) { create(:group, organization: other_organization) }
  let_it_be(:other_project) { create(:project, group: other_group, organization: other_organization) }
  let_it_be(:other_user) { create(:user, organization: other_organization) }
  let_it_be(:other_snippet) { create(:personal_snippet, organization: other_organization) }

  subject(:resolver) { described_class.new(project: project) }

  describe '.from_context' do
    it 'takes the organization from the context when there is no project or group' do
      expect(described_class.from_context(organization: other_organization).organization_id)
        .to eq(other_organization.id)
    end

    it 'derives the organization from the record when the context has neither project nor group' do
      expect(described_class.from_context(record: other_snippet).organization_id).to eq(other_organization.id)
    end
  end

  describe '#organization_id' do
    it 'is the id of the explicit organization when there is no project or group' do
      expect(described_class.new(record: other_snippet, organization: organization).organization_id)
        .to eq(organization.id)
    end

    it "accepts an explicit organization that matches the project's" do
      expect(described_class.new(project: project, organization: organization).organization_id)
        .to eq(organization.id)
    end

    it "raises in development when an explicit organization doesn't match the project's" do
      expect { described_class.new(project: project, organization: other_organization).organization_id }
        .to raise_error(ArgumentError, 'Explicit organization does not match the content organization')
    end

    it "uses the project's organization in production when an explicit one doesn't match" do
      allow(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)

      expect(described_class.new(project: project, organization: other_organization).organization_id)
        .to eq(organization.id)
    end

    it "is the id of the project's organization" do
      expect(resolver.organization_id).to eq(organization.id)
    end

    it "is the id of the group's organization when there is no project" do
      expect(described_class.new(group: other_group).organization_id).to eq(other_organization.id)
    end

    it "is the id of the record's organization when there is neither project nor group" do
      expect(described_class.new(record: other_snippet).organization_id).to eq(other_organization.id)
    end

    it "reads the record's organization_id without loading the organization" do
      snippet = Snippet.find(other_snippet.id)

      expect { expect(described_class.new(record: snippet).organization_id).to eq(other_organization.id) }
        .not_to exceed_query_limit(0)
    end

    it "derives the record's organization through its sharding key when it has no organization_id" do
      user_status = create(:user_status, user: other_user)

      expect(described_class.new(record: user_status).organization_id).to eq(other_organization.id)
    end

    it 'is nil for a record with neither an organization_id nor a sharding key' do
      expect(described_class.new(record: build(:broadcast_message)).organization_id).to be_nil
    end

    it 'prefers the project to the record' do
      expect(described_class.new(project: project, record: other_snippet).organization_id).to eq(organization.id)
    end

    it 'is nil when there is nothing to derive one from' do
      expect(described_class.new.organization_id).to be_nil
    end
  end

  describe '#resolving' do
    let(:current_organization) { organization }

    include_context 'with an isolated current organization'

    it 'answers the value of the block' do
      expect(resolver.resolving { :resolved }).to eq(:resolved)
    end

    it 'scopes lookups inside the block to the current organization', :aggregate_failures do
      resolver.resolving do
        expect(resolver.projects).to include(project)
        expect(resolver.projects).not_to include(other_project)
        expect(resolver.namespaces).to include(group)
        expect(resolver.namespaces).not_to include(other_group)
        expect(resolver.groups).to include(group)
        expect(resolver.groups).not_to include(other_group)
        expect(resolver.users).to include(user)
        expect(resolver.users).not_to include(other_user)
        expect(resolver.routes_by_paths([project.full_path, other_project.full_path]).map(&:source))
          .to contain_exactly(project)
      end
    end

    it 'leaves lookups outside the block unscoped', :aggregate_failures do
      expect(resolver.projects).to include(project, other_project)
      expect(resolver.routes_by_paths([project.full_path, other_project.full_path]).map(&:source))
        .to contain_exactly(project, other_project)
    end
  end

  describe '#organization_user_details' do
    it 'answers organization user details from the content organization only' do
      own_detail = create(:organization_user_detail, organization: organization)
      create(:organization_user_detail, organization: other_organization)

      expect(resolver.organization_user_details).to contain_exactly(own_detail)
    end

    it 'is empty without a query when there is no organization' do
      create(:organization_user_detail, organization: other_organization)

      expect { expect(described_class.new.organization_user_details).to be_empty }.not_to exceed_query_limit(0)
    end
  end

  describe '#request_store_key' do
    it 'partitions a key by the content organization', :aggregate_failures do
      expect(resolver.request_store_key(:banzai_collection_cache)).to eq([:banzai_collection_cache, organization.id])
      expect(described_class.new(project: other_project).request_store_key(:banzai_collection_cache))
        .to eq([:banzai_collection_cache, other_organization.id])
    end

    it 'shares one partition when there is no organization' do
      expect(described_class.new.request_store_key(:banzai_collection_cache)).to eq([:banzai_collection_cache, nil])
    end
  end

  describe 'container lookups in the reference machinery' do
    def guarded_files
      resolver = Rails.root.join('lib/banzai/reference_resolver.rb').to_s

      Rails.root.glob('{,ee/}lib/{,ee/}banzai/**/*.rb').map(&:to_s) - [resolver]
    end

    def container_constants
      %i[Project Namespace Group Route User]
    end

    def allowed_receiver_methods
      %i[
        reference_pattern link_reference_pattern markdown_reference_pattern
        reference_prefix reference_postfix reference_postfix_escaped reference_valid?
      ]
    end

    def allowed_argument_methods
      %i[is_a? kind_of? instance_of? object_class= ===]
    end

    def bare_lookups(source, path, lookup = method(:container_lookup?))
      offences = []
      walk(Parser::CurrentRuby.parse(source), nil, path, offences, lookup)
      offences
    end

    def walk(node, parent, path, offences, lookup)
      return unless node.is_a?(Parser::AST::Node)

      offences << "#{path}:#{node.loc.line}" if lookup.call(node, parent)
      node.children.each { |child| walk(child, node, path, offences, lookup) }
    end

    def container_lookup?(node, parent)
      return false unless node.type == :const

      scope, name = *node
      return false unless container_constants.include?(name)
      return false unless scope.nil? || scope.type == :cbase

      !permitted_use?(node, parent)
    end

    def permitted_use?(node, parent)
      case parent&.type
      when :send
        receiver, method_name, *arguments = *parent

        (receiver.equal?(node) && allowed_receiver_methods.include?(method_name)) ||
          (arguments.any? { |argument| argument.equal?(node) } && allowed_argument_methods.include?(method_name))
      when :when, :array, :const
        true
      else
        false
      end
    end

    def parser_files
      Rails.root.glob('{,ee/}lib/{,ee/}banzai/reference_parser/**/*.rb').map(&:to_s)
    end

    def membership_receiver_methods
      %i[of_groups for_project]
    end

    def record_lookup?(node, parent)
      return false unless node.type == :const

      constant = node.loc.expression.source.safe_constantize
      return false unless constant.is_a?(Class) && constant < ApplicationRecord

      !permitted_record_use?(node, parent)
    end

    def permitted_record_use?(node, parent)
      case parent&.type
      when :send
        receiver, method_name, *arguments = *parent

        (arguments.any? { |argument| argument.equal?(node) } && method_name == :records) ||
          (receiver.equal?(node) && membership_receiver_methods.include?(method_name)) ||
          permitted_use?(node, parent)
      when :defs
        true
      else
        permitted_use?(node, parent)
      end
    end

    def record_lookups(source, path)
      bare_lookups(source, path, method(:record_lookup?))
    end

    it 'reports a lookup through a container constant, scoped or not' do
      source = <<~SOURCE
        class Example
          def call(path, username)
            Project.find_by_full_path(path)
            ::User.find_by(username: username)
          end
        end
      SOURCE

      expect(bare_lookups(source, 'example.rb')).to eq(%w[example.rb:3 example.rb:4])
    end

    it 'permits type checks, reference patterns, case branches, arrays and constant scopes' do
      source = <<~SOURCE
        class Example
          def call(object, text)
            case object
            when Project then Project.reference_pattern.match?(text)
            when Group, Namespace then [Project, Group].include?(object.class)
            else object.is_a?(User) && User::MAXIMUM_USERNAME_LENGTH
            end
          end
        end
      SOURCE

      expect(bare_lookups(source, 'example.rb')).to be_empty
    end

    it 'covers the reference machinery' do
      paths = %w[
        lib/banzai/reference_parser/base_parser.rb
        lib/banzai/filter/references/user_reference_filter.rb
        lib/banzai/filter/reference_redactor_filter.rb
        lib/banzai/filter/commit_trailers_filter.rb
      ]
      paths << 'ee/lib/ee/banzai/filter/references/epic_reference_filter.rb' if Gitlab.ee?

      expect(guarded_files).to include(*paths.map { |path| Rails.root.join(path).to_s })
    end

    it 'all go through the resolver' do
      expect(guarded_files.flat_map { |path| bare_lookups(File.read(path), path) }).to be_empty
    end

    it 'reports a record lookup in a parser that bypasses the resolver' do
      source = <<~SOURCE
        class ExampleParser
          def references_relation
            Label
          end

          def records_for_nodes(nodes)
            grouped_objects_for_nodes(nodes, ::Issue.includes(:project), 'data-issue')
          end
        end
      SOURCE

      expect(record_lookups(source, 'example.rb')).to eq(%w[example.rb:3 example.rb:7])
    end

    it 'permits records through the resolver, type checks, reference classes and membership lookups' do
      source = <<~SOURCE
        class ExampleParser
          def self.reference_class
            Label
          end

          def references_relation
            reference_resolver.records(::Issue)
          end

          def call(object, groups, project_ids)
            object.is_a?(MergeRequest)
            GroupMember.of_groups(groups)
            ProjectAuthorization.for_project(project_ids)
          end
        end
      SOURCE

      expect(record_lookups(source, 'example.rb')).to be_empty
    end

    it 'finds every record lookup in the reference parsers going through the resolver' do
      expect(parser_files.flat_map { |path| record_lookups(File.read(path), path) }).to be_empty
    end
  end
end
