# frozen_string_literal: true

module Gitlab
  class ClosingIssueExtractor
    # Rubular: https://rubular.com/r/PqADDyNVtBUpXl
    # Note that it's not possible to use Gitlab::UntrustedRegexp for LINK_PATTERN,
    # as `(?<!` is unsupported in `re2`, see https://github.com/google/re2/wiki/Syntax
    HTTP_LINK_PATTERN = %r{((http|https)://[^\s>]{1,300})(?<!\?|!|\.|,|:)}

    ISSUE_CLOSING_REGEX = begin
      link_pattern = HTTP_LINK_PATTERN

      pattern = Gitlab.config.gitlab.issue_closing_pattern
      pattern = pattern.sub('%{issue_ref}', "(?:(?:#{link_pattern})|(?:#{Issue.reference_pattern}))")
      Regexp.new(pattern).freeze
    end

    MAX_CLOSING_ISSUES = 500

    # Matches a negation, such as "not", "never" or "doesn't", at the end of the text before a
    # closing keyword, in any case. The whitespace after the negation can include one line break,
    # but not a blank line.
    NEGATION_BEFORE_KEYWORD_REGEX =
      /(?i:\b(?:not|cannot|never)|n['’]t)(?=\s)[ \t]{0,32}(?:\r?\n[ \t]{0,32})?\z/

    # Bytes to look back from a keyword. Longer than the longest negation and whitespace that
    # NEGATION_BEFORE_KEYWORD_REGEX matches, so the word boundary before the negation is inside it.
    NEGATION_LOOKBACK_BYTES = 80

    def initialize(project, current_user = nil)
      @project = project
      @extractor = Gitlab::ReferenceExtractor.new(project, current_user)
    end

    def closed_by_message(message)
      return [] if message.nil?

      ignore_negated = Feature.enabled?(:ignore_negated_issue_closing_keywords, @project) &&
        @project.project_setting.ignore_negated_closing_keywords?

      closing_statements = []
      message.scan(ISSUE_CLOSING_REGEX) do
        match = Regexp.last_match
        next if ignore_negated && negated?(message, match.byteoffset(0).first)

        closing_statements << match[0]
      end

      @extractor.analyze(closing_statements.join(" "))
      relevant_records = @extractor.issues_and_work_items

      relevant_records = relevant_records.first(MAX_CLOSING_ISSUES)
      relevant_records.reject do |issue|
        @extractor.project.forked_from?(issue.project)
      end
    end

    private

    # @note Uses byte offsets so the check stays constant time for each match, even in long non-ASCII messages.
    def negated?(message, keyword_byte_offset)
      return false if keyword_byte_offset == 0

      lookback_start = [keyword_byte_offset - NEGATION_LOOKBACK_BYTES, 0].max
      # Read binary messages as UTF-8 so a curly apostrophe matches, and replace bytes broken by the
      # lookback starting inside a multibyte character.
      text_before = message.byteslice(lookback_start...keyword_byte_offset).force_encoding(Encoding::UTF_8).scrub

      NEGATION_BEFORE_KEYWORD_REGEX.match?(text_before)
    end
  end
end
