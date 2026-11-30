module Coach
  # AS1 (coach Q&A), SPEC_COACH_QA §5 with D-036 (coach Q&A details): every
  # money amount and percentage in the coach's answer must equal a value from
  # this turn's tool results. Enforced in code, not just asked for in the prompt.
  #
  #   money with cents   ($186.40)  equals a tool value to the cent
  #   whole dollars      ($186)     a tool value rounded down or up (the app
  #                                 shows "$63" for 63.73 left, rounding against the user)
  #   percent with a decimal (12.5%) equals a tool percent to one decimal
  #   whole percent      (12%)      a tool percent rounded down or up
  #
  # Amounts with cents count even without "$" ("941.62"): they must equal a
  # tool value to the cent.
  # Signs don't matter ("$12.10 less" states the size of a -12.10 change).
  # Percent values are the tool fields named like a percent (percent, apr);
  # money values are the other two-decimal strings (never ids or counts).
  module FigureCheck
    MONEY = /(?<!\w)-?\$\s?(\d{1,3}(?:,\d{3})+|\d+)(\.\d{1,2})?(?!\d)/
    # An amount written without "$" but with cents ("941.62", "1,686.40") is
    # still money and must be checked (found by the C4 simulator run). Not after
    # "$" (MONEY has it), not a percentage, not part of a longer number or date.
    BARE_MONEY = /(?<![\w.,$])(?<!\$\s)(\d{1,3}(?:,\d{3})+|\d+)(\.\d{2})(?![\d.]|\s?%)/
    PERCENT = /(?<![\w.])(\d+(?:\.\d+)?)\s?%/
    PERCENT_KEY = /percent|apr/

    module_function

    # The figures in `text` that no tool value supports (empty when it passes).
    # question: the user's latest message. Amounts the user wrote themselves
    # ("change my budget to $300") may be repeated back (owner option A,
    # 2026-11-30); they're the user's words, not claims about their data.
    def unmatched(text, results, question: nil)
      money, percents = values(results)
      money = (money + amounts_in(question)).uniq
      bad = []
      text.to_s.scan(MONEY) do |whole, cents|
        amount = BigDecimal("#{whole.delete(',')}#{cents}")
        ok = cents ? money.any? { |v| v == amount } : money.any? { |v| v.floor == amount || v.ceil == amount }
        bad << Regexp.last_match[0].strip unless ok
      end
      text.to_s.scan(BARE_MONEY) do |whole, cents|
        amount = BigDecimal("#{whole.delete(',')}#{cents}")
        bad << Regexp.last_match[0] unless money.any? { |v| v == amount }
      end
      text.to_s.scan(PERCENT) do |(number)|
        value = BigDecimal(number)
        ok = number.include?(".") ? percents.any? { |v| v.round(1) == value } : percents.any? { |v| v.floor == value || v.ceil == value }
        bad << Regexp.last_match[0].strip unless ok
      end
      bad
    end

    # Every amount written in `text` ("$300", "$1,200.50", "941.62"), as positive BigDecimals.
    def amounts_in(text)
      found = text.to_s.scan(MONEY).map { |whole, cents| BigDecimal("#{whole.delete(',')}#{cents}") }
      found + text.to_s.scan(BARE_MONEY).map { |whole, cents| BigDecimal("#{whole.delete(',')}#{cents}") }
    end

    # D-038 (thousands commas in code): "$1200.00" → "$1,200.00", "$12345" →
    # "$12,345". Only "$" amounts of four or more digits written without commas;
    # every digit stays, so the value never changes. Years and counts have no
    # "$" and are untouched.
    COMMALESS = /(?<![\w.,])(-?\$\s?)(\d{4,})(\.\d{1,2})?(?![\d,])/

    # D-038: paired emphasis markers ("**$4,231.76**", "__note__") are removed,
    # keeping the words inside; the app shows plain text and bolds amounts
    # itself. A lone * or _ is never touched ("SQ *HARBOR BEAN", "file_name").
    BOLD = /\*\*(?=\S)(.+?)(?<=\S)\*\*|__(?=\S)(.+?)(?<=\S)__/

    def without_bold(text) = text.to_s.gsub(BOLD) { Regexp.last_match(1) || Regexp.last_match(2) }

    # The one formatting step (D-038), run before the figure check so the text
    # checked is exactly the text shown: paired bold removed, then thousands commas.
    def format_reply(text) = with_commas(without_bold(text))

    def with_commas(text)
      text.to_s.gsub(COMMALESS) do
        sign_dollar, whole, cents = Regexp.last_match.captures
        "#{sign_dollar}#{whole.reverse.scan(/\d{1,3}/).join(',').reverse}#{cents}"
      end
    end

    # [money values, percent values] (absolute) from tool results.
    def values(results)
      money = []
      percents = []
      walk = lambda do |node, key|
        case node
        when Hash then node.each { |k, v| walk.call(v, k.to_s) }
        when Array then node.each { |v| walk.call(v, key) }
        when String, Numeric
          if key.to_s.match?(PERCENT_KEY)
            number = numeric(node) and percents << number.abs
          elsif node.is_a?(String) && node.match?(/\A-?\d+\.\d{2}\z/) # money is always a two-decimal string
            money << BigDecimal(node).abs
          end
        end
      end
      Array(results).each { |r| walk.call(r, nil) }
      [money.uniq, percents.uniq]
    end

    def numeric(node)
      return BigDecimal(node.to_s) if node.is_a?(Numeric)
      return nil unless node.match?(/\A-?\d+(\.\d+)?\z/)

      BigDecimal(node)
    end
  end
end
