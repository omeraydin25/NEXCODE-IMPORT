# frozen_string_literal: true

module EE
  module API
    module BoardsResponses
      extend ActiveSupport::Concern

      prepended do
        helpers do
          # Overrides API::BoardsResponses list_creation_params
          params :list_creation_params do
            optional :label_id, type: Integer, desc: 'ID of the label.'
            optional :milestone_id, type: Integer, desc: 'The ID of an existing milestone. Premium and Ultimate only.'
            optional :iteration_id, type: Integer, desc: 'ID of the iteration. Premium and Ultimate only.'
            optional :assignee_id, type: Integer, desc: 'ID of the user. Premium and Ultimate only.'
            optional :status_id, type: Integer,
              desc: 'ID of the status. If the top-level group uses custom statuses, use the ID of a custom status. ' \
                'Premium and Ultimate only. ' \
                '[Introduced](https://gitlab.com/gitlab-org/gitlab/-/issues/557140) in GitLab 19.6.'
            exactly_one_of :label_id, :milestone_id, :iteration_id, :assignee_id, :status_id
          end

          params :update_params_ee do
            optional :assignee_id, type: Integer, desc: 'ID of the assignee to scope the board to. Premium and ' \
                                                    'Ultimate only.'
            optional :milestone_id, type: Integer, desc: 'The ID of a milestone to associate with board. Premium and ' \
                                                     'Ultimate only.'
            optional :labels, type: String,
              desc: 'Comma-separated list of label names to scope the board to. Premium and Ultimate only.'
            optional :weight, type: Integer, desc: 'The weight to scope the board to. Premium and Ultimate only.'
          end
        end
      end
    end
  end
end
