# frozen_string_literal: true

# Rouge's JavaScript lexers check that a name is a call by looking ahead for `(` and a `)` after it. In a
# multiline rule `.*` runs to the end of the input for every name. Stopping at the first `)` finds the same
# calls, and no rule reads what the lookahead captures, so tokens do not change.
module RougeJavascriptCallLookaheadPatch
  SLOW_LOOKAHEAD = '(?=(\(.*\)))'
  # A negated class scans for the first `)` faster than a lazy `.*?`.
  FAST_LOOKAHEAD = '(?=(\([^)]*\)))'

  def self.rewrite(regexp)
    return regexp unless regexp.options.anybits?(Regexp::MULTILINE) && regexp.source.include?(SLOW_LOOKAHEAD)

    Regexp.new(regexp.source.gsub(SLOW_LOOKAHEAD) { FAST_LOOKAHEAD }, regexp.options)
  end

  def to_state(lexer_class)
    state = super
    return state unless lexer_class <= Rouge::Lexers::Javascript

    rules = state.rules.map do |rule|
      if rule.is_a?(Rouge::RegexLexer::Rule)
        Rouge::RegexLexer::Rule.new(RougeJavascriptCallLookaheadPatch.rewrite(rule.re), rule.callback)
      else
        rule
      end
    end

    Rouge::RegexLexer::State.new(state.name, rules)
  end
end

Rouge::RegexLexer::StateDSL.prepend(RougeJavascriptCallLookaheadPatch)
