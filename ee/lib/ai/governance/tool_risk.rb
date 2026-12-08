# frozen_string_literal: true

module Ai
  module Governance
    # The risk the Tool calls by risk card counts a tool call under, shared with the sessions list's
    # filter so a slice and its side panel agree. Only an agent's reviewed list says what the tools a
    # GitLab CLI session recorded do; every other call goes by the name Tool management gives it.
    class ToolRisk
      GLAB_SOURCE = Session.sources.fetch(:claude_code_glab)

      def initialize(container)
        @names = ToolCallNames.new(container)
      end

      # @note `tool_call` holds :tool_name, and the :source and :agent_type of the call's session.
      def of(tool_call)
        action_type =
          if tool_call[:source] == GLAB_SOURCE
            ExternalAgentTools.action_type_of(tool_call[:agent_type], tool_call[:tool_name])
          else
            @names.resolve(tool_call[:tool_name])[:action_type]
          end

        action_type || :unclassified
      end

      # @note :named holds the recorded names classified as `risk` for calls classified by name, and
      #   :by_agent the names for each agent with a reviewed list. For :unclassified, both hold the names
      #   classified as anything else, which an unclassified call's name is not.
      def recorded_names(risk)
        by_agent = ExternalAgentTools.rows.group_by { |row| row[:agent_type] }.to_h do |agent_type, rows|
          action_types = rows.to_h { |row| [row[:name], ExternalAgentTools.action_type_of(agent_type, row[:name])] }

          [agent_type, names_of(action_types, risk)]
        end

        { named: names_of(@names.classified_names, risk), by_agent: by_agent }
      end

      private

      def names_of(action_types, risk)
        classified = action_types.compact
        risk == :unclassified ? classified.keys : classified.filter_map { |name, type| name if type == risk }
      end
    end
  end
end
