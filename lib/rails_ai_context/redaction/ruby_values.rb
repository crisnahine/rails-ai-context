# frozen_string_literal: true

require "set"

module RailsAiContext
  module Redaction
    # The values Ruby source writes under a name, read from Prism's tree, where the line reader only guesses at a
    # quote or a bracket another line opened. The heads are the ones the line reader reads: a variable, constant,
    # attribute or index write (`||=` and the other op-writes too, and the reflective ones, `const_set` and a `send`
    # of a setter), a hash pair or keyword argument, a parameter's default, a `fetch` default, a setter's value, a
    # `default:`, what the block of a call given the name alone returns, and what `ENV[name]` falls back to. A
    # value's literals are the ones it can be, as ValueExpression reads them: a ternary's branches but not its
    # condition, both sides of `||`, a bracket's elements, a call's receiver and block and an operator's operands but
    # not other arguments, a heredoc's body.
    #
    # Offsets are byte offsets into the parsed text.
    module RubyValues
      # `singles` are literal contents on one line, `across` ones that run over lines (a heredoc's body among them),
      # `joined` says adjacent literals continue over a line break. `shaped` says the name came from a parent, so the literals are judged by their shape alone. `named` says the name alone can make a value
      # across lines a secret, as it does for a write and not for a method's body.
      Value = Struct.new(:singles, :across, :joined, :named, :shaped)

      COMPARISONS = %i[== != === =~ !~ <=> < <= > >=].freeze
      OPERATORS = %i[+ - * / % ** << >> & | ^ ! ~ -@ +@].freeze
      SETTERS = %i[fetch store stub_const update_column update_attribute write_attribute set put append setenv].freeze
      # Calls whose block makes the value under the name they are given: a Rails class attribute's default among them.
      LETS = %i[let let! subject subject! define_method define_singleton_method mattr_reader mattr_writer mattr_accessor
                cattr_reader cattr_writer cattr_accessor config_accessor].freeze
      ACCESSORS = %i[mattr_reader mattr_writer mattr_accessor cattr_reader cattr_writer cattr_accessor config_accessor].freeze
      REFLECTIVE_SETS = %i[const_set instance_variable_set class_variable_set].freeze
      SENDS = %i[send public_send __send__].freeze
      WRITES = %i[
        local_variable_write_node local_variable_operator_write_node local_variable_or_write_node local_variable_and_write_node
        instance_variable_write_node instance_variable_operator_write_node instance_variable_or_write_node instance_variable_and_write_node
        class_variable_write_node class_variable_operator_write_node class_variable_or_write_node class_variable_and_write_node
        global_variable_write_node global_variable_operator_write_node global_variable_or_write_node global_variable_and_write_node
        constant_write_node constant_operator_write_node constant_or_write_node constant_and_write_node
        optional_parameter_node optional_keyword_parameter_node
      ].freeze
      PATH_WRITES = %i[constant_path_write_node constant_path_operator_write_node constant_path_or_write_node constant_path_and_write_node].freeze
      CALL_WRITES = %i[call_operator_write_node call_or_write_node call_and_write_node].freeze
      INDEX_WRITES = %i[index_operator_write_node index_or_write_node index_and_write_node].freeze
      HEADS = Set.new(WRITES + PATH_WRITES + CALL_WRITES + INDEX_WRITES + %i[assoc_node multi_write_node call_node or_node and_node if_node unless_node def_node]).freeze
      LITERAL_BODIES = %i[string_node interpolated_string_node x_string_node interpolated_x_string_node integer_node array_node
                          or_node if_node unless_node parentheses_node case_node case_match_node].freeze
      # Calls that return a copy of the literal they are called on.
      COPIES = %i[freeze dup strip chomp b].freeze
      # A value written inside another value is read under both names, up to this many levels, so a chain of them
      # costs its length.
      MAX_NESTED = 4

      class << self
        # Each head in the tree whose name `namer` reads as a key, as the name and the Value it writes; a method's
        # body is the value of a method named for a secret. Only nodes whose source holds one of `hints`, the sorted
        # offsets of the names and heredoc openers, are walked: a head holds its name, and a node holds the nodes
        # inside it but for a heredoc's body, which its opener stands for.
        def each(root, text, hints, namer, parent)
          stack = [ root ]
          while (node = stack.pop)
            if HEADS.include?(node.type)
              heads(node, namer) do |name, values|
                # Under a name secrets go by, each value of a hash whose key `parent` passes is one, judged alone by
                # its literals.
                groups = [ values ]
                split = parent.call(name, nil)
                first = true
                while (group = groups.pop)
                  value = collect(group, text, namer) { |child, inner| groups << [ inner ] if split && parent.call(name, child) }
                  value.named = first && node.type != :def_node
                  value.shaped = !first
                  first = false
                  yield name, value
                end
              end
            end
            node.compact_child_nodes.each { |child| stack << child if holds?(child, hints) }
          end
        end

        private

        def holds?(node, hints)
          location = node.location
          at = hints.bsearch_index { |hint| hint >= location.start_offset }
          at && hints[at] < location.end_offset
        end

        # The heads a node is, each as [name, value nodes].
        def heads(node, namer)
          case node.type
          when *WRITES then head(namer, node.name.to_s.delete_prefix("@").delete_prefix("@").delete_prefix("$"), [ node.value ]) { |*h| yield(*h) }
          when *PATH_WRITES then head(namer, node.target.slice[/\w+\z/], [ node.value ]) { |*h| yield(*h) }
          when *CALL_WRITES then head(namer, node.read_name.to_s, [ node.value ]) { |*h| yield(*h) }
          when *INDEX_WRITES then head(namer, key(node.arguments&.arguments&.first), [ node.value ]) { |*h| yield(*h) }
          when :assoc_node then head(namer, key(node.key), [ node.value ]) { |*h| yield(*h) }
          when :multi_write_node then targets(node, namer) { |*h| yield(*h) }
          when :call_node then call_heads(node, namer) { |*h| yield(*h) }
          when :or_node, :and_node then head(namer, env_key(node.left), [ node.right ]) { |*h| yield(*h) }
          when :def_node then head(namer, node.name.to_s, [ node.body ]) { |*h| yield(*h) } if returns_literal?(node)
          when :if_node, :unless_node
            head(namer, env_key(node.predicate), node.compact_child_nodes.reject { |child| child.equal?(node.predicate) }) { |*h| yield(*h) }
          end
        end

        # A method that only returns a value, a literal or a choice among literals, past a `return` and a copy of it
        # (`"...".freeze`, `<<~K.strip`): one that computes is code.
        def returns_literal?(node)
          body = node.body
          return false unless !node.name.match?(/[?!=]\z/) && body.is_a?(Prism::StatementsNode) && body.body.size == 1

          only = body.body.first
          loop do
            if only.type == :return_node && only.arguments&.arguments&.size == 1
              only = only.arguments.arguments.first
            elsif only.type == :call_node && COPIES.include?(only.name) && only.receiver && only.arguments.nil? && only.block.nil?
              only = only.receiver
            else
              break
            end
          end
          LITERAL_BODIES.include?(only.type)
        end

        def head(namer, raw, values)
          name = raw && namer.call(raw)
          yield name, values.compact if name
        end

        def call_heads(node, namer, &found)
          args = node.arguments&.arguments || []
          name = node.name
          if name.match?(/\A[A-Za-z_]\w*=\z/) && args.size == 1
            head(namer, name.to_s.chomp("="), args, &found)
          elsif name == :[]= && args.size >= 2
            head(namer, key(args.first), [ args.last ], &found)
          elsif REFLECTIVE_SETS.include?(name) && args.size == 2
            head(namer, key(args.first)&.delete_prefix("@")&.delete_prefix("@"), [ args.last ], &found)
          elsif SENDS.include?(name) && args.size == 2 && key(args.first)&.match?(/\A[A-Za-z_]\w*=\z/)
            head(namer, key(args.first).chomp("="), [ args.last ], &found)
          end
          # The block of a call that makes the value is read whole, so a value an earlier statement builds is one too.
          whole = name == :fetch || LETS.include?(name)
          # A `credentials` lookup's key is no name: its default and its block are the credential's.
          if %i[fetch dig].include?(name) && !args.empty? && node.receiver.is_a?(Prism::CallNode) && node.receiver.name == :credentials
            head(namer, "credentials", args.drop(1) + [ block_value(node, whole) ], &found)
          elsif SETTERS.include?(name) && (args.size >= 2 || (args.size == 1 && block_value(node, whole)))
            head(namer, key(args.first), args.drop(1) + [ block_value(node, whole) ], &found)
          end
          # `let(:token) { ... }`, but not `describe "token" do` or `factory :token do`: a name given bare to a call
          # without parentheses is a label, but for the calls that define a value under it.
          if args.size == 1 && block_value(node, whole) && (node.opening_loc || (args.first.type == :symbol_node && LETS.include?(name)))
            head(namer, key(args.first), [ block_value(node, whole) ], &found)
          elsif ACCESSORS.include?(name) && block_value(node, whole)
            args.each { |arg| head(namer, key(arg), [ block_value(node, whole) ], &found) if arg.type == :symbol_node }
          end
          defaults = args.last if args.size > 1 && args.first.type == :symbol_node && args.last.type == :keyword_hash_node
          default = defaults&.elements&.find { |pair| pair.type == :assoc_node && key(pair.key) == "default" }
          head(namer, key(args.first), [ default.value ], &found) if default
        end

        # `a, token = x, y` pairs each name with its element when the right side lists one per name. A name after a
        # splat, the splat's own and one in a nested target, `(a, token), b = ...`, take the whole value.
        def targets(node, namer, &found)
          value = node.value
          paired = value.type == :array_node && value.opening_loc.nil? && node.rest.nil? && node.rights.empty? &&
                   value.elements.size == node.lefts.size && value.elements.none? { |element| element.type == :splat_node }
          node.lefts.each_with_index do |target, i|
            target_names(target).each { |raw| head(namer, raw, [ paired ? value.elements[i] : value ], &found) }
          end
          [ node.rest, *node.rights ].compact.flat_map { |target| target_names(target) }.each { |raw| head(namer, raw, [ value ], &found) }
        end

        def target_names(target)
          case target.type
          when :multi_target_node then [ target.rest, *target.lefts, *target.rights ].compact.flat_map { |inner| target_names(inner) }
          when :splat_node then target.expression ? target_names(target.expression) : []
          else [ target_name(target) ].compact
          end
        end

        def target_name(target)
          case target.type
          when :local_variable_target_node, :instance_variable_target_node, :class_variable_target_node,
               :global_variable_target_node, :constant_target_node
            target.name.to_s.delete_prefix("@").delete_prefix("@").delete_prefix("$")
          when :constant_path_target_node then target.slice[/\w+\z/]
          when :call_target_node then target.name.to_s.chomp("=")
          when :index_target_node then key(target.arguments&.arguments&.first)
          end
        end

        # What a block returns: its last statement, or its whole body.
        def block_value(node, whole)
          body = node.block.body if node.block.is_a?(Prism::BlockNode)
          body.is_a?(Prism::StatementsNode) && !whole ? body.body.last : body
        end

        # The name a string or symbol key spells.
        def key(node)
          node.unescaped.to_s if node && %i[symbol_node string_node].include?(node.type)
        end

        # The key `ENV[key]` reads.
        def env_key(node)
          return unless node.is_a?(Prism::CallNode) && node.name == :[] && node.arguments&.arguments&.size == 1

          receiver = node.receiver
          env = %i[constant_read_node constant_path_node].include?(receiver&.type) && receiver.slice.delete_prefix("::") == "ENV"
          key(node.arguments.arguments.first) if env
        end

        # The literals the value nodes can be, down to MAX_NESTED heads inside them. A hash among them holds none: each
        # of its values is yielded with its key.
        def collect(values, text, namer)
          value = Value.new([], [], false, true)
          stack = values.map { |node| [ node, 0 ] }
          while (entry = stack.pop)
            node, nested = entry
            inner = []
            heads(node, namer) { |_name, nodes| inner.concat(nodes) }
            unless inner.empty?
              stack.concat(inner.map { |child| [ child, nested + 1 ] }) if nested < MAX_NESTED
              next
            end
            if %i[hash_node keyword_hash_node].include?(node.type)
              node.elements.each { |element| yield key(element.key), element.value if element.type == :assoc_node && element.value }
              next
            end
            literal(node, text, value) { |child| stack << [ child, nested ] }
          end
          value
        end

        # Records a literal node in `value`, or yields the nodes of an expression the value can be.
        def literal(node, text, value, &more)
          case node.type
          when :string_node, :x_string_node then string(node, text, value)
          when :interpolated_string_node, :interpolated_x_string_node then interpolated(node, text, value, &more)
          when :integer_node
            value.singles << [ node.location.start_offset, node.location.end_offset ] if node.slice.delete("_").match?(/\A\d{16,}\z/)
          when :call_node then call_value(node, &more)
          when :if_node, :unless_node then node.compact_child_nodes.each { |child| more.call(child) unless child.equal?(node.predicate) }
          when :case_node, :case_match_node then node.compact_child_nodes.each { |child| more.call(child) unless child.equal?(node.predicate) }
          when :when_node, :in_node, :else_node, :ensure_node then more.call(node.statements) if node.statements
          when :begin_node then node.compact_child_nodes.each { |child| more.call(child) unless child.type == :ensure_node }
          when :rescue_node then node.compact_child_nodes.each { |child| more.call(child) if %i[statements_node rescue_node].include?(child.type) }
          when :array_node then words(node, text, value, &more)
          when :or_node, :and_node, :statements_node, :parentheses_node, :rescue_modifier_node, :splat_node,
               :block_node, :lambda_node, :return_node, :next_node, :break_node, :arguments_node, :embedded_statements_node,
               :multi_write_node, *WRITES, *PATH_WRITES, *CALL_WRITES, *INDEX_WRITES
            node.compact_child_nodes.each { |child| more.call(child) unless %i[block_parameters_node parameters_node].include?(child.type) || write_target?(node, child) }
          end
        end

        # A write's own target is no value: `x.token ||= y` reads `x`.
        def write_target?(node, child)
          (CALL_WRITES.include?(node.type) && child.equal?(node.receiver)) ||
            (INDEX_WRITES.include?(node.type) && (child.equal?(node.receiver) || child.equal?(node.arguments))) ||
            (PATH_WRITES.include?(node.type) && child.equal?(node.target)) ||
            (node.type == :multi_write_node && !child.equal?(node.value))
        end

        # An operator's operands are the value, a comparison's are not; a method's or an index's receiver and block
        # are, its arguments only for `fetch`, whose second is the default.
        def call_value(node, &more)
          return if COMPARISONS.include?(node.name)

          args = node.arguments&.arguments || []
          more.call(node.receiver) if node.receiver
          if OPERATORS.include?(node.name)
            args.each(&more)
          elsif node.name == :fetch
            args.drop(1).each(&more)
          end
          more.call(node.block) if node.block.is_a?(Prism::BlockNode)
        end

        # A `%w` list is a literal per line, its words and the spaces between them, as the line reader reads it: a list
        # across lines is judged by its words, not by its name alone.
        def words(node, text, value, &more)
          opening = node.opening_loc&.slice.to_s
          # A list of hashes is records, each read by its own keys.
          return node.elements.each { |element| more.call(element) unless element.type == :hash_node } unless opening.match?(/\A%[wW]/) && node.closing_loc

          from = node.opening_loc.end_offset
          text.byteslice(from...node.closing_loc.start_offset).split("\n", -1).each do |line|
            start = from + line[/\A\s*/].bytesize
            finish = from + line.bytesize - line[/\s*\z/].bytesize
            value.singles << [ start, finish ] if finish > start
            from += line.bytesize + 1
          end
        end

        def string(node, text, value)
          opening = node.opening_loc&.slice.to_s
          if opening.start_with?("<<")
            from = node.content_loc.start_offset
            to = node.closing_loc ? node.closing_loc.start_offset : node.content_loc.end_offset
            value.across << [ from, to ] if to > from
          else
            span = [ node.content_loc.start_offset, node.content_loc.end_offset ]
            (text.byteslice(span[0]...span[1]).include?("\n") ? value.across : value.singles) << span
          end
        end

        # A heredoc's body is the value whole, and a string's contents one literal, judged with its interpolations as
        # the line reader judges it. Adjacent strings are each a literal.
        def interpolated(node, text, value, &more)
          opening = node.opening_loc&.slice.to_s
          if opening.start_with?("<<")
            to = node.closing_loc&.start_offset
            from = node.parts.first&.location&.start_offset
            value.across << [ from, to ] if from && to && to > from
            return
          end
          if opening.empty?
            value.joined ||= text.byteslice(node.location.start_offset...node.location.end_offset).include?("\n")
            return node.parts.each(&more)
          end

          span = [ node.opening_loc.end_offset, node.closing_loc ? node.closing_loc.start_offset : node.location.end_offset ]
          (text.byteslice(span[0]...span[1]).include?("\n") ? value.across : value.singles) << span
        end
      end
    end
  end
end
