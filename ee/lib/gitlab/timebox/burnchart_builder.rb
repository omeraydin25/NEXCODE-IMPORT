# frozen_string_literal: true

module Gitlab
  module Timebox
    # Builds the burnup chart of a timebox (milestone or iteration) by replaying its resource events
    # in order and keeping running totals, one data point per date with a change.
    #
    # Each event costs O(1): an item's parent is its replayed `parent_id`, and each parent keeps
    # running sums over its children in the timebox.
    class BurnchartBuilder
      ArgumentError = Class.new(StandardError)
      FieldsError = Class.new(StandardError)
      UnsupportedTimeboxError = Class.new(StandardError)
      UnsupportedEventTypeError = Class.new(StandardError)

      REQUIRED_RESOURCE_EVENT_FIELDS = %w[id event_type issue_id value action created_at].freeze

      # One data point per day with a change. Imports keep old event dates, so a timebox can have a change
      # on every day of a long range. The limit sits well above normal use and bounds work and response size.
      MAX_DATA_POINTS = 2_000

      TOTAL_FIELDS = %i[scope_count scope_weight completed_count completed_weight].freeze
      NO_CONTRIBUTION = [0, 0, 0, 0].freeze
      # Children in the timebox: count, closed count, weight, closed weight, count with a weight.
      NO_CHILDREN = [0, 0, 0, 0, 0].freeze

      # @param timebox [Milestone, Iteration]
      # @param resource_events [PG::Result] events selected with `aliased_for_timebox_report`, ordered by `created_at`
      def initialize(timebox, resource_events)
        @resource_events = resource_events
        @timebox = timebox
        @item_states = {}
        @totals = NO_CONTRIBUTION
        @contributions = {}
        @child_parts = {}
        @children_sums = Hash.new(NO_CHILDREN)
      end

      # @return [Array] A sparse array with one entry per date where an event changed the totals.
      #                 Callers fill the gaps between points.
      def build
        check_arguments!

        @data_points = []
        @limit_exceeded = false

        return @data_points if @resource_events.ntuples < 1

        cursor = 0
        point_date = date_range.first

        while point_date <= date_range.last
          next_date = point_date + 1.day

          # Events are ordered by created_at, so a single forward cursor suffices.
          while cursor < @resource_events.ntuples && (event = @resource_events[cursor])['created_at'] < next_date
            apply_event(event)
            cursor += 1
          end

          @data_points.push({ date: point_date, **TOTAL_FIELDS.zip(@totals).to_h })

          if @data_points.size > MAX_DATA_POINTS
            @limit_exceeded = true
            break
          end

          break if cursor >= @resource_events.ntuples

          # Jump to the next event's day so the result is sparse and cost does not scale
          # with the date range. The burnup frontend fills the gaps between points.
          next_created_at = @resource_events[cursor]['created_at']
          point_date = [next_date, next_created_at.to_date - 1.day].max
          point_date += 1.day until next_created_at < point_date + 1.day
        end

        @data_points
      end

      def limit_exceeded?
        @limit_exceeded
      end

      private

      attr_reader :timebox, :item_states

      def date_range
        @date_range ||= begin
          end_date = [[Date.current, timebox.due_date].compact.min, timebox.start_date].compact.max

          timebox.start_date..end_date
        end
      end

      def check_arguments!
        raise ArgumentError unless timebox.is_a?(Milestone) || timebox.is_a?(Iteration)
        raise UnsupportedTimeboxError if timebox.start_date.blank? || timebox.due_date.blank?
        raise ArgumentError unless @resource_events.is_a? PG::Result
        raise FieldsError unless valid_resource_event_columns?
      end

      def valid_resource_event_columns?
        REQUIRED_RESOURCE_EVENT_FIELDS
          .map { |column| @resource_events.fields.include? column }
          .all? true
      end

      def apply_event(event)
        item_ids = [event['issue_id']]

        case event['event_type']
        when ::Timebox::EventAggregationService::EVENT_TYPE[:timebox]
          handle_resource_timebox_event(event)
        when ::Timebox::EventAggregationService::EVENT_TYPE[:state]
          handle_state_event(event)
        when ::Timebox::EventAggregationService::EVENT_TYPE[:weight]
          handle_weight_event(event)
        when ::Timebox::EventAggregationService::EVENT_TYPE[:link]
          handle_resource_link_event(event)
          item_ids << event['value']
        else
          raise UnsupportedEventTypeError, event['event_type']
        end

        item_ids.flat_map { |id| [id, *update_child_part(id)] }.uniq.each { |id| update_contribution(id) }
      end

      def handle_resource_timebox_event(event)
        item_state = find_or_build_state(event['issue_id'])
        is_add_event = event['action'] == ResourceTimeboxEvent.actions[:add]

        # Replacing the timebox writes only an `add` event for the new one, so a target other than this
        # timebox takes the item out of it.
        item_state[:timebox] = is_add_event ? event['value'] : nil
      end

      def handle_state_event(event)
        item_state = find_or_build_state(event['issue_id'])
        item_state[:state] = event['value']
      end

      def handle_weight_event(event)
        item_state = find_or_build_state(event['issue_id'])
        item_state[:weight] = event['value'] || 0
      end

      def handle_resource_link_event(event)
        parent_id = event['issue_id']
        child = find_or_build_state(event['value'])
        find_or_build_state(parent_id)

        case event['action']
        when ::WorkItems::ResourceLinkEvent.actions[:add]
          # Moving a child writes no `remove` event for its previous parent.
          child[:parent_id] = parent_id
        when ::WorkItems::ResourceLinkEvent.actions[:remove]
          child[:parent_id] = nil if child[:parent_id] == parent_id
        end
      end

      def find_or_build_state(issue_id)
        item_states[issue_id] ||= {
          timebox: nil,
          weight: 0,
          state: ResourceStateEvent.states[:opened],
          parent_id: nil
        }
      end

      def update_child_part(id)
        item = item_states[id]
        parent_id = item[:parent_id]
        part = parent_id && in_timebox?(item) ? child_part(item) : NO_CHILDREN
        old_parent_id, old_part = @child_parts.fetch(id, [nil, NO_CHILDREN])
        return [] if old_parent_id == parent_id && old_part == part

        @children_sums[old_parent_id] = subtract(@children_sums[old_parent_id], old_part) if old_parent_id
        @children_sums[parent_id] = add(@children_sums[parent_id], part) if parent_id
        @child_parts[id] = [parent_id, part]

        [old_parent_id, parent_id].compact
      end

      def update_contribution(id)
        contribution = item_contribution(id)
        previous_contribution = @contributions.fetch(id, NO_CONTRIBUTION)

        @totals = add(subtract(@totals, previous_contribution), contribution)
        @contributions[id] = contribution
      end

      def item_contribution(id)
        item = item_states[id]
        count, closed_count, weight, closed_weight, weighted_count = @children_sums[id]

        # Only an issue in the timebox rolls up its children. Otherwise they count on their own.
        return [count, weight, closed_count, closed_weight] unless in_timebox?(item) && item[:parent_id].nil?

        completed = closed?(item) && closed_count == count ? 1 : 0

        if weighted_count == 0
          [1, item[:weight], completed, closed?(item) ? item[:weight] : 0]
        else
          [1, weight, completed, closed_weight]
        end
      end

      def child_part(item)
        closed = closed?(item) ? 1 : 0
        weight = item[:weight]

        [1, closed, weight, closed * weight, weight == 0 ? 0 : 1]
      end

      def in_timebox?(item)
        item[:timebox] == timebox.id
      end

      def closed?(item)
        item[:state] == ResourceStateEvent.states[:closed]
      end

      def add(left, right)
        left.zip(right).map { |a, b| a + b }
      end

      def subtract(left, right)
        left.zip(right).map { |a, b| a - b }
      end
    end
  end
end
