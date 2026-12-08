# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Namespaces::ArchiveHelper, feature_category: :groups_and_projects do
  using RSpec::Parameterized::TableSyntax

  include SafeFormatHelper

  describe '#show_archived_banner?' do
    subject { show_archived_banner?(namespace) }

    context 'when namespace is nil' do
      let_it_be(:namespace) { nil }

      it { is_expected.to be(false) }
    end

    context 'when namespace is not persisted' do
      let_it_be(:namespace) { build_stubbed(:group) }

      it { is_expected.to be(false) }
    end

    context 'when namespace is persisted' do
      # rubocop:disable RSpec/FactoryBot/AvoidCreate -- Need persisted objects
      let_it_be_with_reload(:parent) { create(:group) }
      let_it_be_with_reload(:namespace) { create(:group, parent: parent) }
      # rubocop:enable RSpec/FactoryBot/AvoidCreate

      context 'when namespace is not archived' do
        it { is_expected.to be(false) }
      end

      context 'when namespace is archived' do
        before do
          namespace.namespace_settings.update!(archived: true)
        end

        it { is_expected.to be(true) }
      end

      context 'when has archived ancestor' do
        before do
          parent.namespace_settings.update!(archived: true)
        end

        it { is_expected.to be(true) }
      end
    end
  end

  describe '#archived_banner_message' do
    let_it_be_with_reload(:parent) { create(:group) } # rubocop:disable RSpec/FactoryBot/AvoidCreate -- Needs persisted object

    let_it_be(:group) { build_stubbed(:group, :archived, parent: parent) }
    let_it_be(:project) { build_stubbed(:project, :archived, group: parent) }
    let_it_be(:project_presenter) { ProjectPresenter.new(project) }

    subject { archived_banner_message(namespace) }

    where(:namespace_type, :has_archived_ancestor, :expected_message) do
      # rubocop:disable Layout/LineLength -- TableSyntax
      :group             | false | 'This group is archived. Its subgroups, projects, and data are %{strong_open}read-only%{strong_close}.'
      :group             | true  | 'The %{group_name} group is archived. This group and its data are %{strong_open}read-only%{strong_close}.'
      :project           | false | 'This project is archived. Its data is %{strong_open}read-only%{strong_close}.'
      :project           | true  | 'The %{group_name} group is archived. This project and its data are %{strong_open}read-only%{strong_close}.'
      :project_presenter | false | 'This project is archived. Its data is %{strong_open}read-only%{strong_close}.'
      :project_presenter | true  | 'The %{group_name} group is archived. This project and its data are %{strong_open}read-only%{strong_close}.'
      # rubocop:enable Layout/LineLength
    end

    with_them do
      let(:namespace) { namespace_type == :group ? group : project }

      before do
        parent.namespace_settings.update!(archived: true) if has_archived_ancestor
      end

      it 'returns expected message' do
        is_expected.to eq(safe_format(
          _(expected_message),
          tag_pair(tag.strong, :strong_open, :strong_close),
          group_name: parent.name
        ))
      end
    end

    context 'when namespace type is not supported' do
      let_it_be(:user_namespace) { build_stubbed(:namespace, type: 'User') }

      it 'raises an error' do
        expect { archived_banner_message(user_namespace) }
          .to raise_error(RuntimeError, "Unsupported namespace type: #{user_namespace.class.name}")
      end
    end
  end

  describe '#archived_banner_action' do
    let_it_be(:user) { build_stubbed(:user) }
    let_it_be(:top_group) { build_stubbed(:group, :archived) }
    let_it_be(:parent) { build_stubbed(:group, :archived) }
    let_it_be(:group) { build_stubbed(:group) }
    let_it_be(:project) { build_stubbed(:project) }

    subject(:action) { helper.archived_banner_action(namespace) }

    before do
      allow(helper).to receive_messages(current_user: user, can?: can_act)
      allow(helper).to receive(:archived_ancestor).with(namespace).and_return(ancestors_archived ? top_group : nil)
    end

    where(:namespace_type, :ancestors_archived, :can_act, :ability, :expected_text) do
      :project | false | true  | :archive_project | 'Unarchive project'
      :project | true  | true  | :archive_group   | 'Unarchive group'
      :group   | false | true  | :archive_group   | 'Unarchive group'
      :group   | true  | true  | :archive_group   | 'Unarchive group'
      :project | false | false | :archive_project | nil
      :project | true  | false | :archive_group   | nil
    end

    with_them do
      let(:namespace) { namespace_type == :group ? group : project }
      let(:target) { ancestors_archived ? top_group : namespace }
      let(:expected_path) do
        if target.is_a?(Group)
          edit_group_path(target, anchor: 'unarchive-settings')
        else
          edit_project_path(target, anchor: 'unarchive-settings')
        end
      end

      it 'links people who can unarchive to the topmost archived namespace' do
        if expected_text
          expect(action).to eq(text: expected_text, path: expected_path)
        else
          expect(action).to be_nil
        end

        expect(helper).to have_received(:can?).with(user, ability, target)
      end
    end
  end

  describe '#archived_banner_message_mobile' do
    let_it_be_with_reload(:parent) { create(:group) } # rubocop:disable RSpec/FactoryBot/AvoidCreate -- Needs persisted object

    let_it_be(:group) { build_stubbed(:group, :archived, parent: parent) }
    let_it_be(:project) { build_stubbed(:project, :archived, group: parent) }
    let_it_be(:project_presenter) { ProjectPresenter.new(project) }

    subject { archived_banner_message_mobile(namespace) }

    # rubocop:disable Layout/LineLength -- We cannot wrap lines when using RSpec::Parameterized::TableSyntax
    where(:namespace_type, :has_archived_ancestor, :expected_message) do
      :group             | false | 'This group is %{strong_open}read-only%{strong_close}.'
      :group             | true  | 'The %{group_name} group is archived. This group is %{strong_open}read-only%{strong_close}.'
      :project           | false | 'This project is %{strong_open}read-only%{strong_close}.'
      :project           | true  | 'The %{group_name} group is archived. This project is %{strong_open}read-only%{strong_close}.'
      :project_presenter | false | 'This project is %{strong_open}read-only%{strong_close}.'
      :project_presenter | true  | 'The %{group_name} group is archived. This project is %{strong_open}read-only%{strong_close}.'
    end
    # rubocop:enable Layout/LineLength

    with_them do
      let(:namespace) { namespace_type == :group ? group : project }

      before do
        parent.namespace_settings.update!(archived: true) if has_archived_ancestor
      end

      it 'returns expected message' do
        is_expected.to eq(safe_format(
          _(expected_message),
          tag_pair(tag.strong, :strong_open, :strong_close),
          group_name: parent.name
        ))
      end
    end

    context 'when namespace type is not supported' do
      let_it_be(:user_namespace) { build_stubbed(:namespace, type: 'User') }

      it 'raises an error' do
        expect { archived_banner_message_mobile(user_namespace) }
          .to raise_error(RuntimeError, "Unsupported namespace type: #{user_namespace.class.name}")
      end
    end
  end

  describe 'archived ancestor lookup' do
    let_it_be_with_reload(:middle_group) { create(:group, :archived) } # rubocop:disable RSpec/FactoryBot/AvoidCreate -- Needs persisted ancestors
    let_it_be_with_reload(:top_group) { create(:group) } # rubocop:disable RSpec/FactoryBot/AvoidCreate -- Needs persisted ancestors
    let_it_be(:project) do
      # The top group gets the higher id, so only depth order picks it
      middle_group.update!(parent: top_group)
      create(:project, group: middle_group) # rubocop:disable RSpec/FactoryBot/AvoidCreate -- Needs persisted ancestors
    end

    let(:user) { build_stubbed(:user) }

    before_all do
      # Archived last, because a group can't be archived under an archived ancestor
      top_group.namespace_settings.update!(archived: true)
    end

    before do
      allow(helper).to receive_messages(current_user: user, can?: true)
    end

    it 'names and links the topmost archived group' do
      expect(helper.archived_banner_message(project)).to include(top_group.name)
      expect(helper.archived_banner_action(project))
        .to eq(text: 'Unarchive group', path: edit_group_path(top_group, anchor: 'unarchive-settings'))
    end

    it 'looks up the archived ancestor once per namespace' do
      helper.archived_banner_message(project)

      control = ActiveRecord::QueryRecorder.new do
        helper.archived_banner_message_mobile(project)
        helper.archived_banner_action(project)
      end

      expect(control.log).to all(exclude('namespace_settings'))
    end
  end
end
