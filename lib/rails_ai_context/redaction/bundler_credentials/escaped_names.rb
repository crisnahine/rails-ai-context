# frozen_string_literal: true

autoload :StringScanner, "strscan"

module RailsAiContext
  module Redaction
    module BundlerCredentials
      # A credential's name or gem server written with escapes in double quotes (`"BUNDLE\u005fGEMS__EXAMPLE__COM"`),
      # which JSON, YAML, Ruby and JavaScript read as the plain name. The line is scanned with each such name decoded,
      # and the edits are mapped back onto the line as written, so the name keeps its spelling.
      module EscapedNames
        ESCAPE = %r{\\(?:u(\h{4})|u\{(\h{1,6})\}|U(\h{8})|x(\h{2})|(/))}
        NAME_CHAR = %r{[A-Za-z0-9_.:/-]}
        SPELLED = /\A(?:#{NAME}|#{CONFIG_KEY})\z/

        private

        # [the line with each escaped name decoded, its spans as [decoded begin, decoded end, begin, end]], or nil
        # for a line that spells none. Each string is read once, left to right.
        def spelled_names(line)
          return nil unless line.include?("\\") && line.include?('"')

          text = line.b
          scanner = StringScanner.new(text)
          spans = []
          decoded = +"".b
          copied = 0
          at = 0
          while (open = text.index('"', at))
            scanner.pos = open + 1
            scanner.skip(DQ_BODY)
            close = scanner.pos
            break unless text.getbyte(close) == 34

            name = text.byteslice(open + 1...close)
            if name.include?("\\") && (plain = plain_name(name))
              decoded << text.byteslice(copied...(open + 1))
              spans << [ decoded.bytesize, decoded.bytesize + plain.bytesize, open + 1, close ]
              decoded << plain
              copied = close
            end
            at = close + 1
          end
          return nil if spans.empty?

          [ decoded << text.byteslice(copied..), spans ]
        end

        # The name as the file's reader sees it, when every escape in it is a name character and it names a credential.
        def plain_name(written)
          plain = written.gsub(ESCAPE) do |escape|
            match = Regexp.last_match
            next "/" if match[5]

            code = (match[1] || match[2] || match[3] || match[4]).hex
            code < 128 && code.chr.match?(NAME_CHAR) ? code.chr : escape
          end
          return nil if plain.include?("\\") || !plain.match?(SPELLED)

          credential?(plain.start_with?("BUNDLE_") ? plain : "BUNDLE_#{plain.upcase.gsub('.', '__')}") ? plain : nil
        end

        # An edit on the decoded line, on the line as written. An edit that cuts into a decoded name covers its
        # whole written spelling.
        def written_edits(spans, edits)
          edits.map { |start, stop, replacement| [ written_at(spans, start, true), written_at(spans, stop, false), replacement ] }
        end

        # A binary search, so a line of many names and many edits costs their product's log, not the product.
        def written_at(spans, at, start)
          index = spans.bsearch_index { |span| span[1] > at } || spans.size
          from, _, written_from, written_to = spans[index]
          return start ? written_from : written_to if from && at > from

          before = index.positive? ? spans[index - 1] : nil
          at + (before ? before[3] - before[1] : 0)
        end
      end
    end
  end
end
