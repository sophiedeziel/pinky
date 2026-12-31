# frozen_string_literal: true

require "fileutils"

module Pinky
  module Internal
    module CLI
      # `pnk new NAME`: creates an app in a new folder, by copying `template/`.
      module New
        TEMPLATE = File.expand_path("../../../../template", __dir__.to_s)
        NAME = /\A[a-z][a-z\d_-]*\z/i
        private_constant :TEMPLATE, :NAME

        def self.run(arguments)
          name, *rest = arguments
          raise Failure.new("pnk new takes one name.", "write pnk new NAME, such as pnk new ferry.") if name.nil? || rest.any?
          unless name.match?(NAME)
            raise Failure.new("#{name.inspect} can't name an app.", "use letters, digits, - and _, and start with a letter.")
          end

          create(name)
          puts "Created #{name}, with one module: #{name}/app/passes.rb.", "Installing its gems, with bundle install."
          install(name)
          puts "Installed the gems of #{name}.", "Next: cd #{name}, then bundle exec rake test."
        end

        def self.create(name)
          Dir.mkdir(name)
          FileUtils.cp_r("#{TEMPLATE}/.", name)
          File.write("#{name}/Gemfile", gemfile)
        rescue Errno::EEXIST
          raise Failure.new("#{name} exists already.", "choose another name, or remove it first.")
        rescue SystemCallError => e
          raise Failure.new("#{name} can't be created: #{e.message}.", "correct that, remove #{name} if it is there, and try again.")
        end
        private_class_method :create

        # With the app's own Gemfile. Under bundle exec, Bundler's variables name the Gemfile of whoever started pnk, so the
        # install gets the environment from before Bundler, and the Gemfile by its full path. A failed install leaves the app.
        def self.install(name)
          env = { "BUNDLE_GEMFILE" => File.expand_path("#{name}/Gemfile") }
          $stdout.flush
          pid = outside_bundler { Kernel.spawn(env, "bundle", "install", "--quiet", chdir: name) }
          status = Process.wait2(pid).last
          return if status.success?

          ended = status.exitstatus ? "with exit code #{status.exitstatus}" : "by a signal"
          raise Failure.new("bundle install ended #{ended}, so #{name} has no gems yet. The app is there.",
                            "correct what bundle install said, then cd #{name}, then bundle install, then bundle exec rake test.")
        rescue SystemCallError => e
          raise Failure.new("bundle install can't start: #{e.message}. #{name} has no gems yet. The app is there.",
                            "install Bundler with gem install bundler, then cd #{name}, then bundle install, then bundle exec rake test.")
        end
        private_class_method :install

        def self.outside_bundler(&)
          defined?(Bundler) ? Bundler.with_original_env(&) : yield
        end
        private_class_method :outside_bundler

        # RFC 0005's block, at the version of this pnk. A version that isn't released has no tag, so it follows main.
        def self.gemfile
          version = Gem::Version.new(VERSION).prerelease? ? 'branch: "main"' : "tag: \"v#{VERSION}\""
          <<~RUBY
            # frozen_string_literal: true

            source "https://rubygems.org"

            git "https://github.com/sophiedeziel/pinky.git", #{version} do
              gem "pinky-core"
              gem "pinky-cli", group: :development, require: false
            end

            gem "minitest"
            gem "rake"
          RUBY
        end
        private_class_method :gemfile
      end
    end
  end
end
