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
          puts "Created #{name}, with one module: #{name}/app/passes.rb.",
               "Next: cd #{name}, then bundle install, then bundle exec rake test."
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
