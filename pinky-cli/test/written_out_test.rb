# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

# Which constants have their value in the contract file (RFC 0022): those whose value the text of a file under app/ gives.
class WrittenOutTest < Minitest::Test
  LIB = File.expand_path("../..", __dir__)
  CODE = <<~'RUBY'
    module Shared
      MOST = 9
      KEY = ENV["K"]
      module Deep; FAR = 4; end
    end
    module M
      module Mixed; WITHIN = 6; end
      include Mixed
      YES_NUMBER = 5
      YES_MATH = (1 << 53) - 1
      YES_LIST = [YES_NUMBER, 2, "x"].freeze
      YES_NESTED = [[1, 2], %w[a b]]
      YES_TEXT = "text"
      YES_PIECES = "a" "b"
      YES_HEREDOC = <<~TEXT
        one
        two
      TEXT
      YES_OTHER = Shared::MOST * 2
      YES_TOP = ::Shared::Deep::FAR
      YES_INCLUDED = WITHIN
      YES_SIGN = -YES_NUMBER
      YES_RATIO = 1/3r
      Shared = 1
      class Inner
        YES_AROUND = YES_NUMBER + 1
      end

      NO_ENV = ENV["K"]
      NO_NAMED = NO_ENV
      NO_IN_LIST = [1, NO_ENV]
      NO_ELSEWHERE = ::Shared::KEY
      NO_INSERTED = "x#{ENV["K"]}"
      NO_INSERTED_NOTHING = "x#{ENV["UNSET"]}"
      NO_TEXT_CHANGED = +""
      NO_TEXT_CHANGED << ENV["K"]
      NO_UNARY_TEXT = -"a"
      NO_LIST_CHANGED = []
      NO_LIST_CHANGED << ENV["K"]
      NO_INNER_CHANGED = [["a"]]
      NO_INNER_CHANGED[0] << ENV["K"]
      NO_LIBRARY = Float::MAX
      NO_METHOD = "abc".size
      NO_CONDITION = ENV["K"] ? 1 : 2
      NO_UNDER_IF = 1 if ENV["K"]
      local = 1
      NO_LOCAL = local
      const_set(:NO_SET, ENV["K"])
      NO_FILE = __FILE__
      NO_OR ||= ENV["K"]
      NO_BLOCK = begin; ENV["K"]; end
      NO_TWO, NO_AT_ONCE = ENV["K"], 2
      class_eval("NO_EVAL = ENV['K']", __FILE__, 3)
      NO_OUTSIDE = Outside::KEY
      NO_NOTHING = nil
      NO_SYMBOL = :a
      NO_RANGE = 1..2
    end
  RUBY

  # In a program of its own, since it defines constants. `files` are by their paths, the last one read first.
  def values(files, home: "M", env: {})
    Dir.mktmpdir do |folder|
      files.each do |path, text|
        FileUtils.mkdir_p(File.dirname("#{folder}/#{path}"))
        File.write("#{folder}/#{path}", text)
      end
      out, err, status = Open3.capture3({ "K" => "sk_live", **env }, RbConfig.ruby, "-W0", "-I#{LIB}/pinky-core/lib", "-I#{LIB}/pinky-cli/lib", "-e", <<~'RUBY', *files.keys.reverse, home, chdir: folder)
        require "pinky-cli"
        *files, home = ARGV
        files.each { |file| require "./#{file}" }
        kind = Pinky::Internal::Contract::WrittenOut
        written = kind.new(".")
        mod = Object.const_get(home)
        if ENV["LAST_FIRST"]
          mod.constants(false).sort.reverse.each { |name| written.value(mod, name) }
        end
        [mod, *mod.constants(false).map { |name| mod.const_get(name) }.grep(Class)].each do |one|
          one.constants(false).each do |name|
            value = written.value(one, name)
            puts JSON.generate([name, kind::NOT.equal?(value) ? "NOT" : value.inspect])
          end
        end
      RUBY
      assert status.success?, err
      out.lines.to_h { |line| JSON.parse(line) }
    end
  end

  def test_a_value_is_read_from_the_code_or_not_at_all
    found = values({ "app/m.rb" => CODE, "config/secrets.rb" => "module Outside; KEY = 'sk_live'; end" })
    out, = found.partition { |name, _| name.start_with?("YES_") }

    assert_equal({ "YES_NUMBER" => "5", "YES_MATH" => "9007199254740991", "YES_LIST" => '[5, 2, "x"]', "YES_NESTED" => '[[1, 2], ["a", "b"]]',
                   "YES_TEXT" => '"text"', "YES_PIECES" => '"ab"', "YES_HEREDOC" => '"one\ntwo\n"', "YES_TOP" => "4", "YES_INCLUDED" => "6",
                   "YES_SIGN" => "-5", "YES_RATIO" => "(1/3)", "YES_AROUND" => "6" }, out.to_h.except("YES_OTHER"))
    no = found.select { |name, _| name.start_with?("NO_") }
    assert_equal 26, no.size
    assert_equal ["NOT"], no.values.uniq, no.reject { |_, value| value == "NOT" }.inspect
    refute_match(/sk_live/, found.to_s)
  end

  # `Shared` is another constant by the time the check looks, so the code no longer says what the program has.
  def test_a_name_that_now_means_something_else_gives_no_value
    assert_equal "NOT", values({ "app/m.rb" => CODE, "config/secrets.rb" => "module Outside; KEY = 'sk_live'; end" }).fetch("YES_OTHER")
  end

  def test_only_a_file_under_app_counts
    code = "module M\n  MOST = 5\nend\n"

    assert_equal({ "MOST" => "5" }, values({ "app/m.rb" => code }))
    assert_equal({ "MOST" => "NOT" }, values({ "lib/m.rb" => code }))
    assert_equal({ "MOST" => "NOT" }, values({ "application/m.rb" => code }))
  end

  # Counted, since a clock depends on the machine: without a memory, 40 of these take 2 ** 40 readings.
  def test_a_constant_that_many_others_name_is_worked_out_once
    chain = "module M\n  X0 = 1\n#{(1..40).map { |at| "  X#{at} = X#{at - 1} + X#{at - 1}\n" }.join}  Y1 = Z\n  Y2 = [Y1, Y1]\nend\n"
    count = <<~'RUBY'
      module Z; end
      require "pinky-cli"
      Pinky::Internal::Contract::WrittenOut.prepend(Module.new do
        def assigned(home, name)
          ($read ||= Hash.new(0))[name] += 1
          $read[name] > 1 ? abort("#{name} is worked out twice") : super
        end
      end)
    RUBY
    found = values({ "app/m.rb" => chain, "count.rb" => count })

    assert_equal (2**40).to_s, found.fetch("X40")
    assert_equal %w[NOT NOT], found.values_at("Y1", "Y2")
  end

  # Ruby can end with constants that name each other. Whichever is asked first, neither these nor what needs them has a value,
  # and one beside them keeps its own.
  def test_constants_that_name_each_other_have_no_value_and_spoil_no_other
    code = "module M\n  A = 1\n  B = A\n  D = A\n  remove_const(:A)\n  A = B\n  C = [A, 2]\n  E = 3\n  F = [E, E]\nend\n"
    expected = { "A" => "NOT", "B" => "NOT", "C" => "NOT", "D" => "NOT", "E" => "3", "F" => "[3, 3]" }

    [{}, { "LAST_FIRST" => "1" }].each { |env| assert_equal expected, values({ "app/m.rb" => code }, env:) }
  end

  # Two on one line: which of them Ruby kept isn't in the text.
  def test_a_line_that_assigns_it_twice_gives_no_value
    assert_equal({ "A" => "NOT" }, values({ "app/m.rb" => "module M\n  A = 1; A = 1\nend\n" }))
    assert_equal({ "A" => "NOT", "B" => "NOT" }, values({ "app/m.rb" => "module M\n  A = 1\n  B = A\n  remove_const(:A)\n  A = B\nend\n" }))
  end
end
