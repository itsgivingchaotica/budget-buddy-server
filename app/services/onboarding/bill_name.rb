module Onboarding
  # K-2 (tidy bill names), D-034 (plan draft honesty and display) point 3:
  # a readable name for a detected bill, made from the bank description.
  # Deterministic; display only. The raw merchant key (`key` in
  # Facts#likely_bills) stays as it was for matching, and the user can still
  # edit the name in question 3 and on the draft plan (C6).
  #
  # Rules, in order:
  #   1. ".COM" (and ".NET", ".ORG") at the end of a word is dropped: NETFLIX.COM → Netflix
  #   2. store IDs: "#1234", "STORE 0042", "STR 12" are dropped
  #   3. noise words are dropped: USA, US, INC, LLC, CO, PAYMENT, PMT, PYMT, AUTOPAY, ONLINE
  #   4. trailing numbers (and codes with digits, like X8812 or 2K3) are dropped
  #   5. Title Case; small joining words (of, and, the, for, to, at, in) lower case unless first;
  #      words with "&" (AT&T) stay as they are
  #   6. if nothing is left, the original in Title Case
  module BillName
    NOISE = %w[USA US INC LLC CO PAYMENT PMT PYMT AUTOPAY ONLINE].freeze
    SMALL = %w[of and the for to at in].freeze

    module_function

    def tidy(description)
      text = description.to_s.squish
      return "" if text.empty?

      words = text.gsub(/(\w)\.(COM|NET|ORG)\b/i, '\1')            # 1
                  .gsub(/#\s*\d+|\b(?:STORE|STR)\s*#?\s*\d+\b/i, " ") # 2
                  .split(/[\s*]+/).reject(&:empty?)
      words = words.reject { |w| NOISE.include?(w.upcase.delete(".,")) } # 3
      words.pop while words.any? && words.last.match?(/\d/)              # 4
      words = words.map { |w| w.gsub(/\A[^\w&]+|[^\w&]+\z/, "") }.reject(&:empty?)
      words = text.split if words.empty?                                 # 6
      title(words)
    end

    def title(words)
      words.each_with_index.map do |w, i|
        next w if w.include?("&")
        next w.downcase if i.positive? && SMALL.include?(w.downcase)

        w.downcase.capitalize
      end.join(" ")
    end
  end
end
