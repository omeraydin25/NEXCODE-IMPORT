# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::API::Helpers::Packages::BasicAuthHelpers, feature_category: :package_registry do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, :private) }
  let_it_be(:project) { create(:project, namespace: group) }

  let(:helper) { klass.new(params) }
  let(:klass) do
    Struct.new(:params) do
      include ::API::Helpers
      include ::API::Helpers::Packages::BasicAuthHelpers
    end
  end

  before do
    allow(helper).to receive(:current_user).and_return(user)
    allow(helper).to receive(:not_found!).and_raise('404')
    allow(helper).to receive(:forbidden!).and_raise('403')
  end

  describe '#authorized_project_find!' do
    let(:params) { { id: project.id } }

    context 'when the user can access the project' do
      before_all do
        project.add_developer(user)
      end

      it 'checks maintenance mode on the project and returns it', :aggregate_failures do
        expect(helper).to receive(:check_organization_maintenance_mode_for!).with(project)

        expect(helper.authorized_project_find!).to eq(project)
      end

      it 'checks maintenance mode for the :read_package action' do
        expect(helper).to receive(:check_organization_maintenance_mode_for!).with(project)

        helper.authorized_project_find!(action: :read_package)
      end
    end

    context 'when the user cannot access the project' do
      it 'returns 404 without checking maintenance mode' do
        expect(helper).not_to receive(:check_organization_maintenance_mode_for!)

        expect { helper.authorized_project_find! }.to raise_error('404')
      end
    end

    context 'when the project does not exist' do
      let(:params) { { id: non_existing_record_id } }

      it 'returns 404 without checking maintenance mode' do
        expect(helper).not_to receive(:check_organization_maintenance_mode_for!)

        expect { helper.authorized_project_find! }.to raise_error('404')
      end
    end
  end

  describe '#find_authorized_group!' do
    let(:params) { { id: group.id } }

    context 'when the user can access the group' do
      before_all do
        group.add_developer(user)
      end

      it 'checks maintenance mode on the group and returns it', :aggregate_failures do
        expect(helper).to receive(:check_organization_maintenance_mode_for!).with(group)

        expect(helper.find_authorized_group!).to eq(group)
      end
    end

    context 'when the user cannot access the group' do
      it 'returns 404 without checking maintenance mode' do
        expect(helper).not_to receive(:check_organization_maintenance_mode_for!)

        expect { helper.find_authorized_group! }.to raise_error('404')
      end
    end
  end
end
