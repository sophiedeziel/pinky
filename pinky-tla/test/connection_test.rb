# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/exported"

# How the spec of Crossings connects to that of Passes, and mistakes planted in it, one at a time. SANY starts once: one module
# uses every variant, each under names of its own.
class ConnectionTest < Minitest::Test
  include Exported

  SPECS = File.join(__dir__, "support/specs/connection")
  # What the code of the app says. Crew has no spec.
  APP = <<~RUBY
    module Passes
      extend Pinky::Module
      class Pass < Pinky::Aggregate; end
      class Holder < Pinky::Aggregate; end
    end
    module Crossings
      extend Pinky::Module
      class Sailing < Pinky::Aggregate; end
    end
    module Crew
      extend Pinky::Module
      class Member < Pinky::Aggregate; end
    end
  RUBY
  # Crossings has no holders: it gives an empty system for them, in which each rule about them is true.
  WITHOUT_HOLDERS = [
    ["holder <- passes_holder", "holder <- <<>>"], ["HolderIds <- Passes_HolderIds", "HolderIds <- {}"],
    ["HolderIds_elsewhere <- Passes_HolderIds_elsewhere", "HolderIds_elsewhere <- {}"], ["Passes_HolderIds, Passes_HolderIds_elsewhere,\n", "\n"],
    ["VARIABLES sailing, passes_pass, passes_holder,", "VARIABLES sailing, passes_pass,"], [" /\\ passes_holder = <<>>", ""],
    [/^Passes_Register.*\n/, ""], [/^  .*Passes_Register\(holder_id\)\n/, ""], [", passes_holder", ""], ["<<passes_holder, crew_member>>", "crew_member"],
    [" \\cup Passes!HolderIds_given", ""]
  ].freeze

  # Each has what is planted in Crossings, and what the answer has to name.
  PLANTED = {
    "a call that is forgotten" => [[[/^  .*Passes_Renew\(pass_id, rides\)\n/, ""]], /no branch for Passes!Renew, which changes passes_pass/],
    "a call that is there twice" => [[["  \\/ Neighbours_change\n", "  \\/ \\E pass_id \\in Passes!PassIds_given, rides \\in Passes_Renew_rides : Passes_Renew(pass_id, rides)\n  \\/ Neighbours_change\n"]], /Passes!Renew is there 2 times/],
    "ids that aren't made yet" => [[["\\E pass_id \\in Passes!PassIds_given, rides", "\\E pass_id \\in Passes_PassIds, rides"]], /Passes!Renew takes pass_id from Passes_PassIds, which has ids that aren't made yet/],
    "a flow's ids that aren't made yet" => [[["pass_id \\in Passes!PassIds_given : Board", "pass_id \\in Passes_PassIds : Board"]], /Board takes pass_id from Passes_PassIds, which has ids that aren't made yet/],
    "ids that aren't made yet, inside an IF" => [[["pass_id \\in Passes!PassIds_given : Board", "pass_id \\in (IF TRUE THEN Passes_PassIds ELSE {}) : Board"]], /Board takes pass_id from Passes_PassIds, which has ids that aren't made yet/],
    "new ids beside those of another aggregate" => [[["SailingIds \\ DOMAIN sailing", "SailingIds \\ DOMAIN passes_pass"]], /write SailingIds \\ DOMAIN sailing/],
    "another variable" => [[["pass <- passes_pass", "pass <- passes_holder"]], /Passes is given passes_holder for pass, and it should be passes_pass/],
    "an empty system for records that are here" => [[["holder <- passes_holder", "holder <- <<>>"]], /Passes is given <<>> for holder, and it should be passes_holder/],
    "ids of another aggregate" => [[["PassIds_elsewhere <- Passes_PassIds_elsewhere", "PassIds_elsewhere <- Passes_HolderIds_elsewhere"]], /Passes is given Passes_HolderIds_elsewhere for PassIds_elsewhere/],
    "ids that OtherKinds leaves out" => [[["OtherKinds <- SailingIds \\cup SailingIds_elsewhere", "OtherKinds <- SailingIds_elsewhere"]], /Passes is given SailingIds_elsewhere .* for OtherKinds, and the ids that it has no name for are SailingIds /],
    "an id of any kind, without the sailings" => [[["AnyId_given == SailingIds_given \\cup", "AnyId_given =="]], /Passes!Note takes about_id from another set than in Passes/],
    "a spec under another name" => [[["Passes == INSTANCE Passes", "Tickets == INSTANCE Passes"]], /Passes is used under the name Tickets/],
    "a second variable for one aggregate" => [[["VARIABLES sailing,", "VARIABLES passes_card, sailing,"]], /passes_card is no aggregate of Passes/],
    "a way of its own to use a ride" => [[["passes_pass_1 == Passes!UseRide_after(passes_pass, pass_id)", "passes_pass_1 == [passes_pass EXCEPT ![pass_id].rides = 9]"]], /Board changes passes_pass in a way of its own/],
    "a way of its own, in a flow that only changes a pass" => [[["passes_pass' = Passes!UseRide_after(passes_pass, pass_id)", "passes_pass' = [passes_pass EXCEPT ![pass_id].rides = 9]"]], /Hold changes passes_pass in a way of its own/],
    "a part that isn't asked" => [[["     /\\ Passes!UseRide_allowed(passes_pass, pass_id)\n     /\\ sailing'", "     /\\ sailing'"]], /Board uses Passes!UseRide_after without its _allowed/],
    "a part that is asked about nothing" => [[["     /\\ Passes!UseRide_allowed(passes_pass, pass_id)", "     /\\ (TRUE \\/ Passes!UseRide_allowed(passes_pass, pass_id))"]], /Board uses Passes!UseRide_after without its _allowed/],
    "a call that is filtered" => [[["Passes!Renew(pass_id, rides) /\\", "Passes!Renew(pass_id, rides) /\\ rides > 1 /\\"]], /Passes!Renew isn't what Passes says it is/],
    "a call that the other spec doesn't have" => [[["  \\/ Neighbours_change\n", "  \\/ \\E pass_id \\in Passes!PassIds_given : Passes_Lose(pass_id)\n  \\/ Neighbours_change\n"], ["\nOperations ==", "Passes_Lose(pass_id) == passes_pass' = <<>> /\\ UNCHANGED <<sailing, passes_holder, crew_member>>\n\nOperations =="]], /Passes has no Lose in its Operations/],
    "a call with fewer values than there are" => [[["rides \\in Passes_Renew_rides : Passes_Renew", "rides \\in {1} : Passes_Renew"]], /Passes!Renew takes rides from another set than in Passes/],
    "a condition in a branch" => [[[": Passes_Renew(pass_id, rides)\n", ": rides > 1 /\\ Passes_Renew(pass_id, rides)\n"]], /Pinky can't tell which call this branch of Environment is/],
    "another module's call in Operations" => [[[/^  .*Passes_Register\(holder_id\)\n/, ""], ["\nEnvironment ==", "\n  \\/ \\E holder_id \\in Passes_HolderIds \\ DOMAIN passes_holder : Passes_Register(holder_id)\nEnvironment =="]], /Passes!Register is in Operations, and Passes declares it/],
    "its own call in Environment" => [[[/^  .* : Schedule\(sailing_id\)\n/, ""], ["  \\/ Neighbours_change\n", "  \\/ Neighbours_change\n  \\/ \\E sailing_id \\in SailingIds \\ DOMAIN sailing : Schedule(sailing_id)\n"]], /Schedule is in Environment, and this module declares it/],
    "no Environment" => [[[/^Environment ==.*?(?=^Next)/m, ""]], /it has no Environment/],
    "an answer that can be an id that isn't made yet" => [[["Hold(sailing_id, pass_id) ==\n", "Hold(sailing_id, pass_id) ==\n  /\\ \\E answered \\in Passes_PassIds : answered = pass_id\n"]], /Hold takes a value from Passes_PassIds, which has ids that aren't made yet/],
    "a flow that says two things of a variable" => [[["UNCHANGED <<sailing, passes_holder, crew_member>>", "UNCHANGED <<sailing, passes_pass, passes_holder, crew_member>>"]], /Hold says twice what happens to passes_pass/],
    "neighbours that are there twice" => [[["  \\/ Neighbours_change\n", "  \\/ Neighbours_change\n  \\/ Neighbours_change\n"]], /Neighbours_change is there 2 times/],
    "values that are never tried" => [[["Renew_rides <- Passes_Renew_rides", "Renew_rides <- {}"]], /Passes!Renew never runs, since Passes!Renew_rides is given {}/],
    "a variable that a flow is silent about" => [[["UNCHANGED <<passes_holder, crew_member>>", "UNCHANGED passes_holder"]], /Board doesn't say what happens to crew_member/],
    "no neighbours" => [[["  \\/ Neighbours_change\n", ""]], /nothing says what else changes crew_member/],
    "neighbours that leave their records alone" => [[["crew_member' = [id \\in ids |-> [status |-> \"active\"]]", "crew_member' = crew_member"]], /Neighbours_change leaves out crew_member/],
    "neighbours that change what has a spec" => [[["  /\\ UNCHANGED <<sailing, passes_pass, passes_holder>>", "  /\\ passes_pass' = <<>>\n  /\\ UNCHANGED <<sailing, passes_holder>>"]], /Neighbours_change changes passes_pass, whose own spec says/],
    "neighbours that are silent about a variable" => [[["UNCHANGED <<sailing, passes_pass, passes_holder>>", "UNCHANGED <<sailing, passes_pass>>"]], /Neighbours_change doesn't say what happens to passes_holder/],
    "a copy of a part" => [[["Schedule(sailing_id) ==", "Passes_UseRide_allowed(before, pass_id) == TRUE\nSchedule(sailing_id) =="]], /Passes_UseRide_allowed is a copy of a part/],
    "a call that needs records given as empty" => [WITHOUT_HOLDERS, /Passes!Sell needs Passes!holder.*which this spec doesn't have/],
    "a rule about records given as empty" => [[*WITHOUT_HOLDERS, ["====\n", "Holders == Passes!Holder_1\n====\n"]], /Holders reads Passes!holder, which this spec doesn't have, so it can't check it/]
  }.freeze

  def test_the_connection_is_worked_out_and_each_mistake_is_named
    read = variants("right" => [], **PLANTED.transform_values(&:first))
    modules = app(APP)

    assert_nil TLA::Connection.new(read.fetch("right"), modules).check("spec")
    assert_empty TLA::Connection.new(read.fetch("right"), modules).unchecked
    PLANTED.each do |name, (_, words)|
      message = assert_no_answer(words) { TLA::Connection.new(read.fetch(name), modules).check("spec") }
      assert_match(%r{^  spec/Crossings\.tla:\d+: }, message, name)
    end
    without = TLA::Connection.new(read.fetch("a call that needs records given as empty"), modules)

    assert_equal ["Passes!Holder_1"], without.unchecked
    refute_match(/Register/, assert_no_answer(/Sell/) { without.check("spec") }, "it changes holders alone, which aren't here")
  end

  # A module's requirements are about its own variables, and Outside lists what stands for something that isn't in the app.
  def test_requirements_and_what_is_outside_the_app
    write("CrossingsRequirements.tla", "---- MODULE CrossingsRequirements ----\nVARIABLES sailing, passes_letter\nSent == DOMAIN passes_letter = DOMAIN sailing\n====\n")
    text = "---- MODULE Crossings ----\nVARIABLES sailing, passes_letter\nINSTANCE CrossingsRequirements\nOutside == <<passes_letter>>\nOperations == FALSE\nEnvironment == FALSE\n====\n"
    read = TLA::Reader.new(real_java).read(write("Crossings.tla", text))
    modules = app(APP)
    checked = ->(**changed) { TLA::Connection.new(read.with(modules: read.modules.merge("Crossings" => read.root.with(**changed))), modules).check("spec") }

    assert_nil checked.call
    assert_no_answer(/passes_letter is no aggregate of Passes/) { checked.call(definitions: read.root.definitions.reject { |one| one.name == "Outside" }) }
    needs = read.root.instances.fetch(0)
    swapped = needs.class.new(**needs.to_h, with: needs.with.merge("sailing" => needs.with.fetch("passes_letter")))
    assert_no_answer(/CrossingsRequirements is given passes_letter for sailing, and it should be sailing/) { checked.call(instances: [swapped]) }
  end

  # Desks uses Crossings, which uses Passes: a mistake in between, or about the last one, is named where it is.
  def test_a_chain_of_three
    read = chain
    modules = app("#{APP}module Desks\n  extend Pinky::Module\n  class Desk < Pinky::Aggregate; end\nend\n")
    desks, crossings = read.modules.values_at("Desks", "Crossings")
    checked = ->(**changed) { TLA::Connection.new(read.with(modules: read.modules.merge(changed.transform_keys(&:to_s))), modules).check("spec") }

    assert_nil checked.call
    assert_no_answer(/Desks\.tla:\d+: no branch for Passes!Sell, which changes passes_pass/) { checked.call(Desks: without_branch(desks, "Passes_Sell")) }
    assert_no_answer(/Desks\.tla:\d+: no branch for Crossings!Board, which changes crossings_sailing, passes_pass/) { checked.call(Desks: without_branch(desks, "Crossings_Board")) }
    passes = crossings.instances.fetch(0)
    swapped = passes.class.new(**passes.to_h, with: passes.with.merge("pass" => passes.with.fetch("holder")))
    message = assert_no_answer(/Passes is given passes_holder for pass, and it should be passes_pass/) { checked.call(Crossings: crossings.with(instances: [swapped])) }
    assert_equal 1, message.scan(".tla:").size
  end

  # Passes has its half of Board, and records of Desks, whose spec needs Passes. Neither can be compared yet, so neither passes.
  def test_half_of_a_flow_and_a_circle_are_refused
    text = File.read("#{SPECS}/Passes.tla").sub("Operations ==", "Crossings_Board(pass_id) ==\n  /\\ UseRide_allowed(pass, pass_id)\n  /\\ pass' = UseRide_after(pass, pass_id)\n" \
                                                                "  /\\ UNCHANGED <<holder, desks_desk>>\nOperations ==")
    text = text.sub("VARIABLES pass, holder", "VARIABLES pass, holder, desks_desk").sub("Environment == FALSE", "Environment == \\E pass_id \\in PassIds : Crossings_Board(pass_id)")
    read = TLA::Reader.new(real_java).read(write("spec/Passes.tla", text))
    modules = app("#{APP}module Desks\n  extend Pinky::Module\n  class Desk < Pinky::Aggregate; end\nend\n")
    refused = ->(words) { assert_no_answer(words) { TLA::Connection.new(read, modules).check(path("spec")) } }

    refused.call(/Crossings!Board is a call of Crossings, whose spec this one doesn't use/)
    refused.call(/Crossings!Board takes pass_id from PassIds, which has ids that aren't made yet/)
    refute_match(/doesn't use Desks\.tla/, refused.call(/nothing says what else changes desks_desk/))
    write("spec/Desks.tla", "")
    refused.call(/it has records of Desks, and doesn't use Desks\.tla/)
  end

  # A call that only the code has, since the spec doesn't use the one of the module that declares it.
  def test_a_call_that_only_the_code_has_is_named
    read = TLA::Reader.new(real_java).read("#{SPECS}/Passes.tla")
    modules = app(<<~RUBY)
      module Passes
        extend Pinky::Module
        exposes :lose_pass
        class PassLost < Pinky::Event; end
        class Pass < Pinky::Aggregate; end
        class LosePass < Pinky::Operation
          changes Pass
          emits PassLost
          def decide(_pass, _input) = [PassLost.new]
        end
      end
      module Repairs
        extend Pinky::Module
        exposes :close
        class Close < Pinky::Flow
          part Passes::LosePass
        end
      end
    RUBY

    message = assert_no_answer(/no branch for Repairs!Close, which changes pass in the code/) { TLA::Connection.new(read, modules).check("spec") }
    refute_match(/LosePass/, message, "whether a spec has every call of its own module is for conformance to say")
  end

  # An INSTANCE that says nothing of a variable: SANY names it, and not what to write.
  def test_a_spec_that_is_not_connected_says_what_to_write
    write("Passes.tla", "---- MODULE Passes ----\nCONSTANT PassIds\nVARIABLE pass\n====\n")
    spec = write("Crossings.tla", "---- MODULE Crossings ----\nVARIABLE sailing\nPasses == INSTANCE Passes\n====\n")
    java = real_java
    message = assert_no_answer(/isn't connected to every spec that it uses/) { TLA::Reader.new(java).read(spec) }

    assert_includes message, "Passes == INSTANCE Passes WITH PassIds <- Passes_PassIds, pass <- passes_pass"
  end

  private

  # Desks takes from Crossings what it says about the passes.
  def chain
    crossings = File.read("#{SPECS}/Crossings.tla")
    others = "crossings_sailing, passes_pass, passes_holder, crew_member"
    ids = crossings[/^CONSTANTS (.*?)^VARIABLES/m, 1].strip.sub("SailingIds, SailingIds_elsewhere", "Crossings_SailingIds, Crossings_SailingIds_elsewhere")
    named = crossings.scan(/^Passes_\w+\(.*$/).map { |line| line.sub("<<sailing,", "<<desk, crossings_sailing,") }
    write("Crossings.tla", crossings)
    write("Passes.tla", File.read("#{SPECS}/Passes.tla"))
    TLA::Reader.new(real_java).read(write("Desks.tla", <<~TLA))
      ---- MODULE Desks ----
      EXTENDS Integers, TLC
      CONSTANTS DeskIds, DeskIds_elsewhere, #{ids}
      VARIABLES desk, #{others}
      Crossings == INSTANCE Crossings WITH sailing <- crossings_sailing, SailingIds <- Crossings_SailingIds,
                     SailingIds_elsewhere <- Crossings_SailingIds_elsewhere, OtherKinds <- DeskIds \\cup DeskIds_elsewhere \\cup OtherKinds
      #{crossings[/^Passes == INSTANCE.*?(?=^SailingIds_given)/m].sub("SailingIds \\cup SailingIds_elsewhere", "DeskIds \\cup DeskIds_elsewhere \\cup Crossings_SailingIds \\cup Crossings_SailingIds_elsewhere")}
      AnyId_given == DOMAIN desk \\cup DeskIds_elsewhere \\cup Crossings!SailingIds_given \\cup Passes!PassIds_given \\cup Passes!HolderIds_given
                       \\cup DOMAIN crew_member \\cup Crew_MemberIds_elsewhere \\cup OtherKinds
      Open(desk_id) == desk' = desk @@ (desk_id :> [number |-> 1]) /\\ UNCHANGED <<#{others}>>
      Crossings_Schedule(sailing_id) == Crossings!Schedule(sailing_id) /\\ UNCHANGED desk
      Crossings_Board(sailing_id, pass_id) == Crossings!Board(sailing_id, pass_id) /\\ UNCHANGED desk
      Crossings_Hold(sailing_id, pass_id) == Crossings!Hold(sailing_id, pass_id) /\\ UNCHANGED desk
      #{named.join("\n")}
      Neighbours_change ==
        /\\ \\E ids \\in SUBSET Crew_MemberIds : crew_member' = [id \\in ids |-> [status |-> "active"]]
        /\\ UNCHANGED <<desk, crossings_sailing, passes_pass, passes_holder>>
      Operations == \\E desk_id \\in DeskIds \\ DOMAIN desk : Open(desk_id)
      Environment ==
        \\/ \\E sailing_id \\in Crossings_SailingIds \\ DOMAIN crossings_sailing : Crossings_Schedule(sailing_id)
        \\/ \\E sailing_id \\in Crossings!SailingIds_given, pass_id \\in Passes!PassIds_given : Crossings_Board(sailing_id, pass_id)
        \\/ \\E sailing_id \\in Crossings!SailingIds_given, pass_id \\in Passes!PassIds_given : Crossings_Hold(sailing_id, pass_id)
      #{crossings[/^Environment ==\n(.*?)^Next/m, 1]}====
    TLA
  end

  # The module with one branch of its Environment taken out.
  def without_branch(unit, name)
    unit.with(definitions: unit.definitions.map do |one|
      next one unless one.name == "Environment"

      kept = one.body.parts.reject { |part| calls(part).include?(name) }
      refute_equal one.body.parts, kept
      one.with(body: one.body.with(parts: kept))
    end)
  end

  def calls(expression) = [*(expression.value if expression.form == :call), *expression.parts.flat_map { |part| calls(part) }]

  # A definition or an INSTANCE of a spec, from the start of a line to the next one.
  DEFINED = /^(\w+)(?:\([^)]*\))? ==.*?(?=^\w+(?:\([^)]*\))? ==|^====|\n\n)/m

  # Each variant of the two specs, as Spec data, from one start of SANY. What a variant changes is at the end of the file, under a
  # name with its number, and takes the place of the right one in what was read.
  def variants(planted)
    write("Passes.tla", File.read("#{SPECS}/Passes.tla"))
    right = File.read("#{SPECS}/Crossings.tla")
    texts = planted.transform_values do |changes|
      changes.reduce(right) { |text, (from, to)| text.gsub(from) { to }.tap { |changed| refute_equal text, changed, "#{from.inspect} isn't there" } }
    end
    more = texts.values.each_with_index.flat_map do |text, at|
      (defined(text).to_a - defined(right).to_a).map { |name, written| defined(right).key?(name) ? written.sub(name) { "#{name}__#{at}" } : written }
    end
    declared = texts.values.flat_map { |text| variables(text) }.uniq
    all = right.sub(/^VARIABLES .*$/, "VARIABLES #{declared.join(", ")}").sub(/^====$/) { "#{more.join("\n")}\n====" }
    read = TLA::Reader.new(real_java).read(write("Crossings.tla", all))
    texts.each_with_index.to_h { |(name, text), at| [name, read.with(modules: read.modules.merge("Crossings" => variant(read.root, text, at)))] }
  end

  def defined(text) = text.scan(DEFINED).flatten.zip(text.to_enum(:scan, DEFINED).map { Regexp.last_match(0) }).to_h
  def variables(text) = text[/^VARIABLES (.*)$/, 1].split(", ")

  def variant(unit, text, number)
    parts = %i[definitions instances].to_h do |kind|
      found = unit.public_send(kind).to_h { |one| [one.name, one] }
      [kind, defined(text).keys.filter_map { |name| (found["#{name}__#{number}"] || found[name])&.then { |one| one.class.new(**one.to_h, name:) } }]
    end
    constants = text[/^CONSTANTS (.*?)^VARIABLES/m, 1].scan(/\w+/)
    unit.with(constants: unit.constants.slice(*constants), variables: unit.variables.slice(*variables(text)), **parts)
  end
end
