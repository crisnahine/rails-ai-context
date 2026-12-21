# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    # What a class inherits from, followed through the app's own sources.
    #
    # A file says which class it declares and which one it names as its
    # superclass, and nothing more: the question "is this an
    # ActiveInteraction", or "is this a validator", is a question about the
    # chain, and the chain is spread across files. One level of string compare
    # answers it for a class that subclasses the framework directly and calls
    # every app's own base class a stranger - which is the ordinary shape, and
    # the one that produced the wrong answers this module exists to end.
    #
    # The parent's source is the caller's to find, so it arrives as `lookup` -
    # a callable from a constant name to that class's source, and nil to stop
    # at the one file. `lookup_for` builds the one this gem uses.
    module SuperclassChain
      # One link: the class, the superclass it names, and the source declaring it.
      Link = Data.define(:name, :superclass, :source)

      # A validator is wired with `validates_with` or an option, never `include`, so a mixin
      # catalogue must not count one.
      VALIDATOR_BASES = %w[ActiveModel::Validator ActiveModel::EachValidator].freeze

      # Hops, not names: a chain longer than this is a cycle, or a hierarchy
      # no reader is following either.
      MAX_DEPTH = 8

      # Application*, Base* or *Base[Worker|Job|Service]; Base mid-name is a word (TimeBasedJob), and so
      # is Base up front (BasketSyncJob).
      ABSTRACT_BASE_NAME = /\A(?:Application\w*|Base(?:[A-Z\d_]\w*)?|\w+Base(?:Worker|Job|Service)?)\z/

      # Rails' shape for a layer's base: Application and one word (ApplicationJob, ApplicationService).
      # ApplicationSubmittedJob is the work, not the base of it.
      APPLICATION_BASE_NAME = /\AApplication(?:[A-Z][a-z\d]*)?\z/

      module_function

      # The classes from this one up to the first of `bases`, nearest first,
      # or empty when the chain never reaches one.
      #
      # @param source [String] the file's source
      # @param bases [Array<String>] the superclass names the walk is looking for
      # @param lookup [#call, nil] constant name -> that class's source
      # @param only [String, nil] answer for this class name alone, ignoring the file's other
      #   declarations (a concern that nests a validator class declares both)
      # @param path_name [String, nil] the constant the source's path spells, so its Class.new class counts
      # @return [Array<Link>]
      def to(source, bases:, lookup: nil, seen: [], only: nil, path_name: only)
        return [] if source.nil? || seen.size >= MAX_DEPTH

        declarations = DeclaredConstant.declarations(source, path_name: path_name)
        declarations = [ DeclaredConstant.declaration_named(declarations, only) ].compact if only
        return [] if declarations.empty?

        declaration = declarations.find { |d| bases.include?(d.superclass) }
        return [ Link.new(name: declaration.name, superclass: declaration.superclass, source: source) ] if declaration

        declarations.each do |candidate|
          parent = candidate.superclass
          next if parent.nil? || lookup.nil?

          # The parent as Ruby resolves it: `module Shop; class Checkout < BaseService` tries Shop::BaseService first.
          resolved, parent_source = resolve_in_scope(candidate.name, parent, nesting: candidate.nesting) do |name|
            (text = lookup.call(name)) && [ name, text ]
          end
          next if resolved.nil? || seen.include?(resolved)

          rest = to(parent_source, bases: bases, lookup: lookup, seen: seen + [ resolved ], path_name: resolved)
          return [ Link.new(name: candidate.name, superclass: parent, source: source) ] + rest if rest.any?
        end

        []
      end

      # The validator base the class `name` reaches, or nil for anything else. A concern that
      # nests its own validator class declares both.
      #
      # The name arrives in whatever spelling the caller has, and a file name
      # is not the constant a class declares.
      def validator_base(source, name:, lookup: nil)
        constant = name.to_s.split("::").last.to_s.camelize
        to(source, bases: VALIDATOR_BASES, lookup: lookup, only: constant).last&.superclass
      end

      # Needs both the name and a subclass: an unsubclassed Base is called directly, and a
      # subclassed service is still a service. Rails' Application<Layer> bases count either way.
      def abstract_base?(name, inherited:)
        segment = name.to_s.split("::").last.to_s
        return false unless ABSTRACT_BASE_NAME.match?(segment)

        inherited || APPLICATION_BASE_NAME.match?(segment)
      end

      # The name half alone, for a caller with no inheritance to check (a directory glob).
      def abstract_base_name?(name)
        ABSTRACT_BASE_NAME.match?(name.to_s.split("::").last.to_s)
      end

      # Rails' own base for one layer, plain or an engine's namespaced copy.
      def conventional_base?(name, base)
        name = name.to_s
        name == base || name.end_with?("::#{base}")
      end

      # A superclass resolves through Module.nesting: `module Shop; class W < BaseWorker` tries Shop::BaseWorker first.
      # A nil `nesting` is read off the declared name, which is right for the nested form only. Answers what the block does.
      # `ancestors_of` is DeclaredConstant.lookup's, for a qualified name whose later segment sits in a superclass.
      def resolve_in_scope(declared, parent, nesting: nil, ancestors_of: nil)
        return nil if parent.to_s.delete_prefix("::").empty?

        # `class CostQuery::Export < Export` names the top-level Export: the class itself is nobody's parent.
        DeclaredConstant.reach(parent, nesting: nesting || nesting_of(declared), ancestors_of: ancestors_of,
                                       exists: ->(candidate) { candidate != declared.to_s && yield(candidate) })
      end

      # The superclasses of the class `name` declares in `source`, nearest first, each named as Ruby resolves it;
      # `source_of` maps a constant to its file's source, nil outside the app. The chain ends at a class outside the
      # app or one seen already, unless `onward` names the app class a gem's class inherits from.
      def superclasses(name, source, source_of, depth: MAX_DEPTH, onward: nil)
        found = []
        first = name
        text = source
        while text
          declaration = DeclaredConstant.parent_declaration(text, name)
          break unless declaration&.superclass

          base, text = resolve_in_scope(declaration.name, declaration.superclass, nesting: declaration.nesting,
                                                                                  ancestors_of: ancestors_of(source_of, depth: depth - 1)) do |candidate|
            (written = source_of.call(candidate)) && [ candidate, written ]
          end
          base = onward&.call(declaration.superclass.delete_prefix("::")) unless base
          text = source_of.call(base) if base && !text
          break unless base && base != first && !found.include?(base)

          found << base
          name = base
        end
        found
      end

      # DeclaredConstant.lookup's `ancestors_of` over the app's sources: a constant to its superclasses.
      def ancestors_of(source_of, depth: MAX_DEPTH)
        return nil unless depth.positive?

        ->(name) { (text = source_of.call(name)) ? superclasses(name, text, source_of, depth: depth) : [] }
      end

      # The nesting the nested form gives a class: every enclosing name, innermost first.
      def nesting_of(declared)
        scope = declared.to_s.split("::")[0..-2]
        scope.size.downto(1).map { |i| scope.first(i).join("::") }
      end

      # A callable from a constant name to the source of the file declaring
      # it, probed against the app's autoload roots rather than a walk over
      # the tree: Zeitwerk resolves a constant to one path under one root, and
      # `underscore` is the half of the inflection that is right with or
      # without the app's own acronyms. A base class at a path its name does
      # not underscore to is not found, which is the same thing Zeitwerk would
      # say about it.
      #
      # The roots are resolved on the first question and each answer is kept,
      # so a tree of four hundred services sharing one base class reads that
      # base once.
      #
      # @return [Proc]
      def lookup_for(root)
        roots = nil
        sources = {}
        lambda do |name|
          roots ||= PathResolver.autoload_roots(root)
          sources.fetch(name) do
            path = PathResolver.file_for_constant(root, name, roots: roots)
            sources[name] = path && SafeFile.read(path)
          end
        end
      end
    end
  end
end
