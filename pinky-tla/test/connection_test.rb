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
      class Joined < Pinky::Event; end
      class Left < Pinky::Event; end
      class Member < Pinky::Aggregate
        evolve do
          creates(Joined) { |_event| new }
          on Left
        end
        machine :status, refusal: :gone, next: "Pick another one." do
          on Joined, to: :active
          on Left, from: :active, to: :left
        end
      end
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

  FORGOTTEN = [/^  .*Passes_Renew\(pass_id, rides\)\n/, ""].freeze
  HOLDS = "  /\\ passes_pass' = Passes!UseRide_after(passes_pass, pass_id)\n"
  BOARDS = "pass_id \\in Passes!PassIds_given : Board"
  RULED = "      /\\ \\A member_id \\in crew_member_ids : Crew_Member_rules(new_crew_member[member_id])"
  ANY_PASS = /Board takes pass_id from another set than the ids that a caller can give: write DOMAIN passes_pass \\cup Passes_PassIds_elsewhere/
  ON_HOLDERS = [["  /\\ Passes!UseRide_allowed(passes_pass, pass_id)\n  /\\ passes_pass' = Passes!UseRide_after(passes_pass, pass_id)\n  /\\ UNCHANGED <<sailing, passes_holder",
                 "  /\\ Passes!UseRide_allowed(passes_holder, pass_id)\n  /\\ passes_holder' = Passes!UseRide_after(passes_holder, pass_id)\n  /\\ UNCHANGED <<sailing, passes_pass"]].freeze

  OF_PASSES = File.read("#{SPECS}/Crossings.tla")[/^Environment ==\n(.*?)^  .. Neighbours_change/m, 1]

  NEIGHBOURS = /^  \\E crew_member_ids .*?(?=^      .. UNCHANGED)/m
  ONE_NEIGHBOUR = "  \\E member_id \\in Crew_MemberIds, new \\in Crew_Member_any :\n      /\\ Crew_Member_rules(new)\n      /\\ crew_member' = (member_id :> new) @@ crew_member\n"

  ASKS_AND_USES = "  /\\ Passes!UseRide_allowed(passes_pass, pass_id)\n  /\\ passes_pass' = Passes!UseRide_after(passes_pass, pass_id)\n"
  OPENED = "  /\\ \\E one \\in SET : Passes!UseRide_allowed(passes_pass, one) /\\ passes_pass' = Passes!UseRide_after(passes_pass, one)\n"
  ONE_ID = /Hold gives Passes!UseRide_after something else than one id/
  # Nobody could follow how many rides are left, so they are open, and a rule of Passes holds after it.
  OPEN_RIDES = "  /\\ Passes!Spend_allowed(passes_pass, pass_id)\n  /\\ \\E left \\in Passes!Spend_any_rides :\n       /\\ passes_pass' = Passes!Spend_after(passes_pass, pass_id, left)\n" \
               "       /\\ Passes!Spend_keeps(passes_pass, Passes!Spend_after(passes_pass, pass_id, left), pass_id)\n"
  SPEND = [["\nRenew(", "Spend_any_rides == Renew_rides\nSpend_allowed(before, pass_id) == UseRide_allowed(before, pass_id)\nSpend_after(before, pass_id, left) == [before EXCEPT ![pass_id].rides = left]\n" \
                          "Spend_keeps(before, after, pass_id) == after[pass_id].rides >= 0\n\nRenew("]].freeze
  # Such a part of Passes under another name, since every variant is read at once: what is open, the state after, and what is kept.
  def self.spend(name, any: "Renew_rides", after: "left", keeps: "after[pass_id].rides >= 0")
    [[[ASKS_AND_USES, OPEN_RIDES.gsub("Spend_", "#{name}_")]],
     [["\nRenew(", "#{name}_any_rides == #{any}\n#{name}_allowed(before, pass_id) == UseRide_allowed(before, pass_id)\n#{name}_after(before, pass_id, left) == [before EXCEPT ![pass_id].rides = #{after}]\n#{name}_keeps(before, after, pass_id) == #{keeps}\n\nRenew("]]]
  end
  MANY = "before[pass_id].rides > 5"
  FEW = "before[pass_id].rides <= 5"
  # It was followed for some passes and not for others.
  IN_PART = { "a part that wasn't followed for many rides" => spend("Many", after: "IF #{MANY} THEN left ELSE 1", keeps: "#{FEW} \\/ after[pass_id].rides >= 0"),
              "a part that wasn't followed for few rides" => spend("Few", after: "IF #{MANY} THEN 1 ELSE left", keeps: "#{MANY} \\/ after[pass_id].rides >= 0") }.freeze
  # Passes has its half of Board, as an export does.
  THEIR_HALF = [["\nOperations ==", "\nCrossings_Board(pass_id) ==\n  /\\ UseRide_allowed(pass, pass_id)\n  /\\ pass' = UseRide_after(pass, pass_id)\n  /\\ UNCHANGED holder\n\nOperations =="],
                ["Environment == FALSE", "Environment == \\E pass_id \\in PassIds_given : Crossings_Board(pass_id)"]].freeze

  # Sell asks for the holder through two definitions, and Register asks a rule. Nothing uses Holder_for.
  MORE_ABOUT_HOLDERS = "records given as empty, that the other spec reads in many ways"
  ABOUT_HOLDERS = [["\nSell(pass_id, holder_id) ==\n  /\\ not_found:: holder_id \\in DOMAIN holder", "\nHolder_known(holder_id) == holder_id \\in DOMAIN holder\n\nHolder_asked(holder_id) == Holder_known(holder_id)\n\nSell(pass_id, holder_id) ==\n  /\\ Holder_asked(holder_id)"],
                   ["\nRegister(holder_id) ==\n", "\nRegister(holder_id) ==\n  /\\ \\A one \\in DOMAIN holder : Holder_2\n"], ["\nRenew(", "Holder_2 == \\A holder_id \\in DOMAIN holder : holder[holder_id].status # \"\"\n\nRenew("],
                   ["====\n", "Holder_for(one) == one \\in DOMAIN holder\nHolder_stays == [][\\A one \\in DOMAIN holder : one \\in DOMAIN holder']_holder\n====\n"]].freeze
  HALF_THERE = "a flow that is whole here, and there in part"

  # Written in another way, and right.
  OPEN_PART = "a part that wasn't followed"
  RIGHT = {
    HALF_THERE => [],
    "a part that is given the id that a record of its own names" => [
      ["\nOperations ==", "Hold_named(sailing_id) ==\n  /\\ not_found:: sailing_id \\in DOMAIN sailing\n#{ASKS_AND_USES.gsub("pass_id", "sailing[sailing_id].pass_id")}  /\\ UNCHANGED <<sailing, passes_holder, crew_member>>\n\nOperations =="],
      ["\nEnvironment ==", "\n  \\/ \\E sailing_id \\in SailingIds_given : Hold_named(sailing_id)\nEnvironment =="]
    ],
    OPEN_PART => [[ASKS_AND_USES, OPEN_RIDES]],
    **IN_PART.transform_values(&:first),
    "a part that is given the one id of a list" => [[ASKS_AND_USES, "  /\\ pass_id \\in DOMAIN passes_pass\n#{OPENED.sub("SET", "{pass_id}")}"]],
    "a part that is given the field of a record that is written out" => [[ASKS_AND_USES, "  /\\ pass_id \\in DOMAIN passes_pass\n#{ASKS_AND_USES.gsub("pass_id", "[item |-> pass_id, other |-> 1].item")}"]],
    "a new record behind a guard" => [["  /\\ sailing' = sailing @@ (sailing_id :> [aboard |-> 0])\n", "  /\\ there:: ~(sailing_id \\in DOMAIN sailing)\n  /\\ sailing' = [id \\in DOMAIN sailing \\cup {sailing_id} |-> [aboard |-> 0]]\n"]],
    "a part that is given an id that is left open" => [
      ["\nOperations ==", "Hold_any(sailing_id) ==\n  /\\ not_found:: sailing_id \\in DOMAIN sailing\n  /\\ \\E one \\in Passes!PassIds_given : Passes!UseRide_allowed(passes_pass, one) /\\ passes_pass' = Passes!UseRide_after(passes_pass, one)\n  /\\ UNCHANGED <<sailing, passes_holder, crew_member>>\n\nOperations =="],
      ["\nEnvironment ==", "\n  \\/ \\E sailing_id \\in SailingIds_given : Hold_any(sailing_id)\nEnvironment =="]
    ],
    "as the export writes it" => [],
    "x' = x in place of UNCHANGED" => [["Passes!Renew(pass_id, rides) /\\ UNCHANGED <<sailing, crew_member>>", "Passes!Renew(pass_id, rides) /\\ sailing' = sailing /\\ crew_member' = crew_member"]],
    "UNCHANGED first" => [["Passes!Renew(pass_id, rides) /\\ UNCHANGED <<sailing, crew_member>>", "UNCHANGED <<sailing, crew_member>> /\\ Passes!Renew(pass_id, rides)"]],
    "the values in another order" => [["\\E pass_id \\in Passes!PassIds_given, rides \\in Passes_Renew_rides", "\\E rides \\in Passes_Renew_rides, pass_id \\in Passes!PassIds_given"]],
    "the values under other names" => [["\\E pass_id \\in Passes!PassIds_given, rides \\in Passes_Renew_rides : Passes_Renew(pass_id, rides)", "\\E one \\in Passes!PassIds_given, two \\in Passes_Renew_rides : Passes_Renew(one, two)"]],
    "an effect in a LET" => [[HOLDS, "  /\\ (LET used == passes_pass' = Passes!UseRide_after(passes_pass, pass_id) IN used)\n"]],
    "two ways to go, each whole" => [["  /\\ sailing' = sailing @@ (sailing_id :> [aboard |-> 0])\n  /\\ UNCHANGED <<passes_pass, passes_holder, crew_member>>", "  /\\ (sailing' = sailing @@ (sailing_id :> [aboard |-> 0]) \\/ sailing' = sailing @@ (sailing_id :> [aboard |-> 1]))\n  /\\ UNCHANGED <<passes_pass, passes_holder, crew_member>>"]],
    "the calls of Passes in a definition of their own" => [[/^  .*Passes_Note\(pass_id, about_id\)\n/, ""], [/^  .*Passes_Renew\(pass_id, rides\)\n/, ""], [/^  .*Passes_Register\(holder_id\)\n/, ""], [/^  .*Passes_Sell\(pass_id, holder_id\)\n/, ""],
                                                            ["\nEnvironment ==\n", "\nOf_passes ==\n#{OF_PASSES}\nEnvironment ==\n  \\/ Of_passes\n"]],
    "one neighbour at a time" => [[NEIGHBOURS, ONE_NEIGHBOUR]],
    "neighbours that never leave" => [["status: {\"active\", \"left\"}", "status: {\"active\"}"]],
    "neighbours with one name" => [["name: Crew_Member_name", "name: {\"x\"}"]]
  }.freeze

  # Each has what is planted in Crossings, what the answer has to name, and what is planted in Passes.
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
    # Without its line, the INSTANCE gives Passes the OtherKinds of this spec, which has no sailings in it.
    "no line for OtherKinds" => [[[/,\n +OtherKinds <- SailingIds .*$/, ""]], /Passes is given OtherKinds for OtherKinds, and the ids that it has no name for are SailingIds \\cup SailingIds_elsewhere \\cup Crew_MemberIds /],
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
    "a flow that says two things of a variable" => [[["UNCHANGED <<sailing, passes_holder, crew_member>>", "UNCHANGED <<sailing, passes_pass, passes_holder, crew_member>>"]], /(?:Hold|Issue) says twice what happens to passes_pass/],
    "neighbours that are there twice" => [[["  \\/ Neighbours_change\n", "  \\/ Neighbours_change\n  \\/ Neighbours_change\n"]], /Neighbours_change is there 2 times/],
    # What changes is written where Pinky doesn't look for it.
    "a forgotten call, whose change is in an IF" => [[FORGOTTEN], /Renew says what happens to a variable inside an IF/, [["pass' = [pass EXCEPT ![pass_id].rides = rides]\n  /\\ UNCHANGED holder", "IF rides > 0 THEN pass' = [pass EXCEPT ![pass_id].rides = rides] /\\ UNCHANGED holder ELSE UNCHANGED <<pass, holder>>"]]],
    "a forgotten call, whose change is one of a set" => [[FORGOTTEN], /Renew says what happens to a variable inside a \\in/, [["pass' = [pass EXCEPT ![pass_id].rides = rides]", "pass' \\in {[pass EXCEPT ![pass_id].rides = rides]}"]]],
    "a second change inside an IF" => [[[HOLDS, "  /\\ (IF TRUE THEN passes_pass' = <<>> ELSE TRUE)\n#{HOLDS}"]], /Hold says what happens to a variable inside an IF/],
    "a second change inside a \\A" => [[[HOLDS, "  /\\ (\\A one \\in {1} : passes_pass' = <<>>)\n#{HOLDS}"]], /Hold says what happens to a variable inside a \\A/],
    "a second change inside a CASE" => [[[HOLDS, "  /\\ (CASE TRUE -> passes_pass' = <<>>)\n#{HOLDS}"]], /Hold says what happens to a variable inside a CASE/],
    "a second change inside a ~" => [[[HOLDS, "  /\\ ~(passes_pass' = <<>>)\n#{HOLDS}"]], /Hold says what happens to a variable inside a ~/],
    "a change that a condition has a name for" => [[[HOLDS, "  /\\ gone:: passes_pass' = <<>>\n#{HOLDS}"]], /Hold says what happens to a variable inside a condition/],
    "a change that depends on another one" => [[["sailing' = [sailing EXCEPT ![sailing_id].aboard = @ + 1]", "sailing' = [sailing EXCEPT ![sailing_id].aboard = Cardinality_of(passes_pass')]"], ["\nBoard(", "\nCardinality_of(all) == IF all = <<>> THEN 0 ELSE 1\n\nBoard("]], /Board says what happens to a variable inside the new value of another variable/],
    "a change in a LET" => [[[HOLDS, "  /\\ (LET gone == passes_pass' = <<>> IN gone)\n#{HOLDS}"]], /Hold says twice what happens to passes_pass/],
    "a change in one way of two" => [[[HOLDS, "  /\\ (sailing_id = 1 \\/ crew_member' = <<>>)\n#{HOLDS}"]], /Hold says twice what happens to crew_member/],
    # Whose id it is, and every one of them.
    "only ids that no pass has yet" => [[[BOARDS, "pass_id \\in Passes_PassIds \\ DOMAIN passes_pass : Board"]], ANY_PASS],
    "only ids from elsewhere" => [[[BOARDS, "pass_id \\in Passes_PassIds_elsewhere : Board"]], ANY_PASS],
    "a holder's id as the pass" => [[[BOARDS, "pass_id \\in Passes!HolderIds_given : Board"]], ANY_PASS],
    "only the passes that are there" => [[[BOARDS, "pass_id \\in DOMAIN passes_pass : Board"]], ANY_PASS],
    "an id that is narrowed in its set" => [[[BOARDS, "pass_id \\in (Passes!PassIds_given \\cap DOMAIN passes_holder) : Board"]], ANY_PASS],
    "a new id among those that are given" => [[["pass_id \\in Passes_PassIds \\ DOMAIN passes_pass : Issue", "pass_id \\in Passes!PassIds_given : Issue"]], /Issue takes pass_id from another set than the ids that no record has: write Passes_PassIds \\ DOMAIN passes_pass/],
    "fewer new ids than there are" => [[["pass_id \\in Passes_PassIds \\ DOMAIN passes_pass : Issue", "pass_id \\in Passes_PassIds \\ (DOMAIN passes_pass \\cup {1}) : Issue"]], /Issue takes pass_id from/],
    "one value for an input" => [[["cars \\in Load_cars", "cars \\in {1}"]], /Load takes cars from a set that Pinky can't work out/],
    "an input that is narrowed" => [[["cars \\in Load_cars", "cars \\in Load_cars \\ {500}"]], /Load takes cars from a set that Pinky can't work out/],
    "an input from a set of ids" => [[["cars \\in Load_cars", "cars \\in Crew_MemberIds_elsewhere"]], /Load takes cars from a set that Pinky can't work out/],
    "an input from the ids to try" => [[["cars \\in Load_cars", "cars \\in Crew_Member_holder_id"]], /Load takes cars from a set that Pinky can't work out/],
    "an id from the numbers to try" => [[[BOARDS, "pass_id \\in Load_cars : Board"]], ANY_PASS],
    "an id of two aggregates" => [[["     /\\ Passes!UseRide_allowed(passes_pass, pass_id)\n     /\\ sailing'", "     /\\ Passes!UseRide_allowed(passes_pass, pass_id)\n     /\\ pass_id \\in DOMAIN passes_holder\n     /\\ sailing'"]], /Board takes pass_id from a set that Pinky can't work out/],
    "a new id for two aggregates" => [[["  /\\ sailing' = sailing @@ (sailing_id :> [aboard |-> 0])\n  /\\ UNCHANGED <<passes_pass, passes_holder, crew_member>>", "  /\\ sailing' = sailing @@ (sailing_id :> [aboard |-> 0])\n  /\\ crew_member' = crew_member @@ (sailing_id :> [name |-> \"\"])\n  /\\ UNCHANGED <<passes_pass, passes_holder>>"]], /Schedule takes sailing_id for a new record of sailing and of crew_member/],
    "a change in the set of a \\E" => [[[HOLDS, "  /\\ \\E one \\in {passes_pass'} : one = one\n#{HOLDS}"]], /Hold says what happens to a variable inside the set of a \\E/],
    # What storefront planted in its review of #297.
    "a flow that leaves out what the other spec says it changes" => [[["     /\\ Passes!UseRide_allowed(passes_pass, pass_id)\n     /\\ sailing'", "     /\\ pass_id \\in DOMAIN passes_pass\n     /\\ sailing'"],
                                                                      ["     /\\ passes_pass' = passes_pass_1\n     /\\ UNCHANGED <<passes_holder", "     /\\ UNCHANGED <<passes_pass, passes_holder"]],
                                                                     /Board leaves passes_pass as it is, and the spec that has it says that Board changes it/, THEIR_HALF],
    "an input that is given ids" => [[["Renew_rides <- Passes_Renew_rides", "Renew_rides <- Passes_PassIds_elsewhere"], ["rides \\in Passes_Renew_rides : Passes_Renew", "rides \\in Passes_PassIds_elsewhere : Passes_Renew"]],
                                     /Passes is given something else than a constant for Renew_rides/],
    "an input that is given the ids of other kinds" => [[["Renew_rides <- Passes_Renew_rides", "Renew_rides <- OtherKinds"], ["rides \\in Passes_Renew_rides : Passes_Renew", "rides \\in OtherKinds : Passes_Renew"]],
                                                        /Passes is given something else than a constant for Renew_rides/],
    "an input that is narrowed on both sides" => [[["Renew_rides <- Passes_Renew_rides", "Renew_rides <- {1}"], ["rides \\in Passes_Renew_rides : Passes_Renew", "rides \\in {1} : Passes_Renew"]],
                                                  /Passes is given something else than a constant for Renew_rides: write Renew_rides <- Passes_Renew_rides/],
    "a rule about records given as empty, in a CASE" => [[*WITHOUT_HOLDERS, ["====\n", "Holders_case == CASE sailing = <<>> -> TRUE [] OTHER -> Passes!Holder_1\n====\n"]], /Holders_case reads Passes!holder/],
    "a rule about records given as empty, asked by an IF" => [[*WITHOUT_HOLDERS, ["====\n", "Holders_if == IF Passes!Holder_1 THEN TRUE ELSE FALSE\n====\n"]], /Holders_if reads Passes!holder/],
    "a rule about records given as empty, not followed" => [[*WITHOUT_HOLDERS, ["====\n", "Holders_open == NotFollowed(\"x\", Passes!Holder_1)\n====\n"]], /Holders_open reads Passes!holder/],
    "a rule about records given as empty, asked by a LET" => [[*WITHOUT_HOLDERS, ["====\n", "Holders_let == LET all == Passes!Holder_1 IN all\n====\n"]], /Holders_let reads Passes!holder/],
    "a rule about records given as empty, not compared" => [[*WITHOUT_HOLDERS, ["====\n", "Holders_apart == NotCompared(\"x\", Passes!Holder_1)\n====\n"]], /Holders_apart reads Passes!holder/],
    "a count of records given as empty" => [[*WITHOUT_HOLDERS, ["====\n", "Holders_count == Count(Passes!HolderIds_given)\n====\n"]], /Holders_count reads .*Passes!holder/],
    "a rule about every step of records given as empty" => [[*WITHOUT_HOLDERS, ["====\n", "Holders_step == [][Passes!Holder_1]_sailing\n====\n"]], /Holders_step reads Passes!holder/],
    "a definition with parameters about records given as empty" => [[*WITHOUT_HOLDERS, ["====\n", "Holders_for(one) == one = 1 => Passes!Holder_1\n====\n"]], /Holders_for reads Passes!holder/],
    "a postcondition about records given as empty" => [[*WITHOUT_HOLDERS, ["====\n", "Board_ensures(before, after) == Passes!Holder_1\n====\n"]], /Board_ensures reads Passes!holder/],
    "a new record that takes the place of one that is there" => [[["sailing' = sailing @@ (sailing_id :> [aboard |-> 0])", "sailing' = (sailing_id :> [aboard |-> 0]) @@ sailing"]],
                                                                 /Schedule takes sailing_id and Pinky can't see what it does with it: a new record is sailing' = sailing @@ \(sailing_id :> …\)/],
    "a part that is given a fixed id" => [[[ASKS_AND_USES, ASKS_AND_USES.gsub("pass_id", "7")]], /Hold gives Passes!UseRide_after something else than one id/],
    "a part that is given every id" => [[[ASKS_AND_USES, ASKS_AND_USES.gsub("pass_id", "Passes!PassIds_given")]], /Hold gives Passes!UseRide_after something else than one id/],
    "a part that is given a fixed id by an IF" => [[[ASKS_AND_USES, ASKS_AND_USES.gsub("pass_id", "(IF TRUE THEN 7 ELSE pass_id)")]], /Hold gives Passes!UseRide_after something else than one id/],
    "a part that is given an id of a list" => [[[ASKS_AND_USES, "  /\\ \\E one \\in {7} : Passes!UseRide_allowed(passes_pass, one) /\\ passes_pass' = Passes!UseRide_after(passes_pass, one)\n"]], /Hold gives Passes!UseRide_after something else than one id/],
    "a part that is given what a fixed record names" => [[[ASKS_AND_USES, ASKS_AND_USES.gsub("pass_id", "sailing[7].pass_id")]], /Hold gives Passes!UseRide_after something else than one id/],
    "an id that nothing uses" => [[["\\in DOMAIN sailing\n  /\\ sailing' = [sailing EXCEPT ![sailing_id].aboard = @ + cars]", "\\in DOMAIN sailing \\/ TRUE\n  /\\ sailing' = [sailing EXCEPT ![1].aboard = @ + cars]"], ["Load(sailing_id, cars) ==\n  /\\ not_found:: sailing_id", "Load(sailing_id, cars) ==\n  /\\ 1"]],
                                  /Load takes sailing_id and Pinky can't see what it does with it/],
    "a value under another name" => [[["Passes_Renew(pass_id, rides) == Passes!Renew(pass_id, rides)", "Passes_Renew(id, rides) == Passes!Renew(id, rides)"]], /Passes!Renew calls its values id, rides, and Passes calls them pass_id, rides: use those names/],
    # The last points on #297: what an ASSUME may say, and by what a part's id is known.
    "an input that is a Nat" => [[["ASSUME Load_cars \\subseteq Int", "ASSUME Load_cars \\subseteq Nat"]], /Load takes cars from a constant whose ASSUME is narrower than its type: write \\subseteq Int .* invalid_input/],
    "an input with a second, narrower ASSUME" => [[["ASSUME Load_cars \\subseteq Int", "ASSUME Load_cars \\subseteq Int\nASSUME Load_cars \\subseteq 1..5"]], /Load takes cars from a constant whose ASSUME is narrower/],
    "an input without an ASSUME" => [[["ASSUME Load_cars \\subseteq Int\n", ""]], /Load takes cars from a constant without an ASSUME/],
    "another module's input that is a Nat" => [[], /Passes\.tla:\d+: Passes!Renew takes rides from a constant whose ASSUME is narrower/, [["ASSUME Renew_rides \\subseteq Int", "ASSUME Renew_rides \\subseteq Nat"]]],
    "another module's input that is one number" => [[["ASSUME Passes_Renew_rides \\subseteq Int", "ASSUME Passes_Renew_rides = {1}"]], /Crossings\.tla:\d+: Passes!Renew takes rides from a constant whose ASSUME is narrower/],
    "a part that is given one id of two in a list" => [[[ASKS_AND_USES, "  /\\ pass_id \\in DOMAIN passes_pass\n#{OPENED.sub("SET", "{pass_id, 7}")}"]], ONE_ID],
    "a part that is given an id of an empty list" => [[[ASKS_AND_USES, "  /\\ pass_id \\in DOMAIN passes_pass\n#{OPENED.sub("SET", "{}")}"]], ONE_ID],
    "a part that is given an id of two fixed lists" => [[[ASKS_AND_USES, "  /\\ pass_id \\in DOMAIN passes_pass\n#{OPENED.sub("SET", "({7} \\\\cup {8})")}"]], ONE_ID],
    "a part that is given a fixed id beside every other" => [[[ASKS_AND_USES, "  /\\ pass_id \\in DOMAIN passes_pass\n#{OPENED.sub("SET", "(Passes!PassIds_given \\\\cup {7})")}"]], ONE_ID],
    **{
      "asked of the state before it" => ["Spend_keeps(passes_pass, Passes!Spend_after(passes_pass, pass_id, left), pass_id)", "Spend_keeps(passes_pass, passes_pass, pass_id)"],
      "asked about something else" => ["left), pass_id)", "left), sailing_id)"],
      "asked of another state before it" => ["Spend_keeps(passes_pass,", "Spend_keeps(<<>>,"],
      "asked with a way out" => ["/\\ Passes!Spend_keeps", "/\\ TRUE \\/ Passes!Spend_keeps"],
      "turned round" => ["/\\ Passes!Spend_keeps", "/\\ ~Passes!Spend_keeps"],
      "that another part made" => ["Spend_keeps(passes_pass, Passes!Spend_after(passes_pass, pass_id, left), pass_id)", "Spend_keeps(passes_pass, Passes!UseRide_after(passes_pass, pass_id), pass_id)"]
    }.to_h do |name, (right, wrong)|
      ["what wasn't followed, #{name}", [[[ASKS_AND_USES, OPEN_RIDES.sub(right) { wrong }]], /Hold uses Passes!Spend_keeps on something else than/, SPEND]]
    end,
    "what wasn't followed, from a set of this spec" => [[[ASKS_AND_USES, OPEN_RIDES.sub("Passes!Spend_any_rides") { "Load_cars" }]], /Hold uses Passes!Spend_keeps on something else than/, SPEND],
    **{
      "what wasn't followed, from a narrower set" => [spend("Narrow", any: "{1}"), /Hold uses Passes!Narrow_keeps on something else than/],
      "a part that leaves nothing open for many rides" => [spend("Many2", after: "IF #{MANY} THEN left ELSE -1"), /Passes\.tla:\d+: Many2_keeps limits rides, which its part doesn't leave open/],
      "a part that leaves the other rides open" => [spend("Many3", after: "IF #{MANY} THEN left ELSE -1", keeps: "#{MANY} \\/ after[pass_id].rides >= 0"), /Many3_keeps limits rides/],
      "a part that leaves the other rides open, turned round" => [spend("Few2", after: "IF #{MANY} THEN -1 ELSE left", keeps: "#{FEW} \\/ after[pass_id].rides >= 0"), /Few2_keeps limits rides/],
      "what isn't a rule" => [spend("More", keeps: "after[pass_id].rides >= 1"), /More_keeps asks for something that isn't a rule of its module/],
      "what is asked of the state before" => [spend("Before", keeps: "before[pass_id].rides >= 0"), /Before_keeps asks for something that isn't a rule of its module/]
    }.transform_values { |(mine, theirs), words| [mine, words, theirs] },
    "what wasn't followed, asked of a state that it never makes" => [[[ASKS_AND_USES, OPEN_RIDES.sub("Spend_keeps(passes_pass, Passes!Spend_after(passes_pass, pass_id, left)") { "Spend_keeps(passes_pass, Passes!Spend_after(passes_pass, pass_id, -1)" }]], /Hold uses Passes!Spend_after and keeps nothing of it/, SPEND],
    "a part that is given an id of a fixed list that the other spec names" => [[[ASKS_AND_USES, "  /\\ pass_id \\in DOMAIN passes_pass\n#{OPENED.sub("SET", "Passes!Lucky")}"]], ONE_ID, [["\nRenew(", "Lucky == {7}\n\nRenew("]]],
    "a part that is given an id of a fixed table" => [[[ASKS_AND_USES, "  /\\ pass_id \\in DOMAIN passes_pass\n#{OPENED.sub("SET", "DOMAIN [n \\\\in {7} |-> 1]")}"]], ONE_ID],
    "a part that is given a number to try" => [[[ASKS_AND_USES, "  /\\ pass_id \\in DOMAIN passes_pass\n#{OPENED.sub("SET", "Load_cars")}"]], ONE_ID],
    "a part that is given the fixed field of a record" => [[[ASKS_AND_USES, "  /\\ pass_id \\in DOMAIN passes_pass\n#{ASKS_AND_USES.gsub("pass_id", "[item |-> 7, other |-> pass_id].item")}"]], ONE_ID],
    "a part that is given a field that the record lacks" => [[[ASKS_AND_USES, "  /\\ pass_id \\in DOMAIN passes_pass\n#{ASKS_AND_USES.gsub("pass_id", "[item |-> pass_id].pass")}"]], ONE_ID],
    "a new record behind a guard, in a form that isn't known" => [[["  /\\ sailing' = sailing @@ (sailing_id :> [aboard |-> 0])\n", "  /\\ there:: ~(sailing_id \\in DOMAIN sailing)\n  /\\ sailing' = [id \\in DOMAIN sailing \\cup {sailing_id} |-> [aboard |-> 0]]\n"],
                                                                  ["\\E sailing_id \\in SailingIds \\ DOMAIN sailing : Schedule", "\\E sailing_id \\in SailingIds_given : Schedule"]],
                                                                 /Schedule takes sailing_id from another set than the ids that no record has: write SailingIds \\ DOMAIN sailing/],
    "a promise that rests on records given as empty" => [[*WITHOUT_HOLDERS, ["====\n", "Fair_holders == WF_sailing(Passes!Holder_1 /\\ Next)\n====\n"]], /Fair_holders reads Passes!holder/],
    "an action in no list, about records given as empty" => [[*WITHOUT_HOLDERS, ["====\n", "Aside == Passes!Holder_1 /\\ sailing' = sailing\n====\n"]], /Aside reads Passes!holder/],
    # A part, and the aggregate that it is about.
    "a pass's part used on the holders" => [ON_HOLDERS, /Hold uses Passes!UseRide_after on something else than passes_pass/],
    "a part whose second parameter names nothing" => [[], /Hold uses Passes!UseRide_after on something else than the records of one aggregate/, [["UseRide_after(before, pass_id) == [before EXCEPT ![pass_id]", "UseRide_after(before, card_id) == [before EXCEPT ![card_id]"]]],
    "a part without a second parameter" => [[["  /\\ Passes!Print_allowed(passes_pass, pass_id)\n", "  /\\ Passes!Print_allowed(passes_pass, pass_id)\n  /\\ Passes!Open_allowed(passes_pass)\n"]], /Issue uses Passes!Open_allowed on something else than the records of one aggregate/, [["\nRenew(", "Open_allowed(before) == before = <<>>\n\nRenew("]]],
    "a part that names the wrong aggregate" => [[], /Hold uses Passes!UseRide_after on something else than passes_holder/, [["UseRide_after(before, pass_id) == [before EXCEPT ![pass_id]", "UseRide_after(before, holder_id) == [before EXCEPT ![holder_id]"]]],
    "a part that creates, used on the holders" => [[["passes_pass' = Passes!Print_after(passes_pass, pass_id)\n  /\\ UNCHANGED <<sailing, passes_holder", "passes_holder' = Passes!Print_after(passes_holder, pass_id)\n  /\\ UNCHANGED <<sailing, passes_pass"]], /Issue uses Passes!Print_after on something else than passes_pass/],
    "a whole call of another spec in a flow" => [[["  /\\ passes_pass' = Passes!Print_after(passes_pass, pass_id)\n  /\\ UNCHANGED <<sailing, passes_holder, crew_member>>", "  /\\ Passes!Renew(pass_id, 1)\n  /\\ UNCHANGED <<sailing, crew_member>>"]], /Issue changes passes_pass by a whole call of another spec/],
    # The neighbours: any record, and nothing that narrows them.
    "neighbours that never run" => [[[RULED, "#{RULED}\n      /\\ FALSE"]], /Neighbours_change has a condition that isn't about the new records/],
    "neighbours that wait for a sailing" => [[[RULED, "#{RULED}\n      /\\ sailing # <<>>"]], /Neighbours_change has a condition that isn't about the new records/],
    "neighbours that leave the others alone" => [[[RULED, "#{RULED}\n      /\\ \\A id \\in crew_member_ids : new_crew_member[id].holder_id \\in DOMAIN passes_holder"]], /Neighbours_change has a condition that isn't about the new records/],
    "a condition beside a rule about the new records" => [[["  /\\ record.name # \"\"", "  /\\ record.name # \"\"\n  /\\ FALSE"]], /Neighbours_change has a condition that isn't about the new records/],
    "neighbours with no ids" => [[["SUBSET Crew_MemberIds", "SUBSET {}"]], /Neighbours_change changes crew_member in another form: write/],
    "neighbours with a record that can't be" => [[["status: {\"active\", \"left\"}", "status: {}"]], /Neighbours_change changes crew_member in another form: write/],
    "neighbours that lose their records" => [[["new_crew_member @@ crew_member", "new_crew_member"]], /Neighbours_change changes crew_member in another form: write/],
    "neighbours that take the records of another aggregate" => [[["new_crew_member @@ crew_member", "new_crew_member @@ passes_holder"]], /Neighbours_change changes crew_member in another form: write/],
    "one neighbour at a time, and only from elsewhere" => [[[NEIGHBOURS, ONE_NEIGHBOUR.sub("Crew_MemberIds", "Crew_MemberIds_elsewhere")]], /Neighbours_change changes crew_member in another form: write/],
    "neighbours whose holder can only be a pass" => [[["holder_id \\in AnyId_given \\cup crew_member_ids", "holder_id \\in Passes!PassIds_given \\cup crew_member_ids"]], /Neighbours_change has a condition that isn't about the new records/],
    "neighbours with a rule for more ids than change" => [[["\\A member_id \\in crew_member_ids", "\\A member_id \\in Crew_MemberIds"]], /Neighbours_change has a condition that isn't about the new records/],
    "neighbours that take from an empty set too" => [[["\\E crew_member_ids \\in SUBSET Crew_MemberIds :", "\\E crew_member_ids \\in SUBSET Crew_MemberIds, none \\in {} :"]], /Neighbours_change takes a value from a set that no change uses/],
    "a rule that isn't written, and is false" => [[["NotFollowed(\"app/crew.rb:12\", TRUE)", "NotFollowed(\"app/crew.rb:12\", FALSE)"]], /Neighbours_change has a NotFollowed that isn't NotFollowed\("where", TRUE\)/],
    "a rule that isn't written, and says something" => [[["NotFollowed(\"app/crew.rb:12\", TRUE)", "NotFollowed(\"app/crew.rb:12\", sailing = <<>>)"]], /Neighbours_change has a NotFollowed that isn't NotFollowed\("where", TRUE\)/],
    "a rule that isn't written, and says nowhere" => [[["NotFollowed(\"app/crew.rb:12\", TRUE)", "NotFollowed(12, TRUE)"]], /Neighbours_change has a NotFollowed that isn't NotFollowed\("where", TRUE\)/],
    "a rule that isn't written, turned round" => [[["  /\\ record.name # \"\"", "  /\\ (record.name # \"\" => ~NotFollowed(\"app/crew.rb:14\", TRUE))"]], /Neighbours_change has a NotFollowed that isn't NotFollowed\("where", TRUE\)/],
    "a rule that isn't written, as a way out of one that is" => [[["  /\\ record.name # \"\"", "  /\\ (record.name # \"\" \\/ NotFollowed(\"app/crew.rb:14\", TRUE))"]], /Neighbours_change has a NotFollowed that isn't NotFollowed\("where", TRUE\)/],
    "neighbours that stop after a step" => [[["  /\\ record.name # \"\"", "  /\\ (record.name = \"\" \\/ TLCGet(\"level\") = 1)"]], /Neighbours_change asks TLC how far it is/],
    "a call that stops after a step" => [[[HOLDS, "  /\\ TLCGet(\"level\") = 1\n#{HOLDS}"]], /Hold asks TLC how far it is/],
    "a part whose result is thrown away" => [[["     /\\ passes_pass' = passes_pass_1\n     /\\ UNCHANGED <<passes_holder", "     /\\ passes_pass_1 = passes_pass_1\n     /\\ UNCHANGED <<passes_pass, passes_holder"]], /Board uses Passes!UseRide_after and keeps nothing of it/],
    "an aggregate of the app among what is outside" => [[["\nBoard(", "\nOutside == <<crew_member>>\n\nBoard("]], /crew_member is in Outside, and it is an aggregate of the app/],
    "a NotFollowed of its own" => [[], /Passes\.tla:\d+: it has a NotFollowed of its own/, [["\nRenew(", "NotFollowed(where, value) == FALSE\n\nRenew("]]],
    # Init, about the records of the other spec.
    "a pass that is there from the start" => [[["/\\ passes_pass = <<>>", "/\\ passes_pass = (1 :> [rides |-> 5])"]], /Init says something else of passes_pass, passes_holder than the Init of Passes/],
    "a start that says nothing of the holders" => [[[" /\\ passes_holder = <<>>", ""]], /Init says something else of passes_pass, passes_holder than the Init of Passes/],
    "a start with a way out" => [[["/\\ passes_pass = <<>>", "/\\ (passes_pass = <<>> \\/ passes_pass = (1 :> [rides |-> 5]))"]], /Init says something else of passes_pass, passes_holder than the Init of Passes/],
    # A condition of the neighbours that says nothing of the new record, in the words of one that does.
    "neighbours with a rule that is false for anyone" => [[["  /\\ record.name # \"\"", "  /\\ 1 = 2"]], /Neighbours_change has a condition that isn't about the new records/],
    # Next.
    "a filter in Next" => [[["Next == Operations \\/ Environment", "Next == (Operations \\/ Environment) /\\ sailing = <<>>"]], /Next has to be Operations \\\/ Environment, and nothing else/],
    "a call beside the lists in Next" => [[["Next == Operations \\/ Environment", "Next == Operations \\/ Environment \\/ Neighbours_change"]], /Next has to be Operations \\\/ Environment, and nothing else/],
    "a filter in the Next of the other spec" => [[], /Passes\.tla:\d+: Next has to be Operations \\\/ Environment/, [["Next == Operations \\/ Environment", "Next == Operations"]]],
    "values that are never tried" => [[["Renew_rides <- Passes_Renew_rides", "Renew_rides <- {}"]], /Passes!Renew never runs, since Passes!Renew_rides is given {}/],
    "a variable that a flow is silent about" => [[["UNCHANGED <<passes_holder, crew_member>>", "UNCHANGED passes_holder"]], /Board doesn't say what happens to crew_member/],
    "no neighbours" => [[["  \\/ Neighbours_change\n", ""]], /nothing says what else changes crew_member/],
    "neighbours that leave their records alone" => [[["crew_member' = new_crew_member @@ crew_member", "crew_member' = crew_member"]], /Neighbours_change leaves out crew_member/],
    "neighbours that change what has a spec" => [[["      /\\ UNCHANGED <<sailing, passes_pass, passes_holder>>", "      /\\ passes_pass' = <<>>\n      /\\ UNCHANGED <<sailing, passes_holder>>"]], /Neighbours_change changes passes_pass, whose own spec says/],
    "neighbours that are silent about a variable" => [[["UNCHANGED <<sailing, passes_pass, passes_holder>>", "UNCHANGED <<sailing, passes_pass>>"]], /Neighbours_change doesn't say what happens to passes_holder/],
    # A spec that uses Passes takes its parts from there. One of its own by that name is no copy, and Board may not use it.
    "a copy of a part" => [[["Schedule(sailing_id) ==", "Passes_UseRide_allowed(before, pass_id) == TRUE\nSchedule(sailing_id) =="], ["     /\\ Passes!UseRide_allowed(passes_pass, pass_id)\n     /\\ sailing'", "     /\\ Passes_UseRide_allowed(passes_pass, pass_id)\n     /\\ sailing'"]],
                           /Board uses Passes!UseRide_after without its _allowed/],
    MORE_ABOUT_HOLDERS => [WITHOUT_HOLDERS, /Passes!Sell needs Passes!holder/, ABOUT_HOLDERS],
    "a call that needs records given as empty" => [WITHOUT_HOLDERS, /Passes!Sell needs Passes!holder.*which this spec doesn't have/],
    "a rule about records given as empty" => [[*WITHOUT_HOLDERS, ["====\n", "Holders == Passes!Holder_1\n====\n"]], /Holders reads Passes!holder, which this spec doesn't have, so it can't check it/]
  }.freeze

  def test_the_connection_is_worked_out_and_each_mistake_is_named
    read = variants(**RIGHT.to_h { |name, mine| [name, [mine, { HALF_THERE => THEIR_HALF, OPEN_PART => SPEND, **IN_PART.transform_values(&:last) }.fetch(name, [])]] }, **PLANTED.transform_values { |mine, _, theirs| [mine, theirs || []] })
    modules = app(APP)
    connections = read.transform_values { |spec| TLA::Connection.new(spec, modules) }
    RIGHT.each_key do |name|
      connections.fetch(name).check("spec")
      assert_empty connections.fetch(name).unchecked, name
      assert_includes connections.fetch(name).remarks, "Neighbours_change keeps a rule that nobody has written yet, at app/crew.rb:12", name
    end
    PLANTED.each do |name, (_, words)|
      message = assert_no_answer(words) { connections.fetch(name).check("spec") }
      assert_match(%r{^  spec/\w+\.tla:\d+: }, message, name)
    end
    said = RIGHT.to_h { |name, _| [name, connections.fetch(name).remarks.reject { |one| one.include?("nobody has written yet") }] }.reject { |_, all| all.empty? }

    assert_equal({
                   "one neighbour at a time" => ["Neighbours_change changes one record of crew_member at a time, and one call may change several"],
                   "neighbours that never leave" => ["Neighbours_change tries only some values of crew_member's status, without left, and other modules may set others"],
                   "neighbours with one name" => ["Neighbours_change tries only some values of crew_member's name, and other modules may set others"]
                 }, said)
    without = connections.fetch("a call that needs records given as empty")

    assert_equal ["Passes!Holder_1"], without.unchecked
    # What only an action uses is asked of the action, and a rule stays one when an action uses it too.
    assert_equal %w[Passes!Holder_1 Passes!Holder_2 Passes!Holder_for Passes!Holder_stays], connections.fetch(MORE_ABOUT_HOLDERS).unchecked.sort
    refute_match(/Register/, assert_no_answer(/Sell/) { without.check("spec") }, "it changes holders alone, which aren't here")
    assert_no_answer(/Next: write these the way that pnk export tla does/) { connections.fetch("neighbours with no ids").check("spec") }
  end

  # Desk sells a pass and touches nothing of its own, so no other spec can have its flow whole.
  def test_a_flow_that_only_changes_what_others_have_is_named
    text = "---- MODULE Desk ----\nVARIABLE till\nOperations == FALSE\nEnvironment == FALSE\nNext == Operations \\/ Environment\n====\n"
    read = TLA::Reader.new(real_java).read(write("Desk.tla", text))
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
      module Desk
        extend Pinky::Module
        exposes :take_back
        class Till < Pinky::Aggregate; end
        class TakeBack < Pinky::Flow
          part Passes::LosePass
        end
      end
    RUBY
    connection = TLA::Connection.new(read, modules)

    assert_nil connection.check("spec")
    assert_equal ["Desk!TakeBack is in the code and not in Desk.tla, which is the one that can have it whole"], connection.remarks
  end

  # A module's requirements are about its own variables, and Outside lists what stands for something that isn't in the app.
  def test_requirements_and_what_is_outside_the_app
    write("CrossingsRequirements.tla", "---- MODULE CrossingsRequirements ----\nVARIABLES sailing, passes_letter\nSent == DOMAIN passes_letter = DOMAIN sailing\n====\n")
    text = "---- MODULE Crossings ----\nVARIABLES sailing, passes_letter\nINSTANCE CrossingsRequirements\nOutside == <<passes_letter>>\nOperations == FALSE\nEnvironment == FALSE\nNext == Operations \\/ Environment\n====\n"
    read = TLA::Reader.new(real_java).read(write("Crossings.tla", text))
    modules = app(APP)
    checked = ->(**changed) { TLA::Connection.new(read.with(modules: read.modules.merge("Crossings" => read.root.with(**changed))), modules).check("spec") }

    assert_nil checked.call
    assert_no_answer(/passes_letter is no aggregate of Passes/) { checked.call(definitions: read.root.definitions.reject { |one| one.name == "Outside" }) }
    assert_no_answer(/it EXTENDS CrossingsRequirements, which declares sailing, passes_letter/) { checked.call(extends: ["CrossingsRequirements"]) }
    needs = read.root.instances.fetch(0)
    swapped = needs.class.new(**needs.to_h, with: needs.with.merge("sailing" => needs.with.fetch("passes_letter")))
    assert_no_answer(/CrossingsRequirements is given passes_letter for sailing, and it should be sailing/) { checked.call(instances: [swapped]) }
  end

  # A spec written by hand, without the export: what each message says to write is accepted.
  def test_what_the_messages_say_to_write_is_right
    modules = app(APP)
    checked = ->(text) { TLA::Connection.new(TLA::Reader.new(real_java).read(write("Crossings.tla", text)), modules).check("spec") }
    wrong = <<~'TLA'
      ---- MODULE Crossings ----
      EXTENDS Integers, TLC
      CONSTANTS SailingIds, SailingIds_elsewhere, PassIds, Passes_HolderIds, OtherKinds, Names
      VARIABLE sailing
      AnyId_given == DOMAIN sailing \cup SailingIds_elsewhere \cup OtherKinds
      Init == sailing = <<>>
      Open(sailing_id, name) == sailing' = sailing @@ (sailing_id :> [name |-> name, pass_id |-> 0])
      Board(sailing_id, pass_id, holder_id) == sailing_id \in DOMAIN sailing /\ holder_id # pass_id /\ sailing' = [sailing EXCEPT ![sailing_id].pass_id = pass_id]
      Operations ==
        \/ \E sailing_id \in SailingIds, name \in Names : Open(sailing_id, name)
        \/ \E sailing_id \in SailingIds, pass_id \in PassIds, holder_id \in Passes_HolderIds : Board(sailing_id, pass_id, holder_id)
      Environment == FALSE
      Next == Operations \/ Environment
      ====
    TLA
    message = assert_no_answer(/Board takes sailing_id/) { checked.call(wrong) }

    assert_includes message, "Open takes sailing_id from SailingIds, which has ids that aren't made yet: write SailingIds \\ DOMAIN sailing for a new record, " \
                             "or else DOMAIN sailing \\cup SailingIds_elsewhere."
    assert_includes message, "Board takes pass_id from PassIds, the ids of Passes that this spec has no records of: write AnyId_given."
    assert_includes message, "Board takes holder_id from Passes_HolderIds, the ids of Passes that this spec has no records of: write AnyId_given."
    assert_includes message, "Open takes name from a constant without an ASSUME: write \\subseteq Int for a number or \\subseteq STRING for a text"

    # In one file with the passes, their ids have the module's name.
    one_file = wrong.sub("VARIABLE sailing", "VARIABLES sailing, passes_pass")

    assert_no_answer(/Board takes pass_id from PassIds, and the ids of passes_pass are called Passes_PassIds here: use that name/) { checked.call(one_file) }

    right = wrong.sub("VARIABLE sailing", "ASSUME Names \\subseteq STRING\nVARIABLE sailing").sub("\\in PassIds", "\\in AnyId_given").sub("\\in Passes_HolderIds", "\\in AnyId_given")
    right = right.sub("\\in SailingIds, name", "\\in SailingIds \\ DOMAIN sailing, name").sub("\\in SailingIds, pass_id", "\\in DOMAIN sailing \\cup SailingIds_elsewhere, pass_id")

    assert_nil checked.call(right)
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
    # Passes says that a call of Crossings changes a holder, and neither Crossings nor Desks says so.
    passes = read.modules.fetch("Passes")
    register = passes.definitions.find { |one| one.name == "Register" }
    environment = passes.definitions.find { |one| one.name == "Environment" }
    branch = passes.definitions.find { |one| one.name == "Operations" }.body.parts.find { |part| calls(part).include?("Register") }
    renamed = branch.with(parts: [branch.parts.fetch(0), branch.parts.fetch(1).with(value: "Crossings_Schedule")])
    disagrees = passes.with(definitions: [*(passes.definitions - [environment]), register.with(name: "Crossings_Schedule"), environment.with(body: renamed)])
    assert_no_answer(/Desks\.tla:\d+: Crossings!Schedule leaves passes_holder as it is, and the spec that has it says that Crossings!Schedule changes it/) { checked.call(Passes: disagrees) }
    passes = crossings.instances.fetch(0)
    swapped = passes.class.new(**passes.to_h, with: passes.with.merge("pass" => passes.with.fetch("holder")))
    message = assert_no_answer(/Passes is given passes_holder for pass, and it should be passes_pass/) { checked.call(Crossings: crossings.with(instances: [swapped])) }
    assert_equal 1, message.scan(".tla:").size
    # Desks reaches the passes directly and through Crossings. A second variable for them, given to Crossings, is named.
    mine = desks.instances.find { |one| one.of == "Crossings" }
    second = mine.class.new(**mine.to_h, with: mine.with.merge("passes_pass" => mine.with.fetch("sailing").with(value: "passes_card")))
    message = assert_no_answer(/Desks\.tla:\d+: Crossings is given passes_card for passes_pass, and it should be passes_pass/) do
      checked.call(Desks: desks.with(variables: desks.variables.merge("passes_card" => 1), instances: desks.instances.map { |one| one == mine ? second : one }))
    end
    assert_match(/passes_card is no aggregate of Passes/, message)
  end

  # Passes has its half of Board, and records of Desks, whose spec is beside it. Without a Reader, neither can be compared, so neither passes.
  def test_half_of_a_flow_and_a_copy_are_refused_without_a_reader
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
    refused.call(/it has records or parts of Desks, and doesn't use Desks\.tla, so its own copy of those has nothing to compare it with here/)
  end

  # tickoff's RemoveFile: its code looks up the owner in other modules, and a spec written by hand has a constant in that place.
  def test_a_flow_without_the_records_that_its_code_reads_is_named
    text = <<~'TLA'
      ---- MODULE Files ----
      EXTENDS Integers
      CONSTANTS FileIds, FileIds_elsewhere, Owner
      VARIABLE file
      Init == file = <<>>
      Remove(file_id) == file_id \in DOMAIN file /\ Owner = 1 /\ file' = [file EXCEPT ![file_id].status = "removed"]
      Operations == \E file_id \in DOMAIN file \cup FileIds_elsewhere : Remove(file_id)
      Environment == FALSE
      Next == Operations \/ Environment
      ====
    TLA
    source = <<~RUBY
      module Tasks
        extend Pinky::Module
        exposes :owner_of_task, to: :flows
        class Task < Pinky::Aggregate; field :owner, String; end
        class OwnerOfTask < Pinky::Operation
          reads Task
          answers :owner
        end
      end
      module Files
        extend Pinky::Module
        exposes :remove
        class FileRemoved < Pinky::Event; end
        class File < Pinky::Aggregate; end
        class RemoveFile < Pinky::Operation
          changes File
          emits FileRemoved
          def decide(_file, _input) = [FileRemoved.new]
        end
        class Remove < Pinky::Flow
          part RemoveFile
          part Tasks::OwnerOfTask
        end
      end
    RUBY
    read = TLA::Reader.new(real_java).read(write("Files.tla", text))
    connection = TLA::Connection.new(read, app(source))

    assert_nil connection.check("spec")
    assert_equal ["Remove uses Tasks's task in the code, and this spec has no such records"], connection.remarks

    right = TLA::Connection.new(read, app(source, { "\n    part Tasks::OwnerOfTask" => "" }))

    assert_nil right.check("spec")
    assert_empty right.remarks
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
    # A spec with plain ids needs its OtherKinds line too, also in a spec that has none of its own. The line named is the one
    # that the connection takes, and its twin with another set is named there.
    write("Passes.tla", "---- MODULE Passes ----\nCONSTANTS PassIds, OtherKinds\nVARIABLE pass\n====\n")
    { "CONSTANT Passes_PassIds" => "{}", "CONSTANTS SailingIds, (* Passes_HolderIds, *) Passes_PassIds, Load_cars,\n  SailingIds_elsewhere" => "SailingIds \\cup SailingIds_elsewhere" }.each do |constants, others|
      connected = "Passes == INSTANCE Passes WITH PassIds <- Passes_PassIds, pass <- passes_pass"
      write("Crossings.tla", "---- MODULE Crossings ----\n#{constants}\nVARIABLES sailing, passes_pass\n#{connected}\n====\n")
      message = assert_no_answer(/An INSTANCE doesn't say what to take for OtherKinds of Passes\./) { TLA::Reader.new(java).read(spec) }

      assert_includes message, "  Passes == INSTANCE Passes WITH OtherKinds <- #{others}\n"
      { others => [], "Passes_OtherKinds" => ["Passes is given Passes_OtherKinds for OtherKinds, and the ids that it has no name for are #{others}"] }.each do |given, problems|
        write("Crossings.tla", "---- MODULE Crossings ----\n#{constants}, Passes_OtherKinds\nVARIABLES sailing, passes_pass\n#{connected}, OtherKinds <- #{given}\n====\n")
        read = TLA::Reader.new(java).read(spec)

        assert_equal problems, TLA::Connection::Links.new(read, [], []).problems.map(&:last), given
      end
    end
    # A spec that declares OtherKinds gives it by its name, which leaves out its sailings. SANY doesn't miss it, and the line that is
    # named has it too. Its twin is the line that SANY misses, alone.
    constants = "CONSTANTS SailingIds, Passes_PassIds, OtherKinds"
    # The second INSTANCE is another one.
    second = "Before == INSTANCE Passes WITH PassIds <- {}, pass <- <<>>, OtherKinds <- {}"
    write("Crossings.tla", "---- MODULE Crossings ----\n#{constants}\nVARIABLES sailing, passes_pass\nPasses == INSTANCE Passes WITH PassIds <- Passes_PassIds\n#{second}\n====\n")
    message = assert_no_answer(/An INSTANCE doesn't say what to take for pass of Passes\./) { TLA::Reader.new(java).read(spec) }

    assert_includes message, "  Passes == INSTANCE Passes WITH pass <- passes_pass, OtherKinds <- SailingIds \\cup OtherKinds\n"
    { ", OtherKinds <- SailingIds \\cup OtherKinds" => [], "" => ["Passes is given OtherKinds for OtherKinds, and the ids that it has no name for are SailingIds \\cup OtherKinds"] }.each do |given, problems|
      write("Crossings.tla", "---- MODULE Crossings ----\n#{constants}\nVARIABLES sailing, passes_pass\nPasses == INSTANCE Passes WITH PassIds <- Passes_PassIds, pass <- passes_pass#{given}\n====\n")
      read = TLA::Reader.new(java).read(spec)

      assert_equal problems, TLA::Connection::Links.new(read, [], []).problems.map(&:last), given
    end
    # With its OtherKinds line there, the line that is named leaves it out.
    write("Crossings.tla", "---- MODULE Crossings ----\n#{constants}\nVARIABLES sailing, passes_pass\nPasses == INSTANCE Passes WITH PassIds <- Passes_PassIds,\n  OtherKinds <- SailingIds \\cup OtherKinds\nAnyId == OtherKinds\n====\n")
    message = assert_no_answer(/An INSTANCE doesn't say what to take for pass of Passes\./) { TLA::Reader.new(java).read(spec) }

    assert_includes message, "  Passes == INSTANCE Passes WITH pass <- passes_pass\n"
    # Without sailings, OtherKinds by its name is right, and no line is named for it.
    write("Crossings.tla", "---- MODULE Crossings ----\nCONSTANTS Passes_PassIds, OtherKinds\nVARIABLES sailing, passes_pass\nPasses == INSTANCE Passes WITH PassIds <- Passes_PassIds\n====\n")
    message = assert_no_answer(/An INSTANCE doesn't say what to take for pass of Passes\./) { TLA::Reader.new(java).read(spec) }

    assert_includes message, "  Passes == INSTANCE Passes WITH pass <- passes_pass\n"
  end

  private

  # Desks takes from Crossings what it says about the passes.
  def chain
    crossings = File.read("#{SPECS}/Crossings.tla")
    others = "crossings_sailing, passes_pass, passes_holder, crew_member"
    ids = crossings[/^CONSTANTS (.*?)^ASSUME/m, 1].strip.sub("SailingIds, SailingIds_elsewhere", "Crossings_SailingIds, Crossings_SailingIds_elsewhere")
    named = crossings.scan(/^Passes_\w+\(.*$/).map { |line| line.sub("<<sailing,", "<<desk, crossings_sailing,") }
    write("Crossings.tla", crossings)
    write("Passes.tla", File.read("#{SPECS}/Passes.tla"))
    TLA::Reader.new(real_java, sany: TLA::SANY.new(real_java, tools: tools(real_java))).read(write("Desks.tla", <<~TLA))
      ---- MODULE Desks ----
      EXTENDS Integers, TLC, Pinky
      CONSTANTS DeskIds, DeskIds_elsewhere, #{ids}
      ASSUME Load_cars \\subseteq Int
      ASSUME Passes_Renew_rides \\subseteq Int
      VARIABLES desk, #{others}
      Crossings == INSTANCE Crossings WITH sailing <- crossings_sailing, SailingIds <- Crossings_SailingIds,
                     SailingIds_elsewhere <- Crossings_SailingIds_elsewhere, OtherKinds <- DeskIds \\cup DeskIds_elsewhere \\cup OtherKinds
      #{crossings[/^Passes == INSTANCE.*?(?=^SailingIds_given)/m].sub("SailingIds \\cup SailingIds_elsewhere", "DeskIds \\cup DeskIds_elsewhere \\cup Crossings_SailingIds \\cup Crossings_SailingIds_elsewhere")}
      AnyId_given == DOMAIN desk \\cup DeskIds_elsewhere \\cup Crossings!SailingIds_given \\cup Passes!PassIds_given \\cup Passes!HolderIds_given
                       \\cup DOMAIN crew_member \\cup Crew_MemberIds_elsewhere \\cup OtherKinds
      Init == desk = <<>> /\\ crossings_sailing = <<>> /\\ passes_pass = <<>> /\\ passes_holder = <<>> /\\ crew_member = <<>>
      Open(desk_id) == desk' = desk @@ (desk_id :> [number |-> 1]) /\\ UNCHANGED <<#{others}>>
      Crossings_Schedule(sailing_id) == Crossings!Schedule(sailing_id) /\\ UNCHANGED desk
      Crossings_Board(sailing_id, pass_id) == Crossings!Board(sailing_id, pass_id) /\\ UNCHANGED desk
      Crossings_Hold(sailing_id, pass_id) == Crossings!Hold(sailing_id, pass_id) /\\ UNCHANGED desk
      Crossings_Load(sailing_id, cars) == Crossings!Load(sailing_id, cars) /\\ UNCHANGED desk
      Crossings_Issue(pass_id) == Crossings!Issue(pass_id) /\\ UNCHANGED desk
      #{named.join("\n")}
      #{crossings[/^Crew_Member_any ==.*?(?=^Passes_Renew)/m].sub("<<sailing,", "<<desk, crossings_sailing,")}
      Operations == \\E desk_id \\in DeskIds \\ DOMAIN desk : Open(desk_id)
      Environment ==
        \\/ \\E sailing_id \\in Crossings_SailingIds \\ DOMAIN crossings_sailing : Crossings_Schedule(sailing_id)
        \\/ \\E sailing_id \\in Crossings!SailingIds_given, pass_id \\in Passes!PassIds_given : Crossings_Board(sailing_id, pass_id)
        \\/ \\E sailing_id \\in Crossings!SailingIds_given, pass_id \\in Passes!PassIds_given : Crossings_Hold(sailing_id, pass_id)
        \\/ \\E sailing_id \\in Crossings!SailingIds_given, cars \\in Load_cars : Crossings_Load(sailing_id, cars)
        \\/ \\E pass_id \\in Passes_PassIds \\ DOMAIN passes_pass : Crossings_Issue(pass_id)
      #{crossings[/^Environment ==\n(.*?)(?=^Sailing_1)/m, 1]}====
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

  # Each variant of the two specs, as Spec data, from one start of SANY. What a variant changes is at the end of its file, under a
  # name with its number, and takes the place of the right one in what was read.
  def variants(planted) = planted.each_slice(40).map { |some| read_together(some.to_h) }.reduce(:merge)

  # Not all in one text: SANY's XML of it would take too long to read on a busy machine.
  def read_together(planted)
    texts = %w[Crossings Passes].each_with_index.to_h { |file, at| [file, changed(file, planted.transform_values { |changes| changes.fetch(at) })] }
    read = TLA::Reader.new(real_java, sany: TLA::SANY.new(real_java, tools: tools(real_java))).read(path("Crossings.tla"))
    planted.keys.each_with_index.to_h do |name, at|
      [name, read.with(modules: read.modules.to_h { |file, unit| [file, variant(unit, texts.fetch(file).fetch(name), at)] })]
    end
  end

  # What each variant makes of this file. Writes one with the definitions of them all.
  def changed(file, planted)
    right = File.read("#{SPECS}/#{file}.tla")
    texts = planted.transform_values do |changes|
      changes.reduce(right) { |text, (from, to)| text.gsub(from) { to }.tap { |changed| refute_equal text, changed, "#{from.inspect} isn't there" } }
    end
    more = texts.values.each_with_index.flat_map do |text, at|
      (defined(text).to_a - defined(right).to_a).map { |name, written| defined(right).key?(name) ? written.sub(name) { "#{name}__#{at}" } : written }
    end
    more += texts.values.flat_map { |text| assumed(text) - assumed(right) }
    declared = texts.values.flat_map { |text| variables(text) }.uniq
    named = texts.values.flat_map { |text| constants(text) - constants(right) }.uniq
    write("#{file}.tla", right.sub(/^CONSTANTS /) { ["CONSTANTS", *named.map { |name| "#{name}," }, ""].join(" ") }.sub(/^VARIABLES .*$/, "VARIABLES #{declared.join(", ")}").sub(/^====$/) { "#{more.uniq.join("\n")}\n====" })
    texts
  end

  def defined(text) = text.scan(DEFINED).flatten.zip(text.to_enum(:scan, DEFINED).map { Regexp.last_match(0) }).to_h
  def assumed(text) = text.scan(/^ASSUME .*$/)
  def constants(text) = text[/^CONSTANTS (.*?)^(?:ASSUME|VARIABLES)/m, 1].scan(/\w+/)
  def variables(text) = text[/^VARIABLES (.*)$/, 1].split(", ")

  def variant(unit, text, number)
    parts = %i[definitions instances].to_h do |kind|
      found = unit.public_send(kind).to_h { |one| [one.name, one] }
      [kind, defined(text).keys.filter_map { |name| (found["#{name}__#{number}"] || found[name])&.then { |one| one.class.new(**one.to_h, name:) } }]
    end
    lines = File.readlines(path("#{unit.name}.tla"), chomp: true)
    assumptions = unit.assumptions.select { |one| assumed(text).include?(lines.fetch(one.line - 1)) }
    unit.with(assumptions:, constants: unit.constants.slice(*constants(text)), variables: unit.variables.slice(*variables(text)), **parts)
  end
end
