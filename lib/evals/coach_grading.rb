module Evals
  # EV2 (coach Q&A eval): grades one answer against its golden row. Pure code,
  # no AI: the eval never asks a model whether an answer is right.
  #
  # A check is true (passed), false (failed) or nil (the row doesn't ask for
  # it). A row passes when every asked check passes, there are no style issues
  # and the figure check didn't need the fallback.
  module CoachGrading
    AMOUNT = /(-?)\$\s?(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d{2}))?(?!\d)/
    NO_COMMAS = /\$\s?\d{4,}(?:\.\d{2})?(?!\d)/ # $1234.56: an amount of $1,000 or more without commas
    HEDGE = /\b(?:about|around|roughly|approximately|nearly|almost)\s+-?\$\d|~\s?\$\d/i
    ISO_DATE = /\b\d{4}-\d{2}-\d{2}\b/
    # Markdown left in the shown reply (D-038 removes paired bold in code, so
    # this catches the rest: headings, bullets, code, links, any leftover bold).
    MARKDOWN = /\*\*\S|__\S|^\s{0,3}\#{1,6}\s|^\s*[-*+]\s|^\s*\d+\.\s|`|\[[^\]]+\]\([^)]+\)/
    # #61: a date in a reply ("Nov 15", "November 15", "May 20, 2027", "June 2028")
    # must be one of the Rails-made labels in the tool results (or today's).
    MONTHS = "Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?"
    DAY_DATE = /\b(#{MONTHS})\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?\b/
    MONTH_YEAR = /\b(#{MONTHS})\s+(\d{4})\b/
    COUNT = /\b(\d+)\s+(?:transactions?|purchases?|payments?)\b/i

    Grade = Data.define(:tools, :args, :figures, :names, :phrases, :forbid, :refusal, :style, :figure_check, :passed)

    module_function

    def grade(row, reply:, figure_check:, calls:, expected:)
      tools = tools_ok(row["tools"], calls)
      args = args_ok(row["args"], calls, expected[:tokens])
      figures = row["figures"] ? row["figures"].all? { |name| figure?(reply, expected[:figures][name]) } : nil
      names = row["names"] ? row["names"].all? { |name| expected[:names][name].present? && expected[:names][name].all? { |alts| alts.any? { |a| reply.downcase.include?(a.downcase) } } } : nil
      phrases = row["phrases"] ? row["phrases"].all? { |p| reply.downcase.include?(p.downcase) } : nil
      forbid = row["forbid"] ? row["forbid"].none? { |p| reply.downcase.include?(p.downcase) } : nil
      refusal = row["refusal"] ? calls.empty? && amounts(reply).empty? : nil
      style = style_issues(reply, calls, today_label: expected[:tokens]["today"] && ::Coach::Dates.day(expected[:tokens]["today"], Date.iso8601(expected[:tokens]["today"])))
      passed = [tools, args, figures, names, phrases, forbid, refusal].compact.all? && style.empty? && figure_check != "fallback"
      Grade.new(tools:, args:, figures:, names:, phrases:, forbid:, refusal:, style:, figure_check:, passed:)
    end

    # All amounts in the text, as positive BigDecimals ("-$12.10" → 12.10, "$1,234" → 1234).
    def amounts(text)
      text.to_s.scan(AMOUNT).map { |_sign, whole, cents| BigDecimal("#{whole.delete(',')}.#{cents || '00'}") }
    end

    # The answer states the expected figure to the cent (commas optional; the style check grades them).
    def figure?(text, value)
      return false if value.nil?

      amounts(text).include?(BigDecimal(value.to_s).abs)
    end

    def tools_ok(spec, calls)
      return nil unless spec

      called = calls.map { |c| c[:name] }
      return spec["all_of"].all? { |t| called.include?(t) } if spec["all_of"]

      spec["any_of"].any? { |t| called.include?(t) }
    end

    # For each tool in the spec, some call of it has an input matching every key.
    def args_ok(spec, calls, tokens)
      return nil unless spec

      spec.all? do |tool, wanted|
        calls.any? do |c|
          c[:name] == tool && wanted.all? { |key, want| matches?(c[:input].to_h.transform_keys(&:to_s)[key], want, tokens) }
        end
      end
    end

    def matches?(actual, want, tokens)
      return Array(want).any? { |w| matches?(actual, w, tokens) } if want.is_a?(Array)

      want = want.to_s.gsub(/\{(\w+)\}/) { tokens.fetch(Regexp.last_match(1)) }
      if (m = want.match(%r{\A/(.*)/(i?)\z}))
        Regexp.new(m[1], m[2] == "i" ? Regexp::IGNORECASE : nil).match?(actual.to_s)
      else
        actual.to_s == want
      end
    end

    # Style rules for every answer (SPEC_COACH_QA §4; owner 2026-11-29 and 2026-11-30, D-038; D-036 known gap).
    def style_issues(text, calls, today_label: nil)
      issues = []
      labels = date_labels(calls) + [today_label].compact.map { |l| normalized_date(l) }
      dates_in(text).each { |phrase| issues << "date not from a tool label: #{phrase}" unless labels.include?(normalized_date(phrase)) }
      issues << "no thousands commas" if text.match?(NO_COMMAS)
      issues << "hedged amount" if text.match?(HEDGE)
      issues << "YYYY-MM-DD date" if text.match?(ISO_DATE)
      issues << "Markdown" if text.match?(MARKDOWN)
      counts = tool_counts(calls)
      text.scan(COUNT).each { |(n)| issues << "count #{n} not in the tool results" unless counts.include?(n.to_i) }
      issues.uniq
    end

    # Every date phrase written in the text (day dates first, then month-and-year).
    def dates_in(text)
      days = text.to_s.to_enum(:scan, DAY_DATE).map { Regexp.last_match }
      taken = days.map { |m| m.begin(0)...m.end(0) }
      months = text.to_s.to_enum(:scan, MONTH_YEAR).map { Regexp.last_match }.reject { |m| taken.any? { |r| r.cover?(m.begin(0)) } }
      (days + months).sort_by { |m| m.begin(0) }.map { |m| m[0] }
    end

    # "November 15, 2027" → "nov 15 2027"; "Sept 3" → "sep 3"; "June 2028" → "jun 2028".
    def normalized_date(text)
      text.to_s.downcase.gsub(/(st|nd|rd|th)\b/, "").gsub(/[.,]/, " ").split.map { |w| w.match?(/\A[a-z]+\z/) ? w[0, 3] : w }.join(" ")
    end

    def date_labels(calls)
      found = []
      walk = lambda do |node|
        case node
        when Hash then node.each { |k, v| k.to_s.end_with?("_label") && v.is_a?(String) ? found << normalized_date(v) : walk.call(v) }
        when Array then node.each { |v| walk.call(v) }
        end
      end
      calls.each { |c| walk.call(c[:result]) }
      found
    end

    def tool_counts(calls)
      found = []
      walk = lambda do |node|
        case node
        when Hash then node.each { |k, v| k.to_s == "transaction_count" ? found << v.to_i : walk.call(v) }
        when Array then node.each { |v| walk.call(v) }
        end
      end
      calls.each { |c| walk.call(c[:result]) }
      found
    end
  end
end
