# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Banzai::ReferenceParser::MentionedUserParser, feature_category: :markdown do
  include ReferenceParserHelpers

  let(:group) { create(:group, :private) }
  let(:user) { create(:user) }
  let(:new_user) { create(:user) }
  let(:project) { create(:project, group: group, creator: user) }
  let(:link) { empty_html_link }

  subject { described_class.new(Banzai::RenderContext.new(project, new_user)) }

  describe '#gather_references' do
    context 'when the link has a data-group attribute' do
      context 'using an existing group ID' do
        before do
          link['data-group'] = project.group.id.to_s
          group.add_developer(new_user)
        end

        it 'returns empty list of users' do
          expect_gathered_references(subject.gather_references([link]), [], [link], [link])
        end
      end
    end

    context 'when the link has a data-project attribute' do
      context 'using an existing project ID' do
        before do
          link['data-project'] = project.id.to_s
          project.add_developer(new_user)
        end

        it 'returns empty list of users' do
          expect_gathered_references(subject.gather_references([link]), [], [link], [link])
        end
      end
    end

    context 'when the link has a data-user attribute' do
      it 'returns an Array of users' do
        link['data-user'] = user.id.to_s

        expect_gathered_references(subject.gather_references([link]), [user], [link], [link])
      end

      context 'for a user that does not exist' do
        before do
          link['data-user'] = non_existing_record_id.to_s
        end

        it 'returns an empty list of users' do
          expect_gathered_references(subject.gather_references([link]), [], [link], [])
        end

        it 'returns no IDs' do
          expect(subject.gather_references([link], ids_only: true)[:visible]).to be_empty
        end
      end

      context 'when the current organization is isolated' do
        let_it_be_with_reload(:current_organization) { create(:organization) }
        let_it_be(:organization_project) do
          create(:project, group: create(:group, organization: current_organization),
            organization: current_organization)
        end

        let_it_be(:organization_user) { create(:user, organization: current_organization) }
        let_it_be(:other_user) { create(:user) }

        let(:render_context) { Banzai::RenderContext.new(organization_project, organization_user) }

        subject(:parser) { described_class.new(render_context) }

        include_context 'with an isolated current organization'

        def gathered_ids(mentioned_user)
          link['data-user'] = mentioned_user.id.to_s

          render_context.reference_resolver.resolving do
            parser.gather_references([link], ids_only: true)[:visible]
          end
        end

        it 'returns the IDs of users from the organization' do
          expect(gathered_ids(organization_user)).to contain_exactly(organization_user.id.to_s)
        end

        it 'returns no IDs for users from another organization' do
          expect(gathered_ids(other_user)).to be_empty
        end
      end
    end
  end
end
