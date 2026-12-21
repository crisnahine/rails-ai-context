# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::PgNaming do
  describe ".extension_name" do
    it "qualifies an extension outside the current schema from Rails 8.0" do
      expect(described_class.extension_name("pg_trgm", "app", %w[app public], "8.0.5")).to eq("pg_trgm")
      expect(described_class.extension_name("hstore", "public", %w[app public], "8.0.5")).to eq("public.hstore")
      expect(described_class.extension_name("plpgsql", "pg_catalog", %w[public], "8.1.4")).to eq("pg_catalog.plpgsql")
    end

    it "takes a Rails 8.0 prerelease's rules" do
      expect(described_class.extension_name("hstore", "public", %w[app public], "8.0.0.rc1")).to eq("public.hstore")
      expect(described_class.extension_name("hstore", "public", %w[app public], "7.2.0.rc1")).to eq("hstore")
    end

    it "names every extension bare before Rails 8.0" do
      expect(described_class.extension_name("hstore", "public", %w[app public], "7.2.4")).to eq("hstore")
      expect(described_class.extension_name("plpgsql", "pg_catalog", %w[public], "7.0.10")).to eq("plpgsql")
    end

    it "names an extension the dump gives no schema bare" do
      expect(described_class.extension_name("hstore", nil, %w[public], "8.1.4")).to eq("hstore")
    end
  end

  # Each row is the name PostgreSQL 16 gave `CREATE TABLE <table> (<column> serial)` (pg_get_serial_sequence): 63 bytes at most, the
  # longer name cut first, and never in the middle of a character.
  describe ".serial_sequence_name" do
    [
    [ "заказы_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", "колонка_yyyyyyyyyyyyyyyyyyyy", "заказы_xxxxxxxxxxxxxxxx_колонка_yyyyyyyyyyyyyy_seq" ],
    [ "ттттттттттттттттттттттттттттттт", "ккккккккккккккккккккккккккккккк", "тттттттттттттт_кккккккккккккк_seq" ],
    [ "tttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttt", "id", "tttttttttttttttttttttttttttttttttttttttttttttttttttttttt_id_seq" ],
    [ "заказызаказызаказызаказызаказы", "ид", "заказызаказызаказызаказызак_ид_seq" ],
    [ "tttttttttttttttttttttttttttttt", "ééééééééééééééééééééééééééééééé", "ttttttttttttttttttttttttttttt_éééééééééééééé_seq" ],
    [ "ééééééééééééééééééééééééééééééé", "ccccccccccccccccccccccccccccccc", "éééééééééééééé_ccccccccccccccccccccccccccccc_seq" ],
    [ "日本語日本語日本語日本語日本語日本語", "列列列列列列列列列列", "日本語日本語日本語_列列列列列列列列列_seq" ],
    [ "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "üüüüüüüüüüüüüüüüüüüüüüüüüüüüüü", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaa_üüüüüüüüüüüüüü_seq" ],
    [ "😀😀😀😀😀😀😀😀😀😀", "😀😀😀😀😀😀😀😀😀😀😀😀", "😀😀😀😀😀😀😀_😀😀😀😀😀😀😀_seq" ],
    [ "tttttttttttttttttttttttttttttttttttttttttttttttttt", "cccccccccccccccccccccccccccccccccccccccccccccccccc", "ttttttttttttttttttttttttttttt_ccccccccccccccccccccccccccccc_seq" ],
    [ "ééééééééééééééééééééééééééééééa", "éééééééééééééééééééééééééééééb", "éééééééééééééé_éééééééééééééé_seq" ],
    [ "abééééééééééééééééééééééééééééé", "éééééééééééééééééééééééééééééé", "abééééééééééééé_éééééééééééééé_seq" ],
    [ "plain_table", "id", "plain_table_id_seq" ]
    ].each do |table, column, sequence|
      it "names the sequence of #{table.bytesize} bytes and #{column.bytesize} bytes #{sequence.bytesize} bytes long" do
        expect(described_class.serial_sequence_name(table, column, "seq")).to eq(sequence)
        expect(sequence.bytesize).to be <= 63
      end
    end
  end

  # A taken name makes PostgreSQL label the sequence seq1, which leaves an odd number of bytes to share; the column loses the extra one.
  describe ".serial_sequence_name with a numbered suffix" do
    [
    [ "tttttttttttttttttttttttttttttttttttttttt", "cccccccccccccccccccccccccccccccccccccccc", "ttttttttttttttttttttttttttttt_cccccccccccccccccccccccccccc_seq1" ],
    [ "ttttttttttttttttttttttttttttttttttttttttt", "ccccccccccccccccccccccccccccccccccccccccc", "ttttttttttttttttttttttttttttt_cccccccccccccccccccccccccccc_seq1" ],
    [ "éééééééééééééééééééé", "üüüüüüüüüüüüüüüüüüüü", "éééééééééééééé_üüüüüüüüüüüüüü_seq1" ]
    ].each do |table, column, sequence|
      it "names the sequence of #{table.bytesize} bytes and #{column.bytesize} bytes #{sequence}" do
        expect(described_class.serial_sequence_name(table, column, "seq1")).to eq(sequence)
      end
    end
  end

  describe ".enum_list" do
    let(:enums) { { "app.status" => %w[on], "public.mood" => %w[happy], "audit.level" => %w[low] } }

    it "lists the search path's types from Rails 7.1, bare in the current schema" do
      expect(described_class.enum_list(enums, %w[app public], "7.1.6"))
        .to eq([ { name: "public.mood", values: %w[happy] }, { name: "status", values: %w[on] } ])
    end

    it "lists every type by its bare name on Rails 7.0, keeping the first label set of a name Rails merges" do
      list = described_class.enum_list(enums.merge("public.status" => %w[x]), %w[app public], "7.0.10")

      expect(list.map { |e| e[:name] }).to eq(%w[level mood status])
      expect(list.last[:values]).to eq(%w[on])
    end

    it "keeps a bare name as it is" do
      expect(described_class.enum_list({ "mood" => %w[happy] }, %w[app public], "7.2.4").map { |e| e[:name] }).to eq(%w[mood])
    end
  end

  describe ".names" do
    let(:names) do
      described_class.names(%w[app public], relations: %w[app.users public.users public.posts audit.events], types: %w[app.mood public.mood public.level])
    end

    it "names a relation bare when the first search path schema holding its name is its own" do
      expect(names.relation("app.users")).to eq("users")
      expect(names.relation("public.posts")).to eq("posts")
    end

    it "keeps the qualified name of a relation the path hides or does not reach" do
      expect(names.relation("public.users")).to eq("public.users")
      expect(names.relation("audit.events")).to eq("audit.events")
      expect(names.relation("users")).to eq("users")
    end

    it "names a type the same way, from the types alone" do
      expect(names.type("app.mood")).to eq("mood")
      expect(names.type("public.mood")).to eq("public.mood")
      expect(names.type("public.level")).to eq("level")
    end
  end

  describe ".existing_path" do
    it "drops a schema the dump never creates, public assumed" do
      expect(described_class.existing_path(%w[deploy app public], %w[app])).to eq(%w[app public])
    end
  end

  describe "the schema.rb dumper's rules" do
    it "qualifies names in a schema.rb only from Rails 8.1" do
      expect(described_class.dump_qualifies_names?("8.1.4")).to be(true)
      expect(described_class.dump_qualifies_names?("8.0.5.1")).to be(false)
      expect(described_class.dump_qualifies_names?(nil)).to be(true)
    end

    it "places a bare name in its schema from Rails 8.1, or on a one-schema search path" do
      expect(described_class.dump_places_names?("8.1.4", %w[app public])).to be(true)
      expect(described_class.dump_places_names?("8.0.5.1", %w[public])).to be(true)
      expect(described_class.dump_places_names?("8.0.5.1", %w[app public])).to be(false)
    end

    it "writes create_schema from Rails 7.1" do
      expect(described_class.dump_lists_schemas?("7.1.6")).to be(true)
      expect(described_class.dump_lists_schemas?("7.0.10")).to be(false)
      expect(described_class.dump_lists_schemas?("7.1.0.rc1")).to be(true)
      expect(described_class.dump_lists_schemas?("7.1.0.beta1")).to be(false)
      expect(described_class.dump_qualifies_names?("8.1.0.beta1")).to be(true)
    end
  end

  describe ".missing_from_schema_rb" do
    it "says a Rails 8.1 schema.rb holding only the search path schemas leaves another schema out" do
      note = described_class.missing_from_schema_rb("audit.events", %w[app public], %w[app], "8.1.4", "db/schema.rb")

      expect(note).to include("If schema 'audit' exists, db/schema.rb leaves it out")
      expect(note).to include("`config.active_record.dump_schemas = :all`")
      # With schema_search_path set, structure.sql leaves it out as well (postgresql_database_tasks.rb:49-67).
      expect(note).not_to include("structure.sql")
    end

    it "says nothing before Rails 8.1, whose dumper writes every schema" do
      expect(described_class.missing_from_schema_rb("audit.events", %w[public], [], "8.0.5.1", "db/schema.rb")).to be_nil
      expect(described_class.missing_from_schema_rb("audit.events", %w[public], [], "7.0.10", "db/schema.rb")).to be_nil
    end

    it "says nothing for a schema the dump holds, or one on the search path" do
      expect(described_class.missing_from_schema_rb("app.events", %w[app public], %w[app], "8.1.4", "db/schema.rb")).to be_nil
      expect(described_class.missing_from_schema_rb("public.events", %w[app public], %w[app], "8.1.4", "db/schema.rb")).to be_nil
    end

    it "says nothing when the dump holds a schema off the search path, so dump_schemas is set" do
      expect(described_class.missing_from_schema_rb("audit.events", %w[app public], %w[app billing], "8.1.4", "db/schema.rb")).to be_nil
    end
  end

  describe ".enums_used" do
    let(:list) { [ { name: "mood", values: %w[happy sad] }, { name: "public.mood", values: %w[meh] } ] }

    it "pairs a bare column type with the first search path schema holding it" do
      expect(described_class.enums_used(list, %w[mood], %w[app public])).to eq([ list.first ])
      expect(described_class.enums_used(list, %w[public.mood], %w[app public])).to eq([ list.last ])
    end

    it "keys a bare list name by public when no search path is known" do
      expect(described_class.enums_used([ { name: "mood", values: %w[x] } ], %w[mood], nil)).to eq([ { name: "mood", values: %w[x] } ])
    end
  end
end
