module Coach
  # #61 (owner, 2026-11-30): Rails writes every date the coach may say. Tool
  # results keep their YYYY-MM-DD values (the coach needs them to call tools)
  # and gain a ready label next to each one, which the prompt tells the coach to
  # copy exactly:
  #
  #   "due_on" => "2026-11-15"     →  "due_on_label" => "Nov 15"
  #   "target_date" => "2027-05-20" →  "target_date_label" => "May 20, 2027"   (another year: with the year)
  #   "payoff_month" => "2028-06"  →  "payoff_month_label" => "June 2028"     ("November" this year)
  #
  # Dates inside text (AN1's coverage_note) are replaced with their labels.
  # One formatter for tool results, source labels and fallback answers.
  module Dates
    ISO_DAY = /\A\d{4}-\d{2}-\d{2}\z/
    ISO_MONTH = /\A\d{4}-\d{2}\z/
    ISO_DAY_IN_TEXT = /\b\d{4}-\d{2}-\d{2}\b/

    module_function

    # "Nov 15", or "May 20, 2027" when the year isn't today's.
    def day(date, today)
      d = date.is_a?(Date) ? date : Date.iso8601(date.to_s)
      d.year == today.year ? d.strftime("%b %-d") : d.strftime("%b %-d, %Y")
    rescue Date::Error
      date.to_s
    end

    # "Sun, Nov 29", or "Sun, Nov 29, 2025" when the year isn't today's: the
    # client's formatDayWithWeekday style. Also used outside the coach (#52:
    # Home's "imported through" line).
    def weekday_day(date, today)
      d = date.is_a?(Date) ? date : Date.iso8601(date.to_s)
      "#{d.strftime('%a')}, #{day(d, today)}"
    rescue Date::Error
      date.to_s
    end

    # "November", or "June 2028" when the year isn't today's.
    def month(year_month, today)
      d = Date.iso8601("#{year_month}-01")
      d.year == today.year ? d.strftime("%B") : d.strftime("%B %Y")
    rescue Date::Error
      year_month.to_s
    end

    # A JSON-ready tool result (string keys) with a "<key>_label" next to every
    # date or month value, and dates in coverage notes replaced by labels.
    def labelled(value, today)
      case value
      when Array then value.map { |v| labelled(v, today) }
      when Hash
        value.each_with_object({}) do |(key, v), out|
          if key.to_s == "coverage_note" && v.is_a?(String)
            out[key] = v.gsub(ISO_DAY_IN_TEXT) { |iso| day(iso, today) }
            next
          end
          out[key] = labelled(v, today)
          if v.is_a?(String) && v.match?(ISO_DAY)
            out["#{key}_label"] = day(v, today)
          elsif v.is_a?(String) && v.match?(ISO_MONTH)
            out["#{key}_label"] = month(v, today)
          end
        end
      else value
      end
    end
  end
end
