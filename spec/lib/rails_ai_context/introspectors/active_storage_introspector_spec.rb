# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::ActiveStorageIntrospector do
  let(:introspector) { described_class.new(Rails.application) }

  describe "#call" do
    subject(:result) { introspector.call }

    it "does not return an error" do
      expect(result).not_to have_key(:error)
    end

    context "with attachment macros in model source" do
      let(:fixture_model) { File.join(Rails.root, "app/models/profile.rb") }

      before do
        File.write(fixture_model, <<~RUBY)
          class Profile < ApplicationRecord
            has_one_attached :avatar
            has_many_attached :documents
          end
        RUBY
      end

      after { FileUtils.rm_f(fixture_model) }

      it "detects has_one_attached" do
        avatars = result[:attachments].select { |a| a[:name] == "avatar" }
        expect(avatars.size).to eq(1)
        expect(avatars.first[:type]).to eq("has_one_attached")
        expect(avatars.first[:model]).to eq("Profile")
      end

      it "detects has_many_attached" do
        docs = result[:attachments].select { |a| a[:name] == "documents" }
        expect(docs.size).to eq(1)
        expect(docs.first[:type]).to eq("has_many_attached")
      end
    end

    context "when the model walk raises" do
      let(:fixture_model) { File.join(Rails.root, "app/models/broken.rb") }

      before do
        File.write(fixture_model, "class Broken < ApplicationRecord\nend\n")
        allow(RailsAiContext::Introspectors::SourceIntrospector).to receive(:walk_source).and_raise(ArgumentError, "boom")
      end

      after { FileUtils.rm_f(fixture_model) }

      it "scans app/models once and reports the three keys empty" do
        expect(RailsAiContext::Introspectors::SourceScan).to receive(:classes).once.and_call_original

        expect(result).to include(attachments: [], validations: [], variants: [])
      end
    end

    context "with attachment validations in model source" do
      let(:fixture_model) { File.join(Rails.root, "app/models/upload.rb") }

      before do
        File.write(fixture_model, <<~RUBY)
          class Upload < ApplicationRecord
            has_one_attached :avatar
            validates :avatar, content_type: [ "image/png" ], size: { less_than: 5.megabytes }
          end
        RUBY
      end

      after { FileUtils.rm_f(fixture_model) }

      it "reports the content type and size rules" do
        expect(result[:validations]).to include(
          { model: "Upload", attachment: "avatar", type: "content_type" },
          { model: "Upload", attachment: "avatar", type: "size" }
        )
      end
    end

    context "with variants defined in model source" do
      let(:fixture_model) { File.join(Rails.root, "app/models/document.rb") }

      before do
        File.write(fixture_model, <<~RUBY)
          class Document < ApplicationRecord
            has_one_attached :file
            has_many_attached :images

            def thumbnail
              file.variant(:thumb, resize_to_limit: [100, 100])
            end
          end
        RUBY
      end

      after { FileUtils.rm_f(fixture_model) }

      it "detects variant names via AST" do
        variants = result[:variants]
        expect(variants).to include(a_hash_including(model: "Document", name: "thumb"))
      end

      it "detects both attachment types via AST" do
        attachments = result[:attachments].select { |a| a[:model] == "Document" }
        types = attachments.map { |a| a[:type] }
        expect(types).to include("has_one_attached", "has_many_attached")
      end
    end

    it "extracts storage services from config" do
      expect(result[:storage_services]).to include("local")
      expect(result[:storage_services]).to include("test")
    end

    it "returns false for direct_upload when none present" do
      expect(result[:direct_upload]).to be false
    end

    # spec_helper boots Combustion without :active_storage.
    it "returns installed as false when ActiveStorage is not loaded" do
      expect(result[:installed]).to be false
    end
  end

  describe "attachments across every model directory" do
    it "finds a pack model's attachment and names a namespaced model by its declared name" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models", "admin"))
        FileUtils.mkdir_p(File.join(dir, "packs", "billing", "app", "models"))
        File.write(File.join(dir, "app", "models", "admin", "profile.rb"),
                   "class Admin::Profile < ApplicationRecord\n  has_one_attached :avatar\nend\n")
        File.write(File.join(dir, "packs", "billing", "app", "models", "invoice.rb"),
                   "class Invoice < ApplicationRecord\n  has_many_attached :receipts\nend\n")

        attachments = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:attachments]
        expect(attachments.map { |a| a[:model] }).to contain_exactly("Admin::Profile", "Invoice")
      end
    end

    it "finds, booted, the attachment of a model outside app/models whose base a gem or initializer defines" do
      domain = Rails.root.join("app", "zz_vendor_domain")
      FileUtils.mkdir_p(domain)
      File.write(domain.join("zz_scan.rb"), "class ZzScan < ZzVendorBase::Record\n  has_one_attached :page\nend\n")
      allow(RailsAiContext::PathResolver).to receive(:extra_model_roots).and_return([ domain.to_s ])
      stub_const("ZzVendorBase::Record", Class.new(ActiveRecord::Base) { self.abstract_class = true })

      attachments = described_class.new(Rails.application).call[:attachments]

      expect(attachments).to include({ model: "ZzScan", name: "page", type: "has_one_attached" })
    ensure
      FileUtils.rm_rf(domain)
    end

    it "finds the attachment of a model whose file only assigns Class.new(ApplicationRecord)" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "widget.rb"),
                   "Widget = Class.new(ApplicationRecord) do\n  has_one_attached :photo\nend\n")

        attachments = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:attachments]
        expect(attachments).to eq([ { model: "Widget", name: "photo", type: "has_one_attached" } ])
      end
    end

    it "files a nested class's attachment and attachment rules under that class, not the outer model" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "post.rb"), <<~RUBY)
          class Post < ApplicationRecord
            has_one_attached :cover
            class Revision < ApplicationRecord
              has_one_attached :snapshot
              validates :snapshot, content_type: [ "image/png" ]
            end
            has_many_attached :files
          end
        RUBY

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call
        expect(result[:attachments].map { |a| [ a[:model], a[:name] ] }).to eq([ %w[Post cover], %w[Post files], %w[Post::Revision snapshot] ])
        expect(result[:validations]).to eq([ { model: "Post::Revision", attachment: "snapshot", type: "content_type" } ])
      end
    end

    it "files a nested class's variants under that class, not the outer model" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "post.rb"), <<~RUBY)
          class Post < ApplicationRecord
            has_one_attached :cover do |attachable|
              attachable.variant :wide, resize_to_limit: [ 1200, 600 ]
            end
            class Revision < ApplicationRecord
              has_one_attached :snapshot do |attachable|
                attachable.variant :thumb, resize_to_limit: [ 100, 100 ]
              end
            end
            def banner = cover.variant(:banner)
          end
        RUBY

        variants = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:variants]
        expect(variants).to eq([ { model: "Post", name: "wide" }, { model: "Post", name: "banner" }, { model: "Post::Revision", name: "thumb" } ])
      end
    end

    it "finds the attachment of a model outside app/models that model_details lists" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "domain"))
        File.write(File.join(dir, "app", "domain", "receipt.rb"), "class Receipt < ApplicationRecord\n  has_one_attached :scan\nend\n")

        attachments = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:attachments]
        expect(attachments).to eq([ { model: "Receipt", name: "scan", type: "has_one_attached" } ])
      end
    end
  end
end
