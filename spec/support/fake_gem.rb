# frozen_string_literal: true

# A gem the app bundles, as Ruby sees it once Bundler has activated it: a folder
# outside the app that Gem.loaded_specs names as `name` 1.0.
module FakeGem
  # Writes `files` (path in the gem => source) and yields the gem's folder.
  # Ruby files are loaded unless `load:` is false; `constants` are the
  # top-level constants they define, removed afterwards.
  def with_fake_gem(files = {}, load: true, constants: [], name: "fake_gem")
    Dir.mktmpdir do |dir|
      files.each do |relative, source|
        path = File.join(dir, relative)
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, source)
        Kernel.load(path) if load && relative.end_with?(".rb")
      end
      spec = double("#{name} spec", full_gem_path: dir, name: name, version: Gem::Version.new("1.0"),
                    full_name: "#{name}-1.0", default_gem?: false, source: nil)
      allow(Gem).to receive(:loaded_specs).and_return(Gem.loaded_specs.merge(name => spec))
      yield dir
    ensure
      constants.each { |name| Object.send(:remove_const, name) if Object.const_defined?(name, false) }
    end
  end
end

RSpec.configure { |config| config.include FakeGem }
