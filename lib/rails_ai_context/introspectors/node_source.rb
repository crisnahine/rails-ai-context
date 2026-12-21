# frozen_string_literal: true

require "prism"

module RailsAiContext
  module Introspectors
    # A node's source with its heredoc bodies: Prism's `slice` stops at the node's end, so
    # `where(<<~SQL, id)` sliced alone loses its SQL.
    module NodeSource
      HEREDOC_TYPES = [
        Prism::StringNode, Prism::InterpolatedStringNode,
        Prism::XStringNode, Prism::InterpolatedXStringNode
      ].freeze

      module_function

      # @param node [Prism::Node]
      # @param source [String, nil] text with the same byte offsets as the parsed source, sliced in its
      #   place: RubySource.without_comments_bytes, never the character-preserving without_comments
      # @return [String] the node's slice, followed by the body of every
      #   heredoc it opens whose body lies past its end
      def text(node, source = nil)
        trailing = heredocs(node).select { |doc| body_end(doc).end_offset > node.location.end_offset }
        return slice(node.location, source) if trailing.empty?

        first = trailing.min_by { |doc| body_start(doc).start_offset }
        last = trailing.max_by { |doc| body_end(doc).end_offset }
        "#{slice(node.location, source)}\n#{slice(body_start(first).join(body_end(last)), source)}"
      end

      def slice(location, source)
        source ? source.byteslice(location.start_offset, location.length) : location.slice
      end

      # A plain literal's value, which redaction judges under the name it is assigned to; any other
      # node is its text, never a policy value, so under a secret's name it is filtered.
      def literal_value(node)
        case node
        when Prism::StringNode then node.unescaped
        when Prism::SymbolNode then node.unescaped.to_sym
        when Prism::TrueNode then true
        when Prism::FalseNode then false
        when Prism::NilNode then nil
        else text(node)
        end
      end

      def heredocs(node)
        found = []
        pending = [ node ]
        while (current = pending.pop)
          found << current if HEREDOC_TYPES.include?(current.class) && current.heredoc?
          pending.concat(current.compact_child_nodes)
        end
        found
      end

      # Where the heredoc's body begins; an empty body begins at its terminator.
      def body_start(doc)
        if doc.respond_to?(:content_loc) then doc.content_loc
        elsif doc.parts.any? then doc.parts.first.location
        else body_end(doc)
        end
      end

      # The terminator; an unterminated heredoc has none from prism 2 on, and ends with its body.
      def body_end(doc)
        doc.closing_loc || (doc.content_loc if doc.respond_to?(:content_loc)) || doc.parts.last&.location || doc.location
      end
    end
  end
end
