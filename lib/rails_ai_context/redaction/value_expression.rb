# frozen_string_literal: true

autoload :StringScanner, "strscan"

module RailsAiContext
  module Redaction
    # The string literals a value written as code can evaluate to: a ternary's branches, either side of `||`,
    # `&&` or `rescue`, a value in brackets, a `fetch` default, a block's value, a heredoc. A literal the value
    # only reads from (an index, a call's argument, a ternary's condition, a comparison's operand) is none, and
    # a pair inside a hash or a call whose key names a secret is governed by that key. The value is read once,
    # left to right, and ends where the expression does: a separator, a closer it did not open, a modifier, or
    # a second operand with no operator before it, which is prose or a command's argument; a string literal right
    # after another is the same one. A value the line leaves open (a bracket, a block, a statement, a string, a
    # trailing operator, a backslash) is handed on and read on from the next line's start; one that ends the line
    # on an operand is handed on as `trailing`, read on only by a line that starts with an operator.
    #
    # Offsets are byte offsets into a binary copy of the line.
    module ValueExpression
      # `value` says a literal read in the frame's current element is one the value can be, `name` is the key
      # that governs it, and `base` is what an element starts with. An element ends at a comma, a ternary's
      # condition at its `?`.
      Frame = Struct.new(:kind, :value, :name, :base, :fetch, :segment, :ternary)
      # `open` is what the next line resumes from, nil when the value closed on this one.
      Read = Struct.new(:stop, :literals, :heredocs, :open)

      DOUBLE = /"#{BundlerCredentials::RUBY_DQ_BODY}"/
      SINGLE = /'(?:[^'\\]|\\.)*+'/
      # A JavaScript template literal, or a Ruby command's output.
      BACKTICK = /`(?:[^`\\]|\\.)*+`/
      QUOTED = { 34 => DOUBLE, 39 => SINGLE, 96 => BACKTICK }.freeze
      # A percent literal opens on any ASCII punctuation but `_` and a backslash; a bracket closes on its pair.
      DELIMITER = /[!-\/:-@\[\]^`{-~]/
      PERCENT = /%([qQwWrisIx]?)(?=#{DELIMITER})/
      PERCENT_CLOSE = (33..126).map(&:chr).grep(DELIMITER)
                               .to_h { |open| [ open, { "(" => ")", "[" => "]", "{" => "}", "<" => ">" }.fetch(open, open) ] }.freeze
      PERCENT_SCAN = PERCENT_CLOSE.to_h { |open, close| [ open, Regexp.new("[\\\\#{Regexp.escape(open)}#{Regexp.escape(close)}]") ] }.freeze
      # A regexp, a symbol list or a command: none is a string the value can be.
      PERCENT_TOKEN = %w[r i s I x].freeze
      # A regexp literal, one token so a quote in it opens no string; a class may hold `/`, as in JavaScript.
      REGEXP = %r{/(?:\#\{(?:[^{}"']|"(?:[^"\\]|\\.)*+"|'[^']*+'|\{[^{}]*+\})*+\}|[^/\\\[]|\\.|\[(?:[^\]\\]|\\.)*+\])*+/[a-z]*}
      # How far the close of a regexp, a percent token or a percent string inside a string is looked for: past it, one
      # is read as unclosed. Each ends the value where it starts when unclosed, so a line of many that never close
      # is read in time linear in its length.
      TOKEN_SPAN = 4096
      REGEXP_AT = /\A#{REGEXP}/
      HEREDOC = /<<([~-]?)(["'`]?)([A-Za-z_]\w*)\2/
      WORD = /[@$]{0,2}[A-Za-z_]\w*+[?!]?|\d[\w.]*+/
      LABEL = /([A-Za-z_]\w*+[?!]?):(?!:)/
      SYMBOL = /:(?:[A-Za-z_]\w*+[?!=]?|\[\]=?|[-+*\/%<>=!~^&|]++)/
      SPACE = /[ \t]++/
      KEY_ARROW = /[ \t]*+=>[ \t]*+/
      KEY_COLON = /:(?!:)[ \t]*+/
      COMPARISON = /===|==|!=|=~|!~|<=>|<=|>=|<(?![<%])|>/
      OPERATOR = /\*\*=?|\|\|=?|&&=?|<<=?|>>=?|->|&\.|::|\.\.\.?|[-+*\/%^|&!~.]=?|=/
      ERB_OPEN = /<%[=-]?[ \t]*+/
      ERB_CLOSE = /-?%>/
      LINE_END = /\\[ \t]*+\z/
      # The rest of a string a line before left open, to its closing quote.
      QUOTE_REST = { '"' => /#{BundlerCredentials::RUBY_DQ_BODY}"/, "'" => /(?:[^'\\]|\\.)*+'/, "`" => /(?:[^`\\]|\\.)*+`/ }.freeze
      # Keywords that end the value when it is not inside brackets: `a = b if c` assigns b.
      ENDING = /(?:if|unless|while|until|and|or|then|in)(?![\w?!:])/
      OPERAND_KEYWORDS = %w[rescue not defined?].freeze
      # A statement these open runs to its own `end`, inside a block or as the value itself.
      STATEMENT_KEYWORDS = %w[if unless case begin while until for].freeze

      class << self
        # The literals at `start`, as [from, to, name] content ranges, and each heredoc as [name, mode, tag]. The
        # block maps a key's text to the name it reads as, or nil when it names no secret. `resume` is the
        # `open` of the line before, read on from `start`. `quoted` says the name is inside a string, so a quote
        # the line does not close is that string's end, not a string the value opens. `labeled` says a `:` follows
        # the name, as in YAML or prose, where `if` starts no statement. `templates` says a backtick opens a string,
        # as in JavaScript.
        def read(text, start, name, resume: nil, quoted: false, labeled: false, templates: false, &namer)
          scanner = StringScanner.new(text)
          scanner.pos = start
          frames, state = resume || fresh(scanner, name, quoted, labeled, templates)
          frames.each { |frame| frame.segment = [] }
          # A line break ends a statement in a block's body.
          state[:operand] = false if resume && !state[:continued] && !state[:quote] && %i[do statement block].include?(frames.last.kind)
          condition_end(state) if resume && !state[:continued] && state[:when].equal?(frames.last)
          state[:last] = nil
          state[:spaced] = false
          state[:continued] = false
          state[:opened_at] = nil
          literals = []
          heredocs = []

          stop = state[:quote] && string_rest(text, scanner, frames.last, literals, state)
          until stop || scanner.eos?
            frame = frames.last
            if scanner.skip(SPACE)
              state[:spaced] = true
              next unless frames.size == 1 && scanner.match?(ENDING) && (state[:operand] || !STATEMENT_KEYWORDS.include?(scanner.check(/\w+/)))

              stop = :stop
              break
            end

            state[:adjacent] = state[:string]
            state[:string] = false
            result = step(text, scanner, frame, frames, literals, heredocs, state, namer)
            stop = result if result == :stop || result == :eol
            state[:spaced] = false
          end

          state[:trailing] = frames.size == 1 && state[:operand] && !state[:continued] && !state[:quote]
          Read.new(scanner.pos, literals.compact, heredocs, stop == :stop ? nil : [ frames, state ])
        end

        # Whether an open value closed on its line's last operand, so only a line that starts with an operator
        # goes on with it.
        def trailing?(open)
          open[1][:trailing]
        end

        # Whether an open value is in a string or a percent literal.
        def in_string?(open)
          !open[1][:quote].nil?
        end

        # Where on its line the string an open value is in opened, nil when it opened on a line before.
        def opened_at(open)
          open[1][:opened_at]
        end

        # Whether an open value is in a string, not a list of words, or joined to the next line by a backslash.
        def joined?(open)
          quote = open[1][:quote]
          (quote && !quote[2]) || open[1][:continued]
        end

        private

        def fresh(scanner, name, quoted, labeled, templates)
          scanner.skip(ERB_OPEN)
          state = { operand: false, compare: false, quote: nil, string: false, quoted: quoted, labeled: labeled, templates: templates }
          [ [ Frame.new(:top, true, name, [ true, name ], false, [], 0) ], state ]
        end

        # One token; :stop where the value ends, :eol where only the line does.
        def step(text, scanner, frame, frames, literals, heredocs, state, namer)
          case text.getbyte(scanner.pos)
          when 34, 39, 96 then literal(text, scanner, frame, frames, literals, state, namer)
          when 35 then :eol
          when 59 then semicolon(scanner, frames, state)
          when 92 then scanner.skip(LINE_END) ? continued(state) : :stop
          when 40, 91, 123 then open(text, scanner, frame, frames, state)
          when 41, 93, 125 then close(scanner, frames, state)
          when 44 then comma(scanner, frame, frames, state)
          when 63 then question(text, scanner, frame, literals, state)
          when 58 then colon(text, scanner, frame, frames, state, namer)
          else other(text, scanner, frame, frames, literals, heredocs, state, namer)
          end
        end

        # A `;` ends the value, or a statement in it, or a `when`'s condition.
        def semicolon(scanner, frames, state)
          return :stop if frames.size == 1

          scanner.pos += 1
          return condition_end(state) if state[:when].equal?(frames.last)

          operator(";", state)
        end

        # A backslash at the line's end joins the next line to this one, a string after a string too.
        def continued(state)
          state[:continued] = true
          state[:string] = state[:adjacent]
          :eol
        end

        def literal(text, scanner, frame, frames, literals, state, namer)
          at = scanner.pos
          return :stop if juxtaposed?(frames, state) && !state[:adjacent]
          return :stop if text.getbyte(at) == 96 && !state[:templates]
          return unclosed(text, scanner, frame, literals, state, [ text.byteslice(at), nil ]) unless scanner.skip(QUOTED[text.getbyte(at)])

          content = [ at + 1, scanner.pos - 1 ]
          return if key(text, scanner, frame, content, state, namer)

          record(frame, literals, content, state)
          state[:string] = true
          nil
        end

        # A string the line does not close: the rest of the line is its content, and the next line resumes in it.
        # After an operand, or with the name inside a string, the quote closes something the value is inside.
        def unclosed(text, scanner, frame, literals, state, quote)
          return :stop if state[:quoted] || (state[:operand] && !state[:adjacent])

          record(frame, literals, [ scanner.pos + 1, text.bytesize ], state)
          state[:quote] = quote
          state[:opened_at] = scanner.pos
          scanner.terminate
          :eol
        end

        # The string a line before left open, read to its closing quote; :eol when this line does not close it either.
        def string_rest(text, scanner, frame, literals, state)
          scanner.skip(SPACE)
          from = scanner.pos
          quote = state[:quote]
          open, depth = quote
          if depth
            to, quote[1] = percent_end(text, from, open, depth)
          elsif scanner.skip(QUOTE_REST[open])
            to = scanner.pos - 1
          end
          record(frame, literals, [ from, to || text.bytesize ], state)
          if to.nil?
            scanner.terminate
            return :eol
          end

          state[:quote] = nil
          state[:string] = true
          scanner.pos = to + 1
          nil
        end

        # A literal or a word followed by `=>`, or by `:` inside a hash or a call, is a key: it names the next value.
        def key(text, scanner, frame, content, state, namer)
          arrow = scanner.skip(KEY_ARROW)
          colon = !arrow && frame.kind != :top && frame.ternary.zero? && scanner.skip(KEY_COLON)
          return false unless arrow || colon

          name_element(frame, text.byteslice(content[0]...content[1]), namer)
          state[:operand] = false
          state[:compare] = false
          true
        end

        # A key that names a secret governs its value; any other key's value is none of the secret's, as a lone
        # literal under it would not be.
        def name_element(frame, key, namer)
          name = frame.kind == :index ? nil : namer.call(key)
          frame.value, frame.name = name ? [ true, name ] : [ false, nil ]
        end

        def record(frame, literals, content, state)
          compared = state[:compare]
          state[:compare] = false
          state[:operand] = true
          state[:inert] = true
          state[:last] = nil
          return unless frame.value && frame.name && !compared

          state[:last] = literals.size
          frame.segment << literals.size
          literals << [ content[0], content[1], frame.name ]
        end

        def juxtaposed?(frames, state)
          frames.size == 1 && state[:operand] && state[:spaced]
        end

        def open(text, scanner, frame, frames, state)
          byte = text.getbyte(scanner.pos)
          return :stop if byte != 123 && juxtaposed?(frames, state)

          kind = if byte == 123 then state[:operand] ? :block : :hash
          elsif state[:operand] then byte == 40 ? :call : :index
          else byte == 40 ? :group : :array
          end
          scanner.pos += 1
          push(frames, frame, kind, kind == :call && text.byteslice([ scanner.pos - 6, 0 ].max, 5) == "fetch")
          state[:operand] = false
          state[:compare] = false
          nil
        end

        def push(frames, frame, kind, fetch = false)
          inherited = frame.value ? [ true, frame.name ] : [ false, nil ]
          base = %i[call index hash].include?(kind) ? [ false, nil ] : inherited
          frames << Frame.new(kind, *base, base, fetch && inherited, [], 0)
        end

        def close(scanner, frames, state)
          return :stop if frames.size == 1

          frames.pop
          scanner.pos += 1
          state[:operand] = true
          state[:inert] = false
          nil
        end

        # A call's argument after the first is its value only for `fetch`, whose second argument is the default.
        def comma(scanner, frame, frames, state)
          return :stop if frames.size == 1

          frame.segment = []
          frame.ternary = 0
          frame.base = frame.fetch if frame.fetch
          frame.value, frame.name = frame.base unless state[:when].equal?(frame)
          scanner.pos += 1
          state[:operand] = false
          nil
        end

        # A ternary's `?` stands alone; `?a` is a character literal. What came before it in the element is its
        # condition, so the literals read there are none of the value's.
        def question(text, scanner, frame, literals, state)
          following = text.getbyte(scanner.pos + 1)
          if following == 63
            scanner.pos += 2
            return operator("??", state)
          end
          unless following.nil? || following == 32 || following == 9
            scanner.pos += 2
            state[:operand] = true
            return nil
          end

          frame.segment.each { |index| literals[index] = nil }
          frame.segment = []
          frame.ternary += 1
          scanner.pos += 1
          state[:operand] = false
          nil
        end

        def colon(text, scanner, frame, frames, state, namer)
          following = text.getbyte(scanner.pos + 1)
          if following.nil? || following == 32 || following == 9
            return :stop if frame.ternary.zero?

            frame.ternary -= 1
            frame.segment = []
            scanner.pos += 1
            state[:operand] = false
            return nil
          end
          return :stop if juxtaposed?(frames, state)

          if [ 34, 39 ].include?(following)
            scanner.pos += 1
            at = scanner.pos
            return :stop unless scanner.skip(following == 34 ? DOUBLE : SINGLE)

            content = [ at + 1, scanner.pos - 1 ]
          else
            matched = scanner.scan(OPERATOR) and return operator(matched, state)
            at = scanner.pos
            return :stop unless scanner.skip(SYMBOL)

            content = [ at + 1, scanner.pos ]
          end
          state[:operand] = state[:inert] = true unless key(text, scanner, frame, content, state, namer)
          state[:compare] = false
          nil
        end

        def other(text, scanner, frame, frames, literals, heredocs, state, namer)
          return :stop if scanner.match?(ERB_CLOSE)
          return :eol if state[:templates] && scanner.match?(%r{//})

          if !state[:operand] && scanner.skip(HEREDOC)
            heredocs << [ frame.name, scanner[1], scanner[3] ] if frame.value && frame.name && !state[:compare]
            state[:compare] = false
            state[:operand] = true
            return nil
          end
          return percent(text, scanner, frame, frames, literals, state) if !state[:operand] && scanner.match?(PERCENT)
          return regexp(text, scanner, state) if !state[:operand] && text.getbyte(scanner.pos) == 47

          if frame.kind != :top && scanner.skip(LABEL)
            name_element(frame, scanner[1], namer)
            state[:operand] = false
            scanner.skip(SPACE)
            return nil
          end
          word = scanner.scan(WORD)
          return word(word, text, frame, frames, state, scanner.pos - word.bytesize) if word

          if scanner.skip(COMPARISON)
            literals[state[:last]] = nil if state[:last] && state[:operand]
            state[:compare] = true
            state[:operand] = false
            return nil
          end
          matched = scanner.scan(OPERATOR) or return :stop
          operator(matched, state)
        end

        # `do`, and a statement keyword in a block or where the value starts, open a frame its `end` closes. A
        # word after `.` or `::` is a method's name.
        def word(word, text, frame, frames, state, at)
          if at.positive? && (text.getbyte(at - 1) == 46 || (at > 1 && text.byteslice(at - 2, 2) == "::"))
            state[:operand] = true
            state[:compare] = false
            state[:last] = nil
            return nil
          end
          if word == "do" && state[:operand]
            # A literal takes no block: the block is the call's the value is an argument of.
            return :stop if state[:inert] && frames.size == 1

            push(frames, frame, :do)
            state[:operand] = false
            return nil
          end
          if word == "end"
            return :stop unless %i[do statement].include?(frame.kind)

            frames.pop
            state[:operand] = true
            return nil
          end
          if word == "when" && frame.kind == :statement
            frame.value, frame.name = [ false, nil ]
            state[:when] = frame
            state[:operand] = false
            return nil
          end
          return condition_end(state) if word == "then" && state[:when].equal?(frame)
          if !state[:operand] && STATEMENT_KEYWORDS.include?(word) && (frame.kind != :top || !state[:labeled])
            push(frames, frame, :statement)
            return nil
          end
          return :stop if juxtaposed?(frames, state) && !OPERAND_KEYWORDS.include?(word)
          return operator(word, state) if OPERAND_KEYWORDS.include?(word)

          state[:operand] = true
          state[:inert] = false
          state[:compare] = false
          state[:last] = nil
          nil
        end

        # A `when`'s condition runs to its `then` or its line's end; what follows is a value again.
        def condition_end(state)
          frame = state.delete(:when)
          frame.value, frame.name = frame.base
          state[:operand] = false
          nil
        end

        def operator(matched, state)
          state[:operand] = matched == "->"
          state[:last] = nil
          nil
        end

        # A regexp the line does not close ends the value.
        def regexp(text, scanner, state)
          found = REGEXP_AT.match(text.byteslice(scanner.pos, TOKEN_SPAN)) or return :stop

          scanner.pos += found[0].bytesize
          token(state)
        end

        # A literal that is no string the value can be.
        def token(state)
          state[:operand] = state[:inert] = true
          state[:compare] = false
          state[:last] = nil
          nil
        end

        def percent(text, scanner, frame, frames, literals, state)
          return :stop if juxtaposed?(frames, state)

          kind = scanner.scan(PERCENT) && scanner[1]
          open = text.byteslice(scanner.pos)
          token = PERCENT_TOKEN.include?(kind)
          to, depth = percent_end(text, scanner.pos + 1, open, 1, token || state[:quoted] ? scanner.pos + TOKEN_SPAN : nil)
          if token
            return :stop unless to

            scanner.pos = to + 1
            return token(state)
          end
          return unclosed(text, scanner, frame, literals, state, [ open, depth, kind.casecmp?("w") ]) unless to

          record(frame, literals, [ scanner.pos + 1, to ], state)
          scanner.pos = to + 1
          state[:string] = true
          nil
        end

        # Where a percent literal `depth` levels deep closes, from `from` on and before `limit`; and the depth still
        # open when it does not.
        def percent_end(text, from, open, depth, limit = nil)
          close = PERCENT_CLOSE[open]
          text = text.byteslice(0, limit) if limit
          while (edge = text.index(PERCENT_SCAN[open], from))
            char = text.byteslice(edge)
            from = edge + (char == "\\" ? 2 : 1)
            next if char == "\\"

            depth += 1 if char == open && open != close
            depth -= 1 if char == close
            return [ edge, 0 ] if depth.zero?
          end
          [ nil, depth ]
        end
      end
    end
  end
end
