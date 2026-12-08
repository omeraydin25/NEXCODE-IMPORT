# frozen_string_literal: true

module EE
  module API
    module Entities
      module Board
        extend ActiveSupport::Concern

        prepended do
          expose :group, using: ::API::Entities::BasicGroupDetails

          with_options if: ->(board, _) { board.resource_parent.feature_available?(:scoped_issue_board) } do
            # Default filtering configuration
            expose :milestone, documentation: {
              type: 'Hash', desc: 'Milestone scope of the board. Premium and Ultimate only.'
            } do |board|
              if board.milestone.is_a?(Milestone)
                ::API::Entities::Milestone.represent(board.milestone)
              else
                ::API::Entities::SpecialBoardFilter.represent(board.milestone)
              end
            end
            expose :assignee, using: ::API::Entities::UserBasic,
              documentation: { type: '::API::Entities::UserBasic', desc: 'Assignee scope of the board. Premium and Ultimate only.' }
            expose :labels, using: ::API::Entities::LabelBasic,
              documentation: {
                type: '::API::Entities::LabelBasic', is_array: true,
                desc: 'Label scope of the board. Premium and Ultimate only.'
              }
            expose :weight, documentation: {
              type: 'Integer', example: 0, desc: 'Weight scope of the board. Premium and Ultimate only.'
            }
          end
        end
      end
    end
  end
end
