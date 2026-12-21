# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::PerformanceIntrospector do
  let(:introspector) { described_class.new(Rails.application) }

  describe "#call" do
    subject(:result) { introspector.call }

    it "does not return an error" do
      expect(result).not_to have_key(:error)
    end

    it "returns n_plus_one_risks as array" do
      expect(result[:n_plus_one_risks]).to be_an(Array)
    end

    it "returns missing_counter_cache as array" do
      expect(result[:missing_counter_cache]).to be_an(Array)
    end

    it "returns missing_fk_indexes as array" do
      expect(result[:missing_fk_indexes]).to be_an(Array)
    end

    context "missing foreign key indexes" do
      # section stands in for the booted models section of the run.
      def missing_for(schema_source, models = {}, section: nil)
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), schema_source)
          FileUtils.mkdir_p(File.join(dir, "app", "models"))
          models.each do |file, source|
            path = File.join(dir, "app", "models", file)
            FileUtils.mkdir_p(File.dirname(path))
            File.write(path, source)
          end
          introspector = described_class.new(RailsAiContext::StaticApp.new(dir))
          introspector.context = { models: section } if section
          introspector.call[:missing_fk_indexes]
        end
      end

      it "reports an unindexed foreign key column" do
        missing = missing_for(<<~RUBY)
          create_table "posts" do |t|
            t.integer "author_id"
          end

          add_foreign_key "posts", "authors"
        RUBY

        expect(missing).to contain_exactly(a_hash_including(table: "posts", column: "author_id"))
      end

      it "stays quiet when an index covers the column" do
        missing = missing_for(<<~RUBY)
          create_table "posts" do |t|
            t.integer "author_id"
            t.index [ "author_id" ]
          end

          add_foreign_key "posts", "authors"
        RUBY

        expect(missing).to be_empty
      end

      # A query on author_id alone cannot use an index that leads with
      # blog_id; rails_validate already said so and this check did not.
      it "reports a foreign key that only trails another column in an index" do
        missing = missing_for(<<~RUBY)
          create_table "posts" do |t|
            t.integer "blog_id"
            t.integer "author_id"
            t.index [ "blog_id", "author_id" ]
          end

          add_foreign_key "posts", "authors"
        RUBY

        expect(missing).to contain_exactly(a_hash_including(table: "posts", column: "author_id"))
      end

      it "stays quiet for a foreign key that leads a composite index" do
        missing = missing_for(<<~RUBY)
          create_table "posts" do |t|
            t.integer "author_id"
            t.integer "blog_id"
            t.index [ "author_id", "blog_id" ]
            t.index [ "blog_id" ]
          end

          add_foreign_key "posts", "authors"
          add_foreign_key "posts", "blogs"
        RUBY

        expect(missing).to be_empty
      end

      # type and id are looked up together, so they must lead the index
      # together; behind tenant_id the pair cannot be reached.
      it "reports a polymorphic pair that does not lead its index" do
        missing = missing_for(<<~RUBY, { "comment.rb" => "class Comment < ApplicationRecord\n  belongs_to :commentable, polymorphic: true\nend\n" })
          create_table "comments" do |t|
            t.integer "tenant_id"
            t.string "commentable_type"
            t.integer "commentable_id"
            t.index [ "tenant_id", "commentable_type", "commentable_id" ]
            t.index [ "tenant_id" ]
          end
        RUBY

        expect(missing).to contain_exactly(a_hash_including(table: "comments", polymorphic: true))
      end

      it "stays quiet for a polymorphic pair that leads its index" do
        missing = missing_for(<<~RUBY, { "comment.rb" => "class Comment < ApplicationRecord\n  belongs_to :commentable, polymorphic: true\nend\n" })
          create_table "comments" do |t|
            t.string "commentable_type"
            t.integer "commentable_id"
            t.index [ "commentable_type", "commentable_id" ]
          end
        RUBY

        expect(missing).to be_empty
      end

      let(:accounts_tags_models) do
        { "tag.rb" => "class Tag < ApplicationRecord\n  has_and_belongs_to_many :accounts\nend\n",
          "account.rb" => "class Account < ApplicationRecord\n  has_and_belongs_to_many :tags\nend\n" }
      end

      # An accounts_tags table with primary_key: ["tag_id", "account_id"]; the
      # key's index serves tag_id, and the check suggested adding one.
      it "counts a composite primary key's leading column as indexed" do
        missing = missing_for(<<~RUBY, accounts_tags_models)
          create_table "accounts", force: :cascade do |t|
          end
          create_table "tags", force: :cascade do |t|
            t.string "name"
          end
          create_table "accounts_tags", primary_key: ["tag_id", "account_id"], force: :cascade do |t|
            t.bigint "account_id", null: false
            t.bigint "tag_id", null: false
            t.index ["account_id", "tag_id"], name: "index_accounts_tags_on_account_id_and_tag_id"
          end
        RUBY

        expect(missing).to be_empty
      end

      it "still reports a key column that only trails in the primary key" do
        missing = missing_for(<<~RUBY, accounts_tags_models)
          create_table "accounts", force: :cascade do |t|
          end
          create_table "tags", force: :cascade do |t|
            t.string "name"
          end
          create_table "accounts_tags", primary_key: ["tag_id", "account_id"], force: :cascade do |t|
            t.bigint "account_id", null: false
            t.bigint "tag_id", null: false
          end
        RUBY

        expect(missing).to contain_exactly(a_hash_including(table: "accounts_tags", column: "account_id"))
      end

      it "does not mistake a wider column name for an index on it" do
        missing = missing_for(<<~RUBY)
          create_table "posts" do |t|
            t.integer "id_verified"
            t.integer "author_id"
            t.index [ "id_verified" ]
          end

          add_foreign_key "posts", "authors"
        RUBY

        expect(missing).to contain_exactly(a_hash_including(column: "author_id"))
      end

      it "skips reference and belongs_to columns, which Rails indexes itself" do
        missing = missing_for(<<~RUBY)
          create_table "posts" do |t|
            t.references "author"
            t.belongs_to "editor"
          end

          add_foreign_key "posts", "authors"
          add_foreign_key "posts", "users", column: "editor_id"
        RUBY

        expect(missing).to be_empty
      end

      # A string `stripe_customer_id` and an integer `partner_app_id` are ids
      # of other systems: no foreign key or association names them.
      it "leaves an external id alone when nothing declares it" do
        missing = missing_for(<<~RUBY)
          create_table "users", id: :uuid do |t|
            t.string "stripe_customer_id"
            t.integer "partner_app_id"
          end
        RUBY

        expect(missing).to be_empty
      end

      it "still reports one a foreign key declares" do
        missing = missing_for(<<~RUBY)
          create_table "users", id: :uuid do |t|
            t.string "stripe_customer_id"
          end

          create_table "orders", id: :uuid do |t|
            t.string "owner_id"
          end

          add_foreign_key "orders", "users", column: "owner_id"
        RUBY

        expect(missing).to contain_exactly(a_hash_including(table: "orders", column: "owner_id"))
      end

      # A private API app keeps bigint keys, so every integer external id -
      # imported_orders.order_id, ledger_accounts.company_id - matched "a key of
      # this type exists" and 115 of them were reported.
      it "leaves an _id column alone when no association or foreign key uses it" do
        missing = missing_for(<<~RUBY)
          create_table "sync_batches", id: false do |t|
            t.string "bid", primary_key: true
          end

          create_table "imported_orders" do |t|
            t.bigint "order_id"
            t.string "stripe_customer_id"
          end
        RUBY

        expect(missing).to be_empty
      end

      it "reports the column a has_many names from the other side" do
        models = {
          "user.rb" => "class User < ApplicationRecord\n  has_many :posts\n  has_one :profile, foreign_key: \"owner_id\"\nend\n",
          "post.rb" => "class Post < ApplicationRecord\nend\n",
          "profile.rb" => "class Profile < ApplicationRecord\nend\n"
        }
        missing = missing_for(<<~RUBY, models)
          create_table "users" do |t|
          end

          create_table "posts" do |t|
            t.bigint "user_id"
            t.bigint "external_id"
          end

          create_table "profiles" do |t|
            t.bigint "owner_id"
          end
        RUBY

        expect(missing.map { |m| [ m[:table], m[:column] ] })
          .to contain_exactly([ "posts", "user_id" ], [ "profiles", "owner_id" ])
      end

      # Rails singularizes only a collection's name: has_one :shop_settings is ShopSettings.
      it "reports the column a has_one with a plural name reads on its model's table" do
        models = {
          "shop.rb" => "class Shop < ApplicationRecord\n  has_one :shop_settings\nend\n",
          "shop_settings.rb" => "class ShopSettings < ApplicationRecord\n  self.table_name = \"preferences\"\nend\n"
        }
        missing = missing_for(<<~RUBY, models)
          create_table "shops" do |t|
          end

          create_table "preferences" do |t|
            t.bigint "shop_id"
          end
        RUBY

        expect(missing.map { |m| [ m[:table], m[:column] ] }).to contain_exactly([ "preferences", "shop_id" ])
      end

      # marketplace_transactions keeps the marketplace's own charge_id and
      # charge_type: a pair shaped like a polymorphic association that
      # no association reads.
      it "leaves a type and id pair alone when no association reads it" do
        missing = missing_for(<<~RUBY)
          create_table "marketplace_transactions" do |t|
            t.string "charge_id"
            t.string "charge_type"
          end
        RUBY

        expect(missing).to be_empty
      end

      # An accounts_tags table holds Tag's has_and_belongs_to_many :accounts.
      it "reports the join table columns a has_and_belongs_to_many reads" do
        models = { "tag.rb" => "class Tag < ApplicationRecord\n  has_and_belongs_to_many :accounts\nend\n",
                   "account.rb" => "class Account < ApplicationRecord\nend\n" }
        missing = missing_for(<<~RUBY, models)
          create_table "tags" do |t|
          end

          create_table "accounts" do |t|
          end

          create_table "accounts_tags", id: false do |t|
            t.bigint "account_id"
            t.bigint "tag_id"
          end
        RUBY

        expect(missing.map { |m| m[:column] }).to contain_exactly("account_id", "tag_id")
      end

      # structure.sql and the migration replay name a key's tables from_table
      # and to_table, and a check reading `from` counted none of them: one app's
      # three signature_order_id keys, declared and unindexed, went unreported.
      it "reports a column a structure.sql foreign key declares" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "structure.sql"), <<~SQL)
            CREATE TABLE public.signature_orders (
                id bigint NOT NULL
            );

            CREATE TABLE public.like_signatures (
                id bigint NOT NULL,
                signature_order_id integer NOT NULL
            );

            ALTER TABLE ONLY public.like_signatures
                ADD CONSTRAINT like_signatures_signature_orders_id_fk FOREIGN KEY (signature_order_id) REFERENCES public.signature_orders(id);
          SQL

          missing = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_fk_indexes]

          expect(missing).to contain_exactly(a_hash_including(table: "like_signatures", column: "signature_order_id"))
        end
      end

      it "reports a column a replayed add_foreign_key declares" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db", "migrate"))
          File.write(File.join(dir, "db", "migrate", "20200101000000_create_schema.rb"), <<~RUBY)
            class CreateSchema < ActiveRecord::Migration[6.1]
              def change
                create_table :signature_orders
                create_table :like_signatures do |t|
                  t.integer :signature_order_id, null: false
                end
                add_foreign_key :like_signatures, :signature_orders
              end
            end
          RUBY

          missing = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_fk_indexes]

          expect(missing).to contain_exactly(a_hash_including(table: "like_signatures", column: "signature_order_id"))
        end
      end

      # The check read the model file alone: a belongs_to
      # :signature_order can sit in a concern, and parent_id columns can
      # come from acts_as_tree and from an acts_as_nested_set in a concern.
      it "reads associations from concerns and parent keys from tree macros" do
        models = {
          "concerns/signature.rb" => "module Signature\n  extend ActiveSupport::Concern\n  included do\n    belongs_to :signature_order\n  end\nend\n",
          "like_signature.rb" => "class LikeSignature < ApplicationRecord\n  include Signature\nend\n",
          "enumeration.rb" => "class Enumeration < ApplicationRecord\n  acts_as_tree order: \"position ASC\"\nend\n",
          "concerns/hierarchy.rb" => "module Hierarchy\n  extend ActiveSupport::Concern\n  included do\n    acts_as_nested_set parent_column: :owner_id\n  end\nend\n",
          "project.rb" => "class Project < ApplicationRecord\n  include Hierarchy\nend\n"
        }
        missing = missing_for(<<~RUBY, models)
          create_table "like_signatures" do |t|
            t.integer "signature_order_id"
          end

          create_table "enumerations" do |t|
            t.integer "parent_id"
          end

          create_table "projects" do |t|
            t.integer "owner_id"
            t.integer "parent_id"
          end
        RUBY

        expect(missing.map { |m| [ m[:table], m[:column] ] })
          .to contain_exactly([ "like_signatures", "signature_order_id" ], [ "enumerations", "parent_id" ],
                              [ "projects", "owner_id" ])
      end

      # A subclass inherits the parent association acts_as_tree defines on its abstract base.
      it "reads a tree macro an abstract base declares as each subclass's own" do
        models = {
          "node.rb" => "class Node < ApplicationRecord\n  self.abstract_class = true\n  acts_as_tree\nend\n",
          "folder.rb" => "class Folder < Node\nend\n"
        }
        missing = missing_for(<<~RUBY, models)
          create_table "folders" do |t|
            t.integer "parent_id"
          end
        RUBY

        expect(missing.map { |m| [ m[:table], m[:column] ] }).to contain_exactly([ "folders", "parent_id" ])
      end

      it "reads a tree macro as the declaring class's alone where a file declares two models" do
        models = {
          "payment.rb" => "class Payment < ApplicationRecord\n  acts_as_tree\nend\n\nclass PaymentRefund < ApplicationRecord\nend\n"
        }
        missing = missing_for(<<~RUBY, models)
          create_table "payments" do |t|
            t.integer "parent_id"
          end

          create_table "payment_refunds" do |t|
            t.integer "parent_id"
          end
        RUBY

        expect(missing.map { |m| [ m[:table], m[:column] ] }).to contain_exactly([ "payments", "parent_id" ])
      end

      # paper_trail's has_paper_trail adds `has_many :versions, as: :item` when the app boots,
      # so only the booted models section carries the association.
      describe "a has_paper_trail model's versions table" do
        let(:post) { { "post.rb" => "class Post < ApplicationRecord\n  has_paper_trail\nend\n" } }
        let(:versions) { "create_table \"versions\" do |t|\n  t.string \"item_type\"\n  t.bigint \"item_id\"\nend\n" }
        let(:reflected) do
          { "Post" => { table_name: "posts",
                        associations: [ { name: "versions", type: "has_many", class_name: "PaperTrail::Version", options: { as: :item } } ] } }
        end

        def booted_missing_for(schema_source, models, section)
          missing_for(schema_source, models, section: section)
        end

        it "takes a nested model path on the booted tier too" do
          models = post.merge("audit/entry.rb" => "module Audit\n  class Entry < ApplicationRecord\n  end\nend\n")

          expect(booted_missing_for(versions, models, reflected)).to eq(missing_for(versions, models))
        end

        it "is reported without its index, the same on both tiers" do
          finding = { table: "versions", column: "item_type, item_id", polymorphic: true, suggestion: "add_index :versions, [:item_type, :item_id]" }

          expect(missing_for(versions, post)).to contain_exactly(a_hash_including(finding))
          expect(booted_missing_for(versions, post, reflected)).to contain_exactly(a_hash_including(finding))
        end

        it "is left alone with its index, on both tiers" do
          indexed = versions.sub("end\n", "  t.index [\"item_type\", \"item_id\"], name: \"index_versions_on_item\"\nend\n")

          expect(missing_for(indexed, post)).to be_empty
          expect(booted_missing_for(indexed, post, reflected)).to be_empty
        end

        it "is the table of the versions class the macro names" do
          models = {
            "post.rb" => "class Post < ApplicationRecord\n  has_paper_trail versions: { class_name: \"PostVersion\" }\nend\n",
            "comment.rb" => "class Comment < ApplicationRecord\n  has_paper_trail class_name: \"Audit::Entry\"\nend\n",
            "audit/entry.rb" => "module Audit\n  class Entry < ApplicationRecord\n    self.table_name = \"audit_log\"\n  end\nend\n"
          }
          missing = missing_for(<<~RUBY, models)
            create_table "post_versions" do |t|
              t.string "item_type"
              t.bigint "item_id"
            end

            create_table "audit_log" do |t|
              t.string "item_type"
              t.bigint "item_id"
            end

            create_table "versions" do |t|
              t.string "item_type"
              t.bigint "item_id"
            end
          RUBY

          expect(missing.map { |m| m[:table] }).to contain_exactly("post_versions", "audit_log")
        end
      end

      # Rails strips the shared prefix: shop_roles and shop_users join
      # through shop_roles_users, not shop_roles_shop_users.
      it "names a habtm join table the way Rails does" do
        models = {
          "shop/role.rb" => "module Shop\n  class Role < ApplicationRecord\n    self.table_name = \"shop_roles\"\n    has_and_belongs_to_many :users, class_name: \"Shop::User\"\n  end\nend\n",
          "shop/user.rb" => "module Shop\n  class User < ApplicationRecord\n    self.table_name = \"shop_users\"\n  end\nend\n"
        }
        missing = missing_for(<<~RUBY, models)
          create_table "shop_roles_users", id: false do |t|
            t.integer "role_id"
            t.integer "user_id"
          end
        RUBY

        expect(missing.map { |m| [ m[:table], m[:column] ] })
          .to contain_exactly([ "shop_roles_users", "role_id" ], [ "shop_roles_users", "user_id" ])
      end

      # Journal tables can inherit belongs_to :author from an
      # abstract Journal::BaseJournal: the check reads the association list
      # the models section resolves, bases included.
      it "reads an association a model inherits from its abstract base" do
        models = {
          "journal/base_journal.rb" => "class Journal::BaseJournal < ApplicationRecord\n  self.abstract_class = true\n  belongs_to :author, class_name: \"User\"\nend\n",
          "journal/attachment_journal.rb" => "class Journal::AttachmentJournal < Journal::BaseJournal\n  self.table_name = \"attachment_journals\"\nend\n",
          "user.rb" => "class User < ApplicationRecord\nend\n"
        }
        missing = missing_for(<<~RUBY, models)
          create_table "attachment_journals" do |t|
            t.bigint "author_id"
            t.bigint "external_id"
          end
        RUBY

        expect(missing.map { |m| [ m[:table], m[:column] ] }).to contain_exactly([ "attachment_journals", "author_id" ])
      end

      it "takes the models section of the run instead of reading the models again" do
        allow(RailsAiContext::Introspectors::ModelIntrospector).to receive(:new).and_call_original
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), "create_table \"posts\" do |t|\n  t.bigint \"user_id\"\nend\n")
          introspector = described_class.new(RailsAiContext::StaticApp.new(dir))
          introspector.context = { models: { "Post" => { table_name: "posts", associations: [ { type: "belongs_to", name: "user" } ] } } }

          expect(introspector.call[:missing_fk_indexes]).to contain_exactly(a_hash_including(table: "posts", column: "user_id"))
        end
        expect(RailsAiContext::Introspectors::ModelIntrospector).not_to have_received(:new)
      end

      # The booted models section lifts a habtm's join_table and keys onto the
      # record with no options hash, as the static tier also does.
      it "reads a habtm's custom join table and keys off the models section" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            create_table "post_labels", id: false do |t|
              t.bigint "article_id"
              t.bigint "label_id"
              t.bigint "other_id"
            end
          RUBY
          introspector = described_class.new(RailsAiContext::StaticApp.new(dir))
          introspector.context = { models: {
            "Post" => { table_name: "posts", associations: [
              { type: "has_and_belongs_to_many", name: "labels", class_name: "Tag", join_table: "post_labels",
                foreign_key: "article_id", association_foreign_key: "label_id" }
            ] }
          } }

          expect(introspector.call[:missing_fk_indexes].map { |m| m[:column] }).to contain_exactly("article_id", "label_id")
        end
      end

      # `has_many :payments` inside Shop::Order is Shop::Payment, as Rails
      # and the dependency graph read it, so the unindexed key to report is
      # shop_payments.order_id, not the top-level Payment's.
      it "credits a has_many's key to the class the owner's namespace resolves" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            create_table "shop_payments" do |t|
              t.bigint "order_id"
            end
            create_table "payments" do |t|
              t.bigint "order_id"
            end
          RUBY
          introspector = described_class.new(RailsAiContext::StaticApp.new(dir))
          introspector.context = { models: {
            "Shop::Order" => { table_name: "shop_orders", associations: [ { type: "has_many", name: "payments" } ] },
            "Shop::Payment" => { table_name: "shop_payments", associations: [] },
            "Payment" => { table_name: "payments", associations: [] }
          } }

          missing = introspector.call[:missing_fk_indexes].map { |m| [ m[:table], m[:column] ] }

          expect(missing).to eq([ %w[shop_payments order_id] ])
        end
      end

      it "still reports one a belongs_to names" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "models"))
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "app", "models", "order.rb"), <<~RUBY)
            class Order < ApplicationRecord
              belongs_to :owner, class_name: "User", foreign_key: "owner_id"
            end
          RUBY
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            create_table "orders", id: :uuid do |t|
              t.string "owner_id"
            end
          RUBY

          missing = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_fk_indexes]

          expect(missing).to contain_exactly(a_hash_including(table: "orders", column: "owner_id"))
        end
      end
    end

    # This check reads the table off the model itself, and underscoring the
    # class name asks for o_auth_client_configs - a table no app has, so every
    # model whose name carries an acronym was skipped in silence.
    context "missing counter_cache" do
      def counter_cache_for(model_path, model_source, schema_source, application: nil)
        Dir.mktmpdir do |dir|
          if application
            FileUtils.mkdir_p(File.join(dir, "config"))
            File.write(File.join(dir, "config", "application.rb"), application)
          end
          FileUtils.mkdir_p(File.dirname(File.join(dir, "app", "models", model_path)))
          File.write(File.join(dir, "app", "models", model_path), model_source)
          File.write(File.join(dir, "app", "models", "token.rb"), "class Token < ApplicationRecord\nend\n")
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), schema_source)
          described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache]
        end
      end

      it "finds the table through the file name, not the underscored class name" do
        missing = counter_cache_for(
          "oauth_client_config.rb",
          "class OAuthClientConfig < ApplicationRecord\n  has_many :tokens\nend\n",
          "create_table \"oauth_client_configs\" do |t|\n  t.integer \"tokens_count\"\nend\n"
        )

        expect(missing).to contain_exactly(a_hash_including(model: "OAuthClientConfig", association: "tokens"))
      end

      it "wraps the file's table in the app's configured prefix" do
        missing = counter_cache_for(
          "post.rb",
          "class Post < ApplicationRecord\n  has_many :tokens\nend\n",
          "create_table \"op_posts\" do |t|\n  t.integer \"tokens_count\"\nend\n",
          application: "config.active_record.table_name_prefix = \"op_\"\n"
        )

        expect(missing).to contain_exactly(a_hash_including(model: "Post", association: "tokens"))
      end

      # The section derived tables its own way and could not see an enclosing
      # module's table_name_prefix, which the model tier resolves.
      it "reads the table the model tier resolves, an enclosing module's prefix included" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "models", "billing"))
          File.write(File.join(dir, "app", "models", "billing.rb"),
                     "module Billing\n  def self.table_name_prefix\n    \"billing_\"\n  end\nend\n")
          File.write(File.join(dir, "app", "models", "billing", "invoice.rb"),
                     "module Billing\n  class Invoice < ApplicationRecord\n    has_many :tokens\n  end\nend\n")
          File.write(File.join(dir, "app", "models", "token.rb"), "class Token < ApplicationRecord\nend\n")
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), "create_table \"billing_invoices\" do |t|\n  t.integer \"tokens_count\"\nend\n")

          missing = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache]

          expect(missing).to contain_exactly(a_hash_including(model: "Billing::Invoice", association: "tokens"))
        end
      end

      it "reads the table a model assigns itself" do
        missing = counter_cache_for(
          "tagging.rb",
          "class Tagging < ApplicationRecord\n  self.table_name = 'comments'\n  has_many :tokens\nend\n",
          "create_table \"comments\" do |t|\n  t.integer \"tokens_count\"\nend\n"
        )

        expect(missing).to contain_exactly(a_hash_including(model: "Tagging", association: "tokens"))
      end

      # The listener names the class node alone, so a model written inside a
      # module body was looked up as "Invoice" while its declaration reads
      # "Billing::Invoice", and its assigned table went unread.
      it "reads the assigned table of a model nested in a module body" do
        missing = counter_cache_for(
          File.join("billing", "invoice.rb"),
          "module Billing\n  class Invoice < ApplicationRecord\n    self.table_name = 'legacy_bills'\n" \
          "    has_many :tokens\n  end\nend\n",
          "create_table \"legacy_bills\" do |t|\n  t.integer \"tokens_count\"\nend\n"
        )

        expect(missing).to contain_exactly(a_hash_including(association: "tokens"))
      end

      # Only `belongs_to :user, counter_cache: true` keeps users.comments_count;
      # the counter on belongs_to :post keeps posts.comments_count alone.
      def counters_missing(comment_body)
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "models"))
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "app", "models", "user.rb"), "class User < ApplicationRecord\n  has_many :comments\nend\n")
          File.write(File.join(dir, "app", "models", "post.rb"), "class Post < ApplicationRecord\n  has_many :comments\nend\n")
          File.write(File.join(dir, "app", "models", "comment.rb"), "class Comment < ApplicationRecord\n#{comment_body}end\n")
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            create_table "users" do |t|
              t.integer "comments_count", default: 0
            end
            create_table "posts" do |t|
              t.integer "comments_count", default: 0
            end
            create_table "comments" do |t|
              t.integer "post_id"
              t.integer "user_id"
            end
          RUBY
          return described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache].map { |m| m[:model] }
        end
      end

      it "takes only the inverse belongs_to's counter_cache as keeping the column" do
        expect(counters_missing("  belongs_to :post, counter_cache: true\n  belongs_to :user\n")).to eq(%w[User])
      end

      it "takes counter_cache: false as no counter" do
        expect(counters_missing("  belongs_to :post, counter_cache: true\n  belongs_to :user, counter_cache: false\n")).to eq(%w[User])
      end

      def author_counter_missing(user_body, post_body)
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "models"))
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "app", "models", "user.rb"), "class User < ApplicationRecord\n#{user_body}end\n")
          File.write(File.join(dir, "app", "models", "post.rb"), "class Post < ApplicationRecord\n#{post_body}end\n")
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            create_table "users" do |t|
              t.integer "posts_count", default: 0
            end
            create_table "posts" do |t|
              t.integer "author_id"
            end
          RUBY
          return described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache].map { |m| m[:suggestion] }
        end
      end

      it "finds a custom-named inverse belongs_to by inverse_of" do
        expect(author_counter_missing("  has_many :posts, foreign_key: :author_id, inverse_of: :author\n",
                                      "  belongs_to :author, class_name: \"User\", counter_cache: :posts_count\n")).to be_empty
      end

      it "finds a custom-named inverse belongs_to by its foreign key" do
        expect(author_counter_missing("  has_many :posts, foreign_key: :author_id\n",
                                      "  belongs_to :author, class_name: \"User\", counter_cache: true\n")).to be_empty
      end

      it "finds a custom-named inverse belongs_to by its class name" do
        expect(author_counter_missing("  has_many :posts\n",
                                      "  belongs_to :author, class_name: \"User\", counter_cache: true\n")).to be_empty
      end

      it "takes inverse_of and the foreign key over another belongs_to of the same class" do
        post = "  belongs_to :editor, class_name: \"User\", counter_cache: true\n  belongs_to :author, class_name: \"User\"\n"
        expect(author_counter_missing("  has_many :posts, inverse_of: :author\n", post))
          .to eq([ "Add counter_cache: true to belongs_to :author in Post" ])
        expect(author_counter_missing("  has_many :posts, foreign_key: :author_id\n", post))
          .to eq([ "Add counter_cache: true to belongs_to :author in Post" ])
      end

      # The belongs_to that keeps users.comments_count can sit in a concern or an abstract base the comment model reads.
      it "takes a counter_cache declared in a concern or in a base as keeping the column" do
        {
          "concern" => [ "concerns/postable.rb", "module Postable\n  extend ActiveSupport::Concern\n  included do\n    belongs_to :post, counter_cache: true\n  end\nend\n",
                         "class Comment < ApplicationRecord\n  include Postable\nend\n" ],
          "redeclared" => [ "comment_base.rb", "class CommentBase < ApplicationRecord\n  self.abstract_class = true\n  belongs_to :post\nend\n",
                            "class Comment < CommentBase\n  belongs_to :post, counter_cache: true\nend\n" ],
          "base" => [ "comment_base.rb", "class CommentBase < ApplicationRecord\n  self.abstract_class = true\n  belongs_to :post, counter_cache: true\nend\n",
                      "class Comment < CommentBase\nend\n" ]
        }.each do |label, (path, shared, comment)|
          Dir.mktmpdir do |dir|
            FileUtils.mkdir_p(File.join(dir, "app", "models", "concerns"))
            FileUtils.mkdir_p(File.join(dir, "db"))
            File.write(File.join(dir, "app", "models", path), shared)
            File.write(File.join(dir, "app", "models", "comment.rb"), comment)
            File.write(File.join(dir, "app", "models", "post.rb"), "class Post < ApplicationRecord\n  has_many :comments\nend\n")
            File.write(File.join(dir, "db", "schema.rb"), "create_table \"posts\" do |t|\n  t.integer \"comments_count\", default: 0\nend\ncreate_table \"comments\" do |t|\n  t.integer \"post_id\"\nend\n")

            expect(described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache]).to eq([]), label
          end
        end
      end

      # Rails resolves `belongs_to :user` in Admin::Post to Admin::User when the app has one.
      it "resolves the belongs_to's class from the child's namespace outward" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "models", "admin"))
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "app", "models", "user.rb"), "class User < ApplicationRecord\n  has_many :posts, class_name: \"Admin::Post\"\nend\n")
          File.write(File.join(dir, "app", "models", "admin", "user.rb"), "module Admin\n  class User < ApplicationRecord\n  end\nend\n")
          File.write(File.join(dir, "app", "models", "admin", "post.rb"), "module Admin\n  class Post < ApplicationRecord\n    belongs_to :user, counter_cache: true\n  end\nend\n")
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            create_table "users" do |t|
              t.integer "posts_count", default: 0
            end
            create_table "admin_users" do |t|
            end
            create_table "admin_posts" do |t|
              t.integer "user_id"
            end
          RUBY
          missing = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache]

          expect(missing.map { |m| m[:model] }).to eq(%w[User])
        end
      end

      it "takes a belongs_to naming an acronym owner in the inflected spelling as that owner's" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "models"))
          FileUtils.mkdir_p(File.join(dir, "config", "initializers"))
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "config", "initializers", "inflections.rb"),
                     "ActiveSupport::Inflector.inflections(:en) { |inflect| inflect.acronym \"HTML\" }\n")
          File.write(File.join(dir, "app", "models", "html_page.rb"), "class HTMLPage < ApplicationRecord\n  has_many :comments\nend\n")
          File.write(File.join(dir, "app", "models", "comment.rb"),
                     "class Comment < ApplicationRecord\n  belongs_to :html_page, counter_cache: true\nend\n")
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            create_table "html_pages" do |t|
              t.integer "comments_count", default: 0
            end
            create_table "comments" do |t|
              t.integer "html_page_id"
            end
          RUBY

          expect(described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache]).to eq([])
        end
      end

      it "takes a belongs_to of the owner's name that no model answers as the owner's" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "models", "admin"))
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "app", "models", "admin", "user.rb"), "module Admin\n  class User < ApplicationRecord\n    has_many :posts\n  end\nend\n")
          File.write(File.join(dir, "app", "models", "post.rb"), "class Post < ApplicationRecord\n  belongs_to :user, counter_cache: true\nend\n")
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            create_table "users" do |t|
              t.integer "posts_count", default: 0
            end
            create_table "posts" do |t|
              t.integer "user_id"
            end
          RUBY

          expect(described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache]).to eq([])
        end
      end

      # `has_many owner_name` classifies to OwnerName, which this app happens to
      # have, so the row named a model the association may never point at.
      it "writes no row for a has_many whose name it cannot read" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "models"))
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "app", "models", "account.rb"), "class Account < ApplicationRecord\n  has_many owner_name\nend\n")
          File.write(File.join(dir, "app", "models", "owner_name.rb"), "class OwnerName < ApplicationRecord\n  belongs_to :account\nend\n")
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            create_table "accounts" do |t|
              t.integer "owner_name_count"
            end
            create_table "owner_names" do |t|
              t.bigint "account_id"
            end
          RUBY

          expect(described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache]).to eq([])
        end
      end

      it "names the custom-named inverse belongs_to in the suggestion" do
        expect(author_counter_missing("  has_many :posts, inverse_of: :author\n", "  belongs_to :author, class_name: \"User\"\n"))
          .to eq([ "Add counter_cache: true to belongs_to :author in Post" ])
      end

      it "takes a counter_cache naming another column as not keeping this one" do
        expect(author_counter_missing("  has_many :posts, inverse_of: :author\n",
                                      "  belongs_to :author, class_name: \"User\", counter_cache: :other_count\n"))
          .to eq([ "Add counter_cache: true to belongs_to :author in Post" ])
        expect(author_counter_missing("  has_many :posts, inverse_of: :author\n",
                                      "  belongs_to :author, class_name: \"User\", counter_cache: \"posts_count\"\n")).to be_empty
        expect(author_counter_missing("  has_many :posts, inverse_of: :author\n",
                                      "  belongs_to :author, class_name: \"User\", counter_cache: \"other_count\"\n")).not_to be_empty
      end

      # Rails' belongs_to counts into `<child plural>_count` unless counter_cache names a column;
      # the has_many reads `<its name>_count` unless its own counter_cache names one.
      def replies_missing(post_body, comment_body, column: "replies_count", rails: nil)
        Dir.mktmpdir do |dir|
          allow(RailsAiContext::Introspectors::RailsVersion).to receive(:of).and_return(rails) if rails
          FileUtils.mkdir_p(File.join(dir, "app", "models"))
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "app", "models", "post.rb"), "class Post < ApplicationRecord\n#{post_body}end\n")
          File.write(File.join(dir, "app", "models", "comment.rb"), "class Comment < ApplicationRecord\n#{comment_body}end\n")
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            create_table "posts" do |t|
              t.integer "#{column}", default: 0
            end
            create_table "comments" do |t|
              t.integer "post_id"
            end
          RUBY
          return described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache].map { |m| m[:suggestion] }
        end
      end

      it "takes counter_cache: true as counting into the child's own plural, not a has_many of another name" do
        replies = "  has_many :replies, class_name: \"Comment\"\n"
        expect(replies_missing(replies, "  belongs_to :post, counter_cache: true\n"))
          .to eq([ "Add counter_cache: :replies_count to belongs_to :post in Comment" ])
        expect(replies_missing(replies, "  belongs_to :post, counter_cache: :replies_count\n")).to be_empty
      end

      it "reads the column a counter_cache hash names, active or not, from Rails 7.2" do
        replies = "  has_many :replies, class_name: \"Comment\"\n"
        expect(replies_missing(replies, "  belongs_to :post, counter_cache: { column: :replies_count }\n", rails: "7.2.0")).to be_empty
        expect(replies_missing(replies, "  belongs_to :post, counter_cache: { active: false, column: \"replies_count\" }\n", rails: "7.2.0")).to be_empty
        expect(replies_missing(replies, "  belongs_to :post, counter_cache: { active: false }\n", rails: "7.2.0"))
          .to eq([ "Add counter_cache: :replies_count to belongs_to :post in Comment" ])
        expect(replies_missing(replies, "  belongs_to :post, counter_cache: { column: :replies_count }\n", rails: "7.1.6"))
          .to eq([ "Add counter_cache: :replies_count to belongs_to :post in Comment" ])
      end

      it "reads the column the has_many's own counter_cache names" do
        replies = "  has_many :replies, class_name: \"Comment\", counter_cache: :reply_total\n"
        expect(replies_missing(replies, "  belongs_to :post, counter_cache: :reply_total\n", column: "reply_total")).to be_empty
        expect(replies_missing(replies, "  belongs_to :post\n", column: "reply_total"))
          .to eq([ "Add counter_cache: :reply_total to belongs_to :post in Comment" ])
        expect(replies_missing(replies, "  belongs_to :post\n")).to be_empty
      end

      def counter_culture_missing(post_body)
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "models"))
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "app", "models", "user.rb"), "class User < ApplicationRecord\n  has_many :posts\nend\n")
          File.write(File.join(dir, "app", "models", "post.rb"), "class Post < ApplicationRecord\n  belongs_to :user\n#{post_body}end\n")
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            create_table "users" do |t|
              t.integer "posts_count", default: 0
            end
            create_table "posts" do |t|
              t.integer "user_id"
            end
          RUBY
          described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache]
        end
      end

      # counter_culture keeps the column; counter_cache: true on top counts every create twice.
      it "says nothing about a column counter_culture keeps" do
        expect(counter_culture_missing("  counter_culture :user\n")).to eq([])
        expect(counter_culture_missing("  counter_culture :user, column_name: \"posts_count\"\n")).to eq([])
        expect(counter_culture_missing("  counter_culture :user, column_name: proc { |p| p.live? ? \"posts_count\" : nil }\n")).to eq([])
      end

      it "still flags a column counter_culture does not keep" do
        expect(counter_culture_missing("  counter_culture :user, column_name: \"live_posts_count\"\n"))
          .to contain_exactly(a_hash_including(model: "User", column: "posts_count"))
        expect(counter_culture_missing("")).to contain_exactly(a_hash_including(model: "User", column: "posts_count"))
      end

      # Following the hint on a counter the app maintains itself double-counts
      # every create and makes a reset stick only until the next destroy.
      it "says nothing about a counter the app writes itself" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "models"))
          FileUtils.mkdir_p(File.join(dir, "app", "services", "notifications"))
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "app", "models", "user.rb"),
                     "class User < ApplicationRecord
  has_many :notifications
end
")
          File.write(File.join(dir, "app", "models", "notification.rb"),
                     "class Notification < ApplicationRecord
  belongs_to :user
end
")
          File.write(File.join(dir, "app", "services", "notifications", "increment.rb"), <<~RUBY)
            class Notifications::Increment < ActiveInteraction::Base
              object :user

              def execute
                user.update_columns(notifications_count: user.notifications_count + 1)
              end
            end
          RUBY
          File.write(File.join(dir, "db", "schema.rb"),
                     "create_table \"users\" do |t|\n  t.integer \"notifications_count\"\nend\n")

          missing = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache]

          expect(missing).to be_empty
        end
      end

      it "does not take a comparison or an order on the counter column for the app writing it" do
        missing = counter_cache_for(
          "post.rb",
          "class Post < ApplicationRecord\n  has_many :tokens\n\n  def untouched? = tokens_count == 0\n\n" \
          "  def self.busiest = order(tokens_count: :desc)\nend\n",
          "create_table \"posts\" do |t|\n  t.integer \"tokens_count\"\nend\n"
        )

        expect(missing).to contain_exactly(a_hash_including(model: "Post", association: "tokens", column: "tokens_count"))
      end

      # The row is keyed by the constant the app has, or the same tool then
      # answers "Model 'Invoice' not found" for a row it just printed.
      it "names a model nested in a module body by its qualified constant" do
        missing = counter_cache_for(
          File.join("billing", "invoice.rb"),
          "module Billing\n  class Invoice < ApplicationRecord\n    has_many :tokens\n  end\nend\n",
          "create_table \"invoices\" do |t|\n  t.integer \"tokens_count\"\nend\n"
        )

        expect(missing).to contain_exactly(
          a_hash_including(model: "Billing::Invoice",
                           suggestion: "Add counter_cache: true to belongs_to :invoice in Token")
        )
      end

      # The suggestion has to name the class the app can look up, or it sends
      # the reader to a constant a namespaced app does not have.
      it "names the resolved belongs_to side by its qualified constant" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "models", "billing"))
          File.write(File.join(dir, "app", "models", "billing", "invoice.rb"),
                     "module Billing\n  class Invoice < ApplicationRecord\n    has_many :tokens\n  end\nend\n")
          File.write(File.join(dir, "app", "models", "billing", "token.rb"),
                     "module Billing\n  class Token < ApplicationRecord\n    belongs_to :invoice\n  end\nend\n")
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"),
                     "create_table \"invoices\" do |t|\n  t.integer \"tokens_count\"\nend\n")

          missing = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache]

          expect(missing).to contain_exactly(
            a_hash_including(model: "Billing::Invoice",
                             suggestion: "Add counter_cache: true to belongs_to :invoice in Billing::Token")
          )
        end
      end

      it "finds the declared counter cache on a child nested in the same module body" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "models", "billing"))
          File.write(File.join(dir, "app", "models", "billing", "invoice.rb"),
                     "module Billing\n  class Invoice < ApplicationRecord\n    has_many :tokens\n  end\nend\n")
          File.write(File.join(dir, "app", "models", "billing", "token.rb"),
                     "module Billing\n  class Token < ApplicationRecord\n" \
                     "    belongs_to :invoice, counter_cache: true\n  end\nend\n")
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"),
                     "create_table \"invoices\" do |t|\n  t.integer \"tokens_count\"\nend\n")

          missing = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache]

          expect(missing).to be_empty
        end
      end

      # The association's own class_name is the answer; the name it is
      # written under is only the fallback.
      it "names the class the association declares" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "models"))
          File.write(File.join(dir, "app", "models", "post.rb"),
                     "class Post < ApplicationRecord\n  has_many :remarks, class_name: 'Comment'\nend\n")
          File.write(File.join(dir, "app", "models", "comment.rb"),
                     "class Comment < ApplicationRecord\n  belongs_to :post\nend\n")
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"),
                     "create_table \"posts\" do |t|\n  t.integer \"remarks_count\"\nend\n")

          missing = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:missing_counter_cache]

          expect(missing).to contain_exactly(
            a_hash_including(suggestion: "Add counter_cache: :remarks_count to belongs_to :post in Comment")
          )
        end
      end

      it "leaves the row out when the declared class is not a model in the app" do
        missing = counter_cache_for(
          "post.rb",
          "class Post < ApplicationRecord\n  has_many :remarks, class_name: 'Comment'\nend\n",
          "create_table \"posts\" do |t|\n  t.integer \"remarks_count\"\nend\n"
        )

        expect(missing).to be_empty
      end

      it "leaves the row out when nothing in the app answers the association name" do
        missing = counter_cache_for(
          "post.rb",
          "class Post < ApplicationRecord\n  has_many :remarks\nend\n",
          "create_table \"posts\" do |t|\n  t.integer \"remarks_count\"\nend\n"
        )

        expect(missing).to be_empty
      end

      # A :through association reaches its records over another one, so there
      # is no belongs_to on the far side to hold the counter.
      it "skips a has_many :through" do
        missing = counter_cache_for(
          "post.rb",
          "class Post < ApplicationRecord\n  has_many :tokens, through: :sessions\nend\n",
          "create_table \"posts\" do |t|\n  t.integer \"tokens_count\"\nend\n"
        )

        expect(missing).to be_empty
      end

      it "names the polymorphic belongs_to by the association's :as option" do
        missing = counter_cache_for(
          "post.rb",
          "class Post < ApplicationRecord\n  has_many :tokens, as: :holder\nend\n",
          "create_table \"posts\" do |t|\n  t.integer \"tokens_count\"\nend\n"
        )

        expect(missing).to contain_exactly(
          a_hash_including(suggestion: "Add counter_cache: true to belongs_to :holder in Token")
        )
      end
    end

    # Rails reads a through association's class off its source association.
    describe "a loop over a has_many :through with a source" do
      it "reports the source model's association read in the loop" do
        Dir.mktmpdir do |dir|
          models = {
            "shop" => "has_many :memberships\n  has_many :members, through: :memberships, source: :user",
            "membership" => "belongs_to :shop\n  belongs_to :user",
            "user" => "belongs_to :team",
            "team" => ""
          }
          FileUtils.mkdir_p(File.join(dir, "app", "models"))
          models.each do |file, body|
            File.write(File.join(dir, "app", "models", "#{file}.rb"), "class #{file.camelize} < ApplicationRecord\n  #{body}\nend\n")
          end
          FileUtils.mkdir_p(File.join(dir, "app", "controllers"))
          File.write(File.join(dir, "app", "controllers", "shops_controller.rb"), <<~RUBY)
            class ShopsController < ApplicationController
              def show
                @shop = Shop.find(params[:id])
                @shop.members.each { |member| logger.info(member.team.name) }
              end
            end
          RUBY

          risks = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:n_plus_one_risks]

          expect(risks.map { |r| r.values_at(:model, :association) }).to eq([ %w[User team] ])
        end
      end
    end

    describe "a loop through a polymorphic belongs_to" do
      it "follows no model past it, since Rails reads the class from each row" do
        Dir.mktmpdir do |dir|
          models = { "comment" => "belongs_to :commentable, polymorphic: true", "commentable" => "has_many :notes", "note" => "belongs_to :author" }
          FileUtils.mkdir_p(File.join(dir, "app", "models"))
          models.each do |file, body|
            File.write(File.join(dir, "app", "models", "#{file}.rb"), "class #{file.camelize} < ApplicationRecord\n  #{body}\nend\n")
          end
          FileUtils.mkdir_p(File.join(dir, "app", "controllers"))
          File.write(File.join(dir, "app", "controllers", "comments_controller.rb"), <<~RUBY)
            class CommentsController < ApplicationController
              def index
                @comments = Comment.all
                @comments.each { |comment| comment.commentable.notes.each { |note| logger.info(note.author.name) } }
              end
            end
          RUBY

          risks = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:n_plus_one_risks]

          expect(risks.map { |r| r.values_at(:model, :association) }).to eq([ %w[Comment commentable] ])
        end
      end
    end

    # Two models can demodulize to one word. The bare key is what the scan
    # captures, so the controller's own namespace has to break the tie, or the
    # row names whichever model happened to be written last.
    describe "two models sharing one demodulized name" do
      def n1_for(controller_path, controller_source)
        Dir.mktmpdir do |dir|
          %w[billing legacy].each do |ns|
            FileUtils.mkdir_p(File.join(dir, "app", "models", ns))
            File.write(File.join(dir, "app", "models", ns, "invoice.rb"),
                       "module #{ns.capitalize}\n  class Invoice < ApplicationRecord\n" \
                       "    has_many :lines\n  end\nend\n")
          end
          FileUtils.mkdir_p(File.dirname(File.join(dir, "app", "controllers", controller_path)))
          File.write(File.join(dir, "app", "controllers", controller_path), controller_source)
          described_class.new(RailsAiContext::StaticApp.new(dir)).call[:n_plus_one_risks]
        end
      end

      it "takes the model in the controller's own namespace" do
        risks = n1_for(File.join("billing", "invoices_controller.rb"), <<~RUBY)
          module Billing
            class InvoicesController < ApplicationController
              def index
                @invoices = Invoice.all
                @invoices.each { |invoice| logger.info(invoice.lines.size) }
              end
            end
          end
        RUBY

        expect(risks).to contain_exactly(a_hash_including(model: "Billing::Invoice", association: "lines"))
      end

      it "leaves the row out when no namespace picks one of them" do
        risks = n1_for("invoices_controller.rb", <<~RUBY)
          class InvoicesController < ApplicationController
            def index
              @invoices = Invoice.all
              @invoices.each { |invoice| logger.info(invoice.lines.size) }
            end
          end
        RUBY

        expect(risks).to be_empty
      end
    end

    it "counts the has_many a module nested in the model's file adds" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "nest.rb"),
                   "class Nest < ApplicationRecord\n  module Inner\n    extend ActiveSupport::Concern\n" \
                   "    included do\n      has_many :items\n    end\n  end\n  include Inner\n  has_many :own_things\nend\n")

        candidates = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:eager_load_candidates]

        expect(candidates).to contain_exactly(a_hash_including(model: "Nest", associations: contain_exactly("items", "own_things")))
      end
    end

    it "counts only a model's own has_many where its file declares another model" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "payment.rb"),
                   "class Payment < ApplicationRecord\n  has_many :lines\nend\n\n" \
                   "class PaymentRefund < ApplicationRecord\n  has_many :notes\nend\n")

        expect(described_class.new(RailsAiContext::StaticApp.new(dir)).call[:eager_load_candidates]).to be_empty
      end
    end

    it "counts the has_many of a module that a module the class includes includes in turn" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "payment.rb"),
                   "class Payment < ApplicationRecord\n  module Auditing\n    extend ActiveSupport::Concern\n" \
                   "    included do\n      has_many :audits\n    end\n  end\n" \
                   "  module Trackable\n    extend ActiveSupport::Concern\n    include Auditing\n" \
                   "    included do\n      has_many :tracks\n    end\n  end\n  include Trackable\nend\n")

        candidates = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:eager_load_candidates]

        expect(candidates).to contain_exactly(a_hash_including(model: "Payment", associations: contain_exactly("audits", "tracks")))
      end
    end

    it "reads a class from its own file once, though another file declares it too" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "payment.rb"),
                   "class Payment < ApplicationRecord\nend\n\nclass PaymentRefund < ApplicationRecord\n  has_many :a\n  has_many :b\nend\n")
        File.write(File.join(dir, "app", "models", "payment_refund.rb"),
                   "class PaymentRefund < ApplicationRecord\n  has_many :notes\n  has_many :lines\nend\n")

        candidates = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:eager_load_candidates]

        expect(candidates).to contain_exactly(a_hash_including(model: "PaymentRefund", associations: %w[notes lines]))
      end
    end

    it "reads a second model in a file as a model of its own, with the modules it and its bases include" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "application_record.rb"), "class ApplicationRecord < ActiveRecord::Base\n  primary_abstract_class\nend\n")
        File.write(File.join(dir, "app", "models", "payment.rb"),
                   "class Payment < ApplicationRecord\n  module Trackable\n    extend ActiveSupport::Concern\n" \
                   "    included do\n      has_many :events\n    end\n  end\n  include Trackable\nend\n\n" \
                   "class PaymentRefund < Payment\n  has_many :notes\n  has_many :lines\nend\n\n" \
                   "class Ledger < ApplicationRecord\n  has_many :entries\nend\n")

        candidates = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:eager_load_candidates]

        expect(candidates).to contain_exactly(a_hash_including(model: "PaymentRefund", associations: %w[events notes lines]))
      end
    end

    it "names an eager-load candidate nested in a module body by its qualified constant" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models", "billing"))
        File.write(File.join(dir, "app", "models", "billing", "invoice.rb"),
                   "module Billing\n  class Invoice < ApplicationRecord\n" \
                   "    has_many :tokens\n    has_many :notes\n  end\nend\n")

        candidates = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:eager_load_candidates]

        expect(candidates).to contain_exactly(a_hash_including(model: "Billing::Invoice"))
      end
    end

    it "detects Model.all in controllers" do
      expect(result[:model_all_in_controllers]).to be_an(Array)
      models = result[:model_all_in_controllers].map { |f| f[:model] }
      expect(models).to include("Post")
    end

    it "provides suggestions for Model.all findings" do
      finding = result[:model_all_in_controllers].find { |f| f[:model] == "Post" }
      expect(finding[:suggestion]).to include("pagination")
    end

    it "names a namespaced model's Model.all by the constant the controller reaches" do
      Dir.mktmpdir do |dir|
        write_files(dir, {
          "app/models/admin/post.rb" => "module Admin\n  class Post < ApplicationRecord\n  end\nend\n",
          "app/models/comment.rb" => "class Comment < ApplicationRecord\nend\n",
          "app/controllers/admin/posts_controller.rb" =>
            "module Admin\n  class PostsController < ApplicationController\n    def index\n" \
            "      @posts = Admin::Post.all\n      @comments = Comment.all\n      @drafts = Post.all\n    end\n  end\nend\n",
          "app/controllers/reports_controller.rb" =>
            "class ReportsController < ApplicationController\n  def index\n    @posts = Post.all\n  end\nend\n"
        })

        findings = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:model_all_in_controllers]

        expect(findings.map { |f| [ f[:controller], f[:model] ] }).to contain_exactly(
          [ "app/controllers/admin/posts_controller.rb", "Admin::Post" ],
          [ "app/controllers/admin/posts_controller.rb", "Comment" ],
          [ "app/controllers/admin/posts_controller.rb", "Admin::Post" ]
        )
        expect(findings.first[:suggestion]).to start_with("Admin::Post.all loads")
      end
    end

    it "does not flag a Model.all that a comment or a string only names" do
      Dir.mktmpdir do |dir|
        write_files(dir, {
          "app/models/post.rb" => "class Post < ApplicationRecord\nend\n",
          "app/controllers/posts_controller.rb" =>
            "class PostsController < ApplicationController\n  def index\n    # Post.all is too slow\n" \
            "    @posts = Post.limit(5)\n    flash[:notice] = \"Post.all was replaced\"\n  end\nend\n"
        })

        expect(described_class.new(RailsAiContext::StaticApp.new(dir)).call[:model_all_in_controllers]).to be_empty
      end
    end

    it "reads every model the app loads, whatever its superclass is written as" do
      Dir.mktmpdir do |dir|
        write_files(dir, {
          "app/models/application_record.rb" => "class ApplicationRecord < ActiveRecord::Base\n  primary_abstract_class\nend\n",
          "app/models/animals_record.rb" => "class AnimalsRecord < ApplicationRecord\n  self.abstract_class = true\nend\n",
          "app/models/dog.rb" => "class Dog < AnimalsRecord\n  has_many :toys\nend\n",
          "app/models/toy.rb" => "class Toy < AnimalsRecord\n  belongs_to :dog\nend\n",
          "app/models/post.rb" => "class Post < ApplicationRecord\n  has_many :comments\nend\n",
          "app/models/comment.rb" => "class Comment < ApplicationRecord\n  belongs_to :post\nend\n",
          "app/models/user.rb" => "class User < ActiveRecord::Base\n  has_many :posts\nend\n",
          "app/models/admin.rb" => "class Admin < User\n  has_many :comments\nend\n",
          "db/schema.rb" => <<~RUBY,
            ActiveRecord::Schema[8.0].define(version: 1) do
              create_table "dogs" do |t|
                t.integer "toys_count"
              end
              create_table "toys" do |t|
                t.bigint "dog_id"
              end
              create_table "posts" do |t|
                t.integer "comments_count"
              end
              create_table "comments" do |t|
                t.bigint "post_id"
              end
              create_table "users" do |t|
                t.string "type"
              end
            end
          RUBY
          "app/controllers/dogs_controller.rb" =>
            "class DogsController < ApplicationController\n  def index\n    @dogs = Dog.all\n    @posts = Post.all\n" \
            "    @users = User.all\n    @admins = Admin.all\n  end\nend\n"
        })

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:missing_counter_cache].map { |f| f[:model] }).to contain_exactly("Dog", "Post")
        expect(result[:model_all_in_controllers].map { |f| f[:model] }).to contain_exactly("Dog", "Post", "User", "Admin")
      end
    end

    it "resolves Model.all through the controller's lexical nesting" do
      Dir.mktmpdir do |dir|
        write_files(dir, {
          "app/models/post.rb" => "class Post < ApplicationRecord\nend\n",
          "app/models/admin/post.rb" => "class Admin::Post < ApplicationRecord\nend\n",
          "app/controllers/admin/posts_controller.rb" =>
            "class Admin::PostsController < ApplicationController\n  def index\n    @posts = Post.all\n  end\nend\n",
          "app/controllers/admin/drafts_controller.rb" =>
            "module Admin\n  class DraftsController < ApplicationController\n    def index\n      @posts = Post.all\n    end\n  end\nend\n",
          "app/controllers/admin/rooted_controller.rb" =>
            "module Admin\n  class RootedController < ::ApplicationController\n    def index\n      @posts = Post.all\n    end\n  end\nend\n"
        })

        findings = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:model_all_in_controllers]

        expect(findings.map { |f| [ f[:controller], f[:model] ] }).to contain_exactly(
          [ "app/controllers/admin/posts_controller.rb", "Post" ],
          [ "app/controllers/admin/drafts_controller.rb", "Admin::Post" ],
          [ "app/controllers/admin/rooted_controller.rb", "Admin::Post" ]
        )
      end
    end

    it "reports no Model.all where a nearer class that is not a model takes the name" do
      Dir.mktmpdir do |dir|
        write_files(dir, {
          "app/models/post.rb" => "class Post < ApplicationRecord\nend\n",
          "app/services/shop/post.rb" => "module Shop\n  class Post\n  end\nend\n",
          "app/controllers/shop/posts_controller.rb" =>
            "module Shop\n  class PostsController < ApplicationController\n    def index\n      @posts = Post.all\n    end\n  end\nend\n"
        })

        expect(described_class.new(RailsAiContext::StaticApp.new(dir)).call[:model_all_in_controllers]).to be_empty
      end
    end

    it "lets a failure while scanning a controller for Model.all raise" do
      Dir.mktmpdir do |dir|
        write_files(dir, {
          "app/models/post.rb" => "class Post < ApplicationRecord\nend\n",
          "app/controllers/posts_controller.rb" =>
            "class PostsController < ApplicationController\n  def index\n    @posts = Post.all\n  end\nend\n"
        })
        introspector = described_class.new(RailsAiContext::StaticApp.new(dir))
        allow(introspector).to receive(:controller_nesting).and_raise(ArgumentError, "broken nesting")

        expect { introspector.call }.to raise_error(ArgumentError, "broken nesting")
      end
    end

    it "detects eager load candidates" do
      expect(result[:eager_load_candidates]).to be_an(Array)
    end

    it "builds a summary with counts" do
      expect(result[:summary]).to be_a(Hash)
      expect(result[:summary][:total_issues]).to be_an(Integer)
      expect(result[:summary][:model_all_in_controllers]).to be >= 1
    end
  end

  describe "N+1 risk level detection" do
    let(:controllers_dir) { File.join(Rails.root, "app/controllers") }
    let(:views_dir) { File.join(Rails.root, "app/views/n1_test") }
    let(:fixture_ctrl) { File.join(controllers_dir, "n1_test_controller.rb") }
    let(:fixture_view) { File.join(views_dir, "index.html.erb") }

    before do
      FileUtils.mkdir_p(views_dir)
    end

    after do
      FileUtils.rm_f(fixture_ctrl)
      FileUtils.rm_rf(views_dir)
    end

    def n1_risks
      introspector.call[:n_plus_one_risks].select { |r| r[:controller]&.include?("n1_test") }
    end

    context "high risk: collection query + view association access, no preloading" do
      before do
        File.write(fixture_ctrl, <<~RUBY)
          class N1TestController < ApplicationController
            def index
              @posts = Post.all
            end
          end
        RUBY
        File.write(fixture_view, <<~ERB)
          <% @posts.each do |post| %>
            <p><%= post.comments.count %></p>
          <% end %>
        ERB
      end

      it "detects high risk" do
        risks = n1_risks
        expect(risks).not_to be_empty
        risk = risks.find { |r| r[:association] == "comments" }
        expect(risk).not_to be_nil
        expect(risk[:risk]).to eq("high")
      end

      it "includes action name" do
        risk = n1_risks.find { |r| r[:association] == "comments" }
        expect(risk[:action]).to eq("index")
      end

      it "provides preloading suggestion" do
        risk = n1_risks.find { |r| r[:association] == "comments" }
        expect(risk[:suggestion]).to include("includes(:comments)")
        expect(risk[:suggestion]).to include("Post")
      end
    end

    context "medium risk: has preloading but not for target association" do
      before do
        File.write(fixture_ctrl, <<~RUBY)
          class N1TestController < ApplicationController
            def index
              @users = User.where(active: true).includes(:posts)
            end
          end
        RUBY
        File.write(fixture_view, <<~ERB)
          <% @users.each do |user| %>
            <p><%= user.comments.size %></p>
          <% end %>
        ERB
      end

      it "detects medium risk when wrong association is preloaded" do
        risks = n1_risks
        risk = risks.find { |r| r[:model] == "User" && r[:association] == "comments" }
        expect(risk).not_to be_nil
        expect(risk[:risk]).to eq("medium")
      end

      it "suggests adding to includes list" do
        risk = n1_risks.find { |r| r[:association] == "comments" }
        expect(risk[:suggestion]).to include("missing :comments")
      end
    end

    # `length` loads the comments; `size` would read Comment's counter_cache.
    context "low risk: association is already preloaded" do
      before do
        File.write(fixture_ctrl, <<~RUBY)
          class N1TestController < ApplicationController
            def index
              @posts = Post.all.includes(:comments)
            end
          end
        RUBY
        File.write(fixture_view, <<~ERB)
          <% @posts.each do |post| %>
            <p><%= post.comments.length %></p>
          <% end %>
        ERB
      end

      it "detects low risk when association is preloaded" do
        risks = n1_risks
        risk = risks.find { |r| r[:association] == "comments" }
        expect(risk).not_to be_nil
        expect(risk[:risk]).to eq("low")
      end

      it "says no action needed" do
        risk = n1_risks.find { |r| r[:association] == "comments" }
        expect(risk[:suggestion]).to include("no action needed")
      end
    end

    context "with multi-line query chain" do
      before do
        File.write(fixture_ctrl, <<~RUBY)
          class N1TestController < ApplicationController
            def index
              @posts = Post.where(published: true)
                          .order(created_at: :desc)
                          .includes(:comments)
            end
          end
        RUBY
        File.write(fixture_view, <<~ERB)
          <% @posts.each do |post| %>
            <p><%= post.comments.length %></p>
          <% end %>
        ERB
      end

      it "detects preloading in multi-line chain as low risk" do
        risk = n1_risks.find { |r| r[:association] == "comments" }
        expect(risk).not_to be_nil
        expect(risk[:risk]).to eq("low")
      end
    end

    context "with eager_load instead of includes" do
      before do
        File.write(fixture_ctrl, <<~RUBY)
          class N1TestController < ApplicationController
            def index
              @posts = Post.all.eager_load(:comments)
            end
          end
        RUBY
        File.write(fixture_view, <<~ERB)
          <% @posts.each do |post| %>
            <p><%= post.comments.length %></p>
          <% end %>
        ERB
      end

      it "recognizes eager_load as preloading" do
        risk = n1_risks.find { |r| r[:association] == "comments" }
        expect(risk).not_to be_nil
        expect(risk[:risk]).to eq("low")
      end
    end

    context "with loop in controller body (no view access)" do
      before do
        File.write(fixture_ctrl, <<~RUBY)
          class N1TestController < ApplicationController
            def index
              @posts = Post.all
              @posts.each do |post|
                post.comments.each { |c| logger.info(c.body) }
              end
            end
          end
        RUBY
      end

      it "detects N+1 from controller loop pattern" do
        risk = n1_risks.find { |r| r[:association] == "comments" }
        expect(risk).not_to be_nil
        expect(risk[:risk]).to eq("high")
      end
    end

    context "with no collection query" do
      before do
        File.write(fixture_ctrl, <<~RUBY)
          class N1TestController < ApplicationController
            def show
              @post = Post.find(1)
            end
          end
        RUBY
      end

      it "does not flag single-record loads" do
        expect(n1_risks).to be_empty
      end
    end

    context "with private method (not an action)" do
      before do
        File.write(fixture_ctrl, <<~RUBY)
          class N1TestController < ApplicationController
            def index
              render plain: "ok"
            end

            private

            def load_posts
              @posts = Post.all
            end
          end
        RUBY
        # Named after the private method, so the scan reaches this view only
        # if it takes load_posts for an action.
        File.write(File.join(views_dir, "load_posts.html.erb"), <<~ERB)
          <% @posts.each do |post| %>
            <p><%= post.comments.count %></p>
          <% end %>
        ERB
      end

      it "does not flag queries in private methods" do
        expect(n1_risks).to be_empty
      end
    end

    # An association counted as read when `.comments` appeared anywhere in any
    # view, an i18n key included, so a page that never touched one reported it.
    context "an association name in text the loop does not call" do
      before do
        File.write(fixture_ctrl, "class N1TestController < ApplicationController\n  def index\n    @posts = Post.all\n  end\nend\n")
        File.write(fixture_view, <<~ERB)
          <%= t("nav.comments") %>
          <% @posts.each do |post| %>
            <p><%= post.title %> <%= link_to "x", post_comments_path(post) %></p>
          <% end %>
        ERB
      end

      it "reports nothing" do
        expect(n1_risks).to be_empty
      end
    end

    context "a collection read through a record a before_action loads" do
      before do
        File.write(fixture_ctrl, <<~RUBY)
          class N1TestController < ApplicationController
            before_action :set_post, only: :show

            def show
              @comments = @post.comments.order(:id)
            end

            private

            def set_post
              @post = Post.find(params[:id])
            end
          end
        RUBY
        File.write(File.join(views_dir, "show.html.erb"), "<%= render partial: \"n1_test/comment\", collection: @comments %>\n")
        File.write(File.join(views_dir, "_comment.html.erb"), "<%= comment.user.name %> on <%= comment.post.title %>\n")
      end

      # comment.post is the inverse Rails sets on each record of @post.comments, so it runs no query.
      it "follows it into the partial, and leaves out the inverse of the association it came through" do
        expect(n1_risks.map { |r| r.values_at(:model, :association, :action, :view, :risk) })
          .to eq([ [ "Comment", "user", "show", "n1_test/_comment.html.erb", "high" ] ])
      end
    end

    context "a loop record handed to a partial as a local" do
      before do
        File.write(fixture_ctrl, "class N1TestController < ApplicationController\n  def index\n    @posts = Post.order(:id)\n  end\nend\n")
        File.write(fixture_view, "<% @posts.each do |post| %>\n  <%= render \"n1_test/row\", post: post %>\n<% end %>\n")
        File.write(File.join(views_dir, "_row.html.erb"), "<%= post.user.name %>\n")
      end

      it "is read in the partial" do
        expect(n1_risks).to contain_exactly(a_hash_including(model: "Post", association: "user", view: "n1_test/_row.html.erb"))
      end
    end

    context "a branch a literal local turns off" do
      before do
        File.write(fixture_ctrl, "class N1TestController < ApplicationController\n  def index\n    @posts = Post.all\n  end\nend\n")
        File.write(fixture_view, "<%= render partial: \"n1_test/card\", collection: @posts, as: :post, locals: { show_author: false } %>\n")
        File.write(File.join(views_dir, "_card.html.erb"), "<% if show_author %><%= post.user.name %><% end %>\n")
      end

      it "is not read" do
        expect(n1_risks).to be_empty
      end
    end

    context "an association counted in the loop" do
      before do
        File.write(fixture_ctrl, "class N1TestController < ApplicationController\n  def index\n    @posts = Post.includes(:comments)\n  end\nend\n")
        File.write(fixture_view, "<% @posts.each do |post| %><%= post.comments.count %><% end %>\n")
      end

      # `count` on an association always runs COUNT; `size` reads the preloaded records.
      it "is a query per record however it was preloaded" do
        risk = n1_risks.find { |r| r[:association] == "comments" }
        expect(risk).to include(risk: "high")
        expect(risk[:suggestion]).to include(".size")
      end
    end

    context "a jbuilder loop" do
      before do
        File.write(fixture_ctrl, "class N1TestController < ApplicationController\n  def index\n    @posts = Post.all\n  end\nend\n")
        File.write(File.join(views_dir, "index.json.jbuilder"), "json.array! @posts do |post|\n  json.author post.user.name\nend\n")
      end

      it "is read as Ruby" do
        expect(n1_risks).to contain_exactly(a_hash_including(model: "Post", association: "user", view: "n1_test/index.json.jbuilder"))
      end
    end

    # The blog's `post.comments.any?` drew a HIGH and advice to preload,
    # though Comment's counter_cache answers it with no query at all.
    context "a has_many sized in the loop" do
      before do
        File.write(fixture_ctrl, <<~RUBY)
          class N1TestController < ApplicationController
            def index
              @posts = Post.order(:id)
            end

            def show
              @users = User.order(:id)
            end
          end
        RUBY
        File.write(fixture_view, <<~ERB)
          <% @posts.each do |post| %>
            <%= post.comments.size %> <%= post.comments.any? %> <%= post.comments.empty? %> <%= post.comments.none? %>
          <% end %>
        ERB
        File.write(File.join(views_dir, "show.html.erb"), "<% @users.each do |user| %><%= user.posts.size %><% end %>\n")
      end

      it "reads the counter a belongs_to's counter_cache keeps, and queries where none is kept" do
        expect(n1_risks.map { |r| r.values_at(:model, :association, :action, :risk) }).to eq([ [ "User", "posts", "show", "high" ] ])
      end
    end

    # The blog's dashboard walks @posts in a partial it renders with no
    # locals, 13 queries the scan never saw.
    context "a partial rendered with no locals that walks the action's collection" do
      before do
        File.write(fixture_ctrl, "class N1TestController < ApplicationController\n  def index\n    @posts = Post.order(:id)\n  end\nend\n")
        File.write(fixture_view, "<%= render \"n1_test/list\" %>\n")
        File.write(File.join(views_dir, "_list.html.erb"), "<% @posts.each do |post| %><%= post.user.name %><% end %>\n")
      end

      it "is read in the partial" do
        expect(n1_risks).to contain_exactly(a_hash_including(model: "Post", association: "user", view: "n1_test/_list.html.erb", risk: "high"))
      end
    end
  end

  # The blog's `Post.with_author.recent` was a HIGH, its with_author scope
  # being `includes(:user)`.
  describe "a named scope in the loaded chain" do
    it "reads the scope's body, and the scopes it calls, as preloading" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers"))
        FileUtils.mkdir_p(File.join(dir, "app/views/feeds"))
        File.write(File.join(dir, "app/controllers/feeds_controller.rb"), <<~RUBY)
          class FeedsController < ApplicationController
            def index = @posts = Post.with_author.recent
            def show = @posts = Post.feed
            def edit = @posts = Post.recent
          end
        RUBY
        %w[index show edit].each do |action|
          File.write(File.join(dir, "app/views/feeds/#{action}.html.erb"), "<% @posts.each do |post| %><%= post.user.name %><% end %>\n")
        end
        models = {
          "Post" => { associations: [ { name: "user", type: "belongs_to" } ],
                      scopes: [ { name: "with_author", body: "includes(:user)" }, { name: "recent", body: "order(created_at: :desc)" },
                                { name: "feed", body: "with_author.recent" } ] },
          "User" => { associations: [ { name: "posts", type: "has_many" } ] }
        }

        risks = RailsAiContext::Introspectors::NPlusOneScan.new(dir, models, locales: nil).call

        expect(risks.to_h { |r| [ r[:action], r[:risk] ] }).to eq("index" => "low", "show" => "low", "edit" => "high")
      end
    end
  end

  # ActiveRecord 8.0 runs one users query per post for each of the first three.
  describe "an association named in the chain outside a preload call's own arguments" do
    it "is not read as preloaded" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers"))
        FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
        File.write(File.join(dir, "app/controllers/posts_controller.rb"), <<~RUBY)
          class PostsController < ApplicationController
            def index = @posts = Post.includes(:comments).where(user: current_user)
            def show = @posts = Post.includes(:comments).joins(:user)
            def edit = @posts = Post.includes(comments: :user)
            def feed = @posts = Post.preload(:comments, user: :profile)
          end
        RUBY
        %w[index show edit feed].each do |action|
          File.write(File.join(dir, "app/views/posts/#{action}.html.erb"), "<% @posts.each do |post| %><%= post.user.name %><% end %>\n")
        end
        models = {
          "Post" => { associations: [ { name: "user", type: "belongs_to" }, { name: "comments", type: "has_many" } ] },
          "Comment" => { associations: [ { name: "user", type: "belongs_to" } ] },
          "User" => { associations: [ { name: "posts", type: "has_many" } ] }
        }

        risks = RailsAiContext::Introspectors::NPlusOneScan.new(dir, models, locales: nil).call

        expect(risks.to_h { |r| [ r[:action], r[:risk] ] }).to eq("index" => "medium", "show" => "medium", "edit" => "medium", "feed" => "low")
      end
    end
  end

  describe "a collection render of a model whose to_partial_path is computed" do
    it "keeps the risks the controller's actions have" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/models"))
        FileUtils.mkdir_p(File.join(dir, "app/controllers"))
        FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
        File.write(File.join(dir, "app/models/comment.rb"),
                   "class Comment < ApplicationRecord\n  belongs_to :post\n\n  def to_partial_path\n    \"comments/\#{kind}\"\n  end\nend\n")
        File.write(File.join(dir, "app/controllers/posts_controller.rb"), <<~RUBY)
          class PostsController < ApplicationController
            def index
              @posts = Post.all
              @comments = Comment.all
            end

            def feed
              @posts = Post.all
            end
          end
        RUBY
        loop = "<% @posts.each do |post| %>\n  <%= post.user.name %>\n<% end %>\n"
        File.write(File.join(dir, "app/views/posts/index.html.erb"), "<%= render @comments %>\n#{loop}")
        File.write(File.join(dir, "app/views/posts/feed.html.erb"), loop)
        models = {
          "Post" => { associations: [ { name: "user", type: "belongs_to" }, { name: "comments", type: "has_many" } ] },
          "Comment" => { associations: [ { name: "post", type: "belongs_to" } ] },
          "User" => { associations: [] }
        }

        risks = RailsAiContext::Introspectors::NPlusOneScan.new(dir, models, locales: nil).call

        expect(risks.map { |r| r.values_at(:model, :association, :action, :view, :risk) }).to contain_exactly(
          [ "Post", "user", "index", "posts/index.html.erb", "high" ],
          [ "Post", "user", "feed", "posts/feed.html.erb", "high" ]
        )
      end
    end
  end

  # ActionView::AbstractRenderer#partial_path: the controller's namespace prefixes the record's partial whether or
  # not that file exists, and prefix_partial_path_with_controller_namespace = false turns the prefix off.
  describe "a bare render of records from a namespaced controller" do
    def risks_for(setting: nil, admin_partial: true)
      Dir.mktmpdir do |dir|
        %w[app/models app/controllers/admin app/views/admin/posts app/views/comments app/views/admin/comments config].each do |sub|
          FileUtils.mkdir_p(File.join(dir, sub))
        end
        File.write(File.join(dir, "config/application.rb"),
                   "module Shop\n  class Application < Rails::Application\n#{setting}  end\nend\n")
        File.write(File.join(dir, "app/models/comment.rb"), "class Comment < ApplicationRecord\nend\n")
        File.write(File.join(dir, "app/controllers/admin/posts_controller.rb"),
                   "module Admin\n  class PostsController < ApplicationController\n    def index\n      @comments = Comment.all\n    end\n  end\nend\n")
        File.write(File.join(dir, "app/views/admin/posts/index.html.erb"), "<%= render @comments %>\n")
        File.write(File.join(dir, "app/views/comments/_comment.html.erb"), "<%= comment.user.name %>\n")
        File.write(File.join(dir, "app/views/admin/comments/_comment.html.erb"), "<%= comment.post.title %>\n") if admin_partial
        models = { "Comment" => { associations: [ { name: "user", type: "belongs_to" }, { name: "post", type: "belongs_to" } ] } }

        RailsAiContext::Introspectors::NPlusOneScan.new(dir, models, locales: nil).call.map { |r| r.values_at(:association, :view) }
      end
    end

    it "walks the namespaced partial Rails renders" do
      expect(risks_for).to eq([ [ "post", "admin/comments/_comment.html.erb" ] ])
    end

    it "walks the model's own partial when the app turns the prefix off" do
      off = "    config.action_view.prefix_partial_path_with_controller_namespace = false\n"

      expect(risks_for(setting: off)).to eq([ [ "user", "comments/_comment.html.erb" ] ])
    end

    it "walks no partial when the namespaced one is missing, as Rails raises for it" do
      expect(risks_for(admin_partial: false)).to eq([])
    end
  end

  describe "a preload call written without parentheses" do
    it "is read as a preload, as Ruby reads it" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers"))
        FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
        File.write(File.join(dir, "app/controllers/posts_controller.rb"), <<~RUBY)
          class PostsController < ApplicationController
            def index
              @posts = Post.includes :user
            end

            def feed
              @posts = Post.recent
            end
          end
        RUBY
        %w[index feed].each do |action|
          File.write(File.join(dir, "app/views/posts/#{action}.html.erb"), "<% @posts.each do |post| %><%= post.user.name %><% end %>\n")
        end
        models = { "Post" => { associations: [ { name: "user", type: "belongs_to" } ], scopes: [ { name: "recent", body: "preload :user" } ] } }

        risks = RailsAiContext::Introspectors::NPlusOneScan.new(dir, models, locales: nil).call

        expect(risks.to_h { |r| [ r[:action], r[:risk] ] }).to eq("index" => "low", "feed" => "low")
      end
    end
  end

  # The shared parse store holds files every introspector reuses; a scan's action bodies,
  # template code and preload chains would evict them.
  describe "the scan and the shared parse cache" do
    def cache_size_after_scan(actions)
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers"))
        FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
        File.write(File.join(dir, "app/controllers/posts_controller.rb"),
                   "class PostsController < ApplicationController\n#{actions.map { |a| "  def #{a} = @posts = Post.includes(:user).where(n: #{a.size})\n" }.join}end\n")
        actions.each { |a| File.write(File.join(dir, "app/views/posts/#{a}.html.erb"), "<% @posts.each do |post| %><%= post.user.name %><%= '#{a}' %><% end %>\n") }
        models = { "Post" => { associations: [ { name: "user", type: "belongs_to" } ] } }

        RailsAiContext::AstCache.clear
        expect(RailsAiContext::Introspectors::NPlusOneScan.new(dir, models, locales: nil).call.size).to eq(actions.size)
        RailsAiContext::AstCache.size
      end
    end

    it "adds no entry per action" do
      expect(cache_size_after_scan(%w[a1 a22 a333 a4444 a55555 a666666])).to eq(cache_size_after_scan(%w[index]))
    end
  end

  describe "NPlusOneScan.controller_actions" do
    it "extracts public actions only" do
      source = <<~RUBY
        class FooController < ApplicationController
          def index
            @items = []
          end

          def show
            @item = nil
          end

          private

          def set_item
            @item = nil
          end
        end
      RUBY
      actions = RailsAiContext::Introspectors::NPlusOneScan.controller_actions(source)
      expect(actions.keys).to contain_exactly("index", "show")
      expect(actions).not_to have_key("set_item")
    end

    it "captures full action body" do
      source = <<~RUBY
        class FooController < ApplicationController
          def index
            @posts = Post.all
            respond_to do |format|
              format.html
            end
          end
        end
      RUBY
      actions = RailsAiContext::Introspectors::NPlusOneScan.controller_actions(source)
      expect(actions["index"]).to include("Post.all")
      expect(actions["index"]).to include("respond_to")
    end

    it "ignores methods defined in a class nested inside the controller" do
      source = <<~RUBY
        class FooController < ApplicationController
          class Helper
            def build
              @things = Thing.all
            end
          end

          def index
            @items = []
          end
        end
      RUBY
      actions = RailsAiContext::Introspectors::NPlusOneScan.controller_actions(source)
      expect(actions.keys).to contain_exactly("index")
    end

    it "takes the action's own body when a nested class defines the same name first" do
      source = <<~RUBY
        class FooController < ApplicationController
          class Decorator
            def index
              @nothing = 1
            end
          end

          def index
            @posts = Post.all
          end
        end
      RUBY
      actions = RailsAiContext::Introspectors::NPlusOneScan.controller_actions(source)
      expect(actions["index"]).to include("Post.all")
      expect(actions["index"]).not_to include("@nothing")
    end

    it "keeps a one-line private def out of the preceding action" do
      source = <<~RUBY
        class FooController < ApplicationController
          def index
            @posts = Post.all
          end

          private def set_post = @post = Post.where(id: params[:id])
        end
      RUBY
      actions = RailsAiContext::Introspectors::NPlusOneScan.controller_actions(source)
      expect(actions.keys).to contain_exactly("index")
      expect(actions["index"]).not_to include("Post.where")
    end
  end

  describe "models and controllers across every source directory" do
    it "reads a pack's model and controller" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "packs", "billing", "app", "models"))
        FileUtils.mkdir_p(File.join(dir, "packs", "billing", "app", "controllers"))
        File.write(File.join(dir, "packs", "billing", "app", "models", "invoice.rb"),
                   "class Invoice < ApplicationRecord\n  has_many :lines\n  has_many :payments\nend\n")
        File.write(File.join(dir, "packs", "billing", "app", "controllers", "invoices_controller.rb"),
                   "class InvoicesController < ApplicationController\n  def index\n    @invoices = Invoice.all\n  end\nend\n")

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call
        expect(result[:eager_load_candidates].map { |c| c[:model] }).to eq([ "Invoice" ])
        expect(result[:model_all_in_controllers].map { |f| f[:controller] })
          .to eq([ "packs/billing/app/controllers/invoices_controller.rb" ])
      end
    end
  end

  # Three separate walks asked app/models for answers two of them could read
  # off the first, and the AST cache holds 500 entries, so a 3,000-model app
  # re-parsed every model twice for nothing.
  describe "model walk cost" do
    it "parses a model once" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/models"))
        File.write(File.join(dir, "app/models/post.rb"), <<~RUBY)
          class Post < ApplicationRecord
            has_many :comments
            has_many :tags
          end
        RUBY

        walks = 0
        allow(RailsAiContext::Introspectors::SourceIntrospector)
          .to receive(:walk_source).and_wrap_original do |original, source, *rest|
          walks += 1 if source.to_s.include?("class Post")
          original.call(source, *rest)
        end

        # The run's models section, as the introspection loop hands it over.
        introspector = described_class.new(RailsAiContext::StaticApp.new(dir))
        introspector.context = { models: { "Post" => { table_name: "posts", associations: [] } } }
        introspector.call

        expect(walks).to eq(1)
      end
    end
  end

  # `belongs_to owner_name` classifies to `OwnerName`, and an app that happens
  # to have that model got a row pointing at the wrong one.
  describe "#association_model with a computed name" do
    let(:introspector) { described_class.new(RailsAiContext::StaticApp.new(Dir.pwd)) }
    let(:models) { [ { name: "OwnerName" }, { name: "Token::API" } ] }

    it "matches no model on a name it cannot read" do
      assoc = { name: "owner_name", computed_name: true, options: {} }

      expect(introspector.send(:association_model, models, assoc, "Account")).to be_nil
    end

    it "still matches the class a computed name declares" do
      assoc = { name: "owner_name", computed_name: true, options: { class_name: "::Token::API" } }

      expect(introspector.send(:association_model, models, assoc, "Account")).to eq(name: "Token::API")
    end

    # `has_many :payments` in Shop::Order is Shop::Payment, as the graph reads it.
    it "resolves from the owner's namespace, as every other reader does" do
      models = [ { name: "Payment" }, { name: "Shop::Payment" } ]
      assoc = { name: "payments", options: {} }

      expect(introspector.send(:association_model, models, assoc, "Shop::Order")).to eq(name: "Shop::Payment")
    end
  end

  describe "#detect_missing_fk_indexes" do
    it "writes an add_index suggestion that is valid Ruby for a table or column with an odd name" do
      Dir.mktmpdir do |dir|
        introspector = described_class.new(RailsAiContext::StaticApp.new(dir))
        introspector.context = { models: {} }
        tables = { 'q"t' => { columns: [ { name: "mt_id" } ], indexes: [] }, "my-table" => { columns: [ { name: "ref_id" }, { name: "owner_type" }, { name: "owner_id" } ], indexes: [] } }

        keys = [ { from: 'q"t', column: "mt_id" }, { from: "my-table", column: "ref_id" }, { from: "my-table", column: "owner_id" } ]
        suggestions = introspector.send(:detect_missing_fk_indexes, tables, [], keys).map { |finding| finding[:suggestion] }

        expect(suggestions).to include('add_index :"q\\"t", :mt_id', 'add_index :"my-table", :ref_id', 'add_index :"my-table", [:owner_type, :owner_id]')
        suggestions.each { |code| expect { RubyVM::InstructionSequence.compile(code) }.not_to raise_error }
      end
    end
  end

  # Each database's dump holds its own tables; a database whose tables were not read is named.
  describe "an app with more than one database" do
    let(:database_yml) do
      <<~YAML
        #{RailsAiContext.environment_name}:
          primary:
            adapter: postgresql
          analytics:
            adapter: postgresql
          archive:
            adapter: postgresql
            schema_dump: false
          legacy:
            adapter: mysql2
            database_tasks: false
          quiet:
            adapter: mysql2
            database_tasks:
          computed:
            adapter: postgresql
            schema_dump: <%= ENV.fetch("COMPUTED_DUMP") %>
          outside:
            adapter: postgresql
            schema_dump: ../../elsewhere.rb
          reporting:
            adapter: postgresql
      YAML
    end

    it "checks each database's tables and names the ones it did not read" do
      Dir.mktmpdir do |dir|
        write_files(dir, { "config/database.yml" => database_yml,
          "app/models/user.rb" => "class User < ApplicationRecord\n  has_many :page_views\nend\n",
          "app/models/page_view.rb" => "class PageView < ApplicationRecord\nend\n",
          "db/schema.rb" => "ActiveRecord::Schema[8.0].define(version: 1) do\n  create_table \"users\" do |t|\n  end\nend\n",
          "db/analytics_schema.rb" => "ActiveRecord::Schema[8.0].define(version: 1) do\n  create_table \"page_views\" do |t|\n    t.bigint \"user_id\"\n  end\nend\n" })

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:missing_fk_indexes]).to eq([ { table: "page_views", column: "user_id", database: "analytics",
                                                      suggestion: "add_index :page_views, :user_id" } ])
        expect(result[:unchecked_databases]).to eq([
          { name: "archive", reason: "its database.yml entry turns `schema_dump` off, so Rails writes it no dump" },
          { name: "legacy", reason: "its database.yml entry turns `database_tasks` off, so Rails writes it no dump" },
          { name: "quiet", reason: "its database.yml entry turns `database_tasks` off, so Rails writes it no dump" },
          { name: "computed", reason: "`schema_dump` in its database.yml entry names no file to read" },
          { name: "outside", reason: "`schema_dump` in its database.yml entry names no file to read" },
          { name: "reporting", reason: "db/reporting_schema.rb is not on disk" }
        ])
      end
    end
  end

  # SchemaReader.for reads the migrations of an app with no dump; the key its remove_foreign_key picked on MySQL is a guess
  # where MariaDB lists another first.
  describe "a replayed schema that assumed MySQL's key order" do
    def result_for(adapter, server: nil)
      allow(RailsAiContext::DatabaseFamily).to receive(:established_mysql_server).and_return(server)
      Dir.mktmpdir do |dir|
        write_files(dir, { "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: #{adapter}\n  database: app\n",
          "app/models/post.rb" => "class Post < ApplicationRecord\nend\n",
          "db/migrate/20240101000000_create_posts.rb" =>
            "class CreatePosts < ActiveRecord::Migration[8.0]\n  def change\n    create_table :users\n    create_table :posts do |t|\n      t.bigint :user_id\n" \
            "      t.bigint :editor_id\n    end\n    add_foreign_key :posts, :users, name: \"fk_a\"\n    " \
            "add_foreign_key :posts, :users, column: :editor_id, name: \"fkb\"\n    remove_foreign_key :posts, :users\n  end\nend\n" })
        described_class.new(RailsAiContext::StaticApp.new(dir)).call
      end
    end

    it "says so, and only where MariaDB would remove another key" do
      expect(result_for("mysql2")[:assumed_key_order]).to eq("1 table whose remove_foreign_key with no column took the key MySQL lists first (assuming MySQL; MariaDB lists another first)")
      expect(result_for("mysql2", server: :mariadb)).not_to have_key(:assumed_key_order)
      expect(result_for("postgresql")).not_to have_key(:assumed_key_order)
    end
  end
end
