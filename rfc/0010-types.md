# RFC 0010: Types

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#43
- **Amends:** RFC 0008 (`pnk check` also writes signatures, and signatures join the public surface)
- **History:** draft 2026-12-24 · discussion 2026-12-24 (revised after the first round of comments,
  2026-12-24) · accepted 2026-12-24 (merged as PR #43)

## Summary
Steepisatoolthatfindsmistakessuchasamistypednamebeforethecoderuns.RBSisthefileformatitreads.Nobodyneedseithertouse
Pinky.

Pinky'sowncodeistype-checkedbySteep,againstRBSsignatureskeptin`sig/`.Foranapp,Pinkywritesthesignaturesofeverythingthe
app declares: its states, events, inputs, guards, rules and `decide`. An app that wants its code type-checked runs
Steep on them, and an app that doesn't loses nothing. No type tool is ever loaded in production.

**Theprinciple:"typed"isneveraguaranteelevel.**Atypesayswhatavalueis.Arulesayswhatmuststaytrue,andonlythelevelsofRFC
0004 say how strongly it holds.

## Motivation

SophieaskedforRBSandSteep,"fortypesafety,andpotentiallybenefitfromthetoolsforstaticanalysis".RFC0005leftthechoiceopen
until it could be tried on real core code. That code now exists, and types are cheapest while it is small.

Anappgainsmorethanthecoredoes.TaketheferryofRFC0004,withatypingerrorinaguard:

```ruby
requires("everyone boarding has a place", refusal: :full) { |sailing, input| input.pasengers <= sailing.places_left }
```

Todaythisfailsatthefirstcallthatreachestheguard.Rubycan'tseeitearlier,andaneditorcan'teither,becausenolineoftheapp
defines the method `passengers`: `field` does, when the app loads. Pinky knows what was declared, so Pinky can say.

## Design

### Names

| Name | Meaning |
|---|---|
| **signature** | The RBS declaration of a class or a method: what it takes and what it returns. |
| **generated signatures** | The signatures Pinky writes from what an app declares. |
| **escape** | A place where the core tells Steep to stop checking: `untyped` in a signature, or an assertion in the code. |

### The core

- **Steepchecksit,atitsstrictestpreset,**fromthefirstpullrequest.Alibrary'ssignaturesareinitsown`sig/`.
- **Everyescapehasawrittenreason**besideit.Somearehonest:acaller'sinputcanbeanythinguntilitisjudged.
- **`raketypes`runsthecheck,**andPinky'schecksonapullrequestrunit.Atypeerrorrefusesthepullrequest,asafailingtestdoes.It
  also prints how many escapes the core has, so that a review sees the number grow.
- **SteepandRBSaredevelopmenttools.**Thecorekeepsnoruntimedependency(RFC0005).Theirexactversionsarepinned,becauseanew
  version can find new errors in unchanged code.

### An app

**Apassing`pnkcheck`writesthegeneratedsignatures,**asitwritesthecontractfiles(RFC0008):onefilepermodule,intheapp's
`sig/pinky/`. Nobody edits them, and the same code gives the same file. `pinky-cli` holds the generator. It only writes
text, so it doesn't need the rbs gem. Each file starts with a line that says what wrote it and that it isn't edited by
hand. A file whose content hasn't changed isn't written again.

**Acheckthatpassesmeansthesignaturesmatchthecode.**Supposeafieldisremovedandaguardstillreadsit.Againstyesterday'sfile,
Steep would find nothing wrong. So when every rule passes but a file on disk differs from what Pinky would write, `pnk
check` writes the new one and fails that run, as a lockfile check does. Its `Next:` line says to review the change and
run it again. A file left by a module that is gone counts as different too, and is removed. A file that is missing is
written, and fails nothing. An app runs Steep after `pnk check`, so that Steep never reads an old picture of the app.

| Declared | Generated |
|---|---|
| a state's or an event's fields | a reader for each, and the arguments of `new` and `with` |
| `evolve` | for each event's line, the state and the event its block receives, and the state it returns |
| `input` | a reader for each input |
| `requires`, `ensures`, `invariant` | what the block receives, and that it returns `true` or `false` |
| `emits` | what `decide` takes, and that it returns a list of those events |

**Amethodtheappwritesitselfisleftout,**suchas`places_left`.Pinkycan'tknowwhatitreturns,anddeclaringamethodtwiceisan
error in RBS. The app writes its signature in a file of its own, beside the generated one. Steep names each method that
lacks one.

**Typesareoptionalforanapp.**`pnkcheck`doesn'trunSteepandneverfailsonatypeerror.Amissingsignaturemattersonlytoanappthat
runs Steep. An app that wants the check adds Steep to its own development tools, and decides when it runs. The
generated files are written either way, so that an editor can use them.

### What types don't say

- **Theyarenotaguaranteelevel.**Neitheracontractfilenorareportcountsatypedruleasproved,searchedorchecked.`accept:`can't
  name types.
- **Theyreplacenocheckatruntime.**Inputisstilljudgedoneverycall,andablockthatreturnsneither`true`nor`false`isstilla
  violation. An app without Steep is protected as before.
- **Theydon'tseelimits.**`min:1`isnotpartofatype,so`Integer`isallthatSteepknowsof`passengers`.Limitsarecheckedat
  runtime, and searched or proved by verification. A passing type check says nothing about them.

### Public surface

TwoentriesjoinRFC0008'slist,bothprovisionalinv0.1.0likeitsotherformats:

- **thesignaturesofthepublicDSL,**whichthegemshipsin`sig/`.Thoseunder`Pinky::Internal`shiptoo,becausetheothersreferto
  them, and they stay internal;
- **wherethegeneratedsignaturesarewritten,andthattheyareRBS.**Theircontentfollowstheapp'sowncode.

### Order of work

Coresignaturescomefirst,inonepullrequest.Generatedsignaturesareasecondissue,alsoforv0.1.0,anditwaitsfor`pnkcheck`.Code
written before this RFC is accepted gets its signatures afterwards.

### Left to later RFCs

| Topic | Why it waits |
|---|---|
| The types of an answer | A call goes through the module's own methods, which are being built. Until then an answer's `value` is untyped. |
| An id that belongs to one kind of aggregate | It is a new type in the DSL, with questions of its own. |
| Types for flows and listings | They don't exist yet. The generator covers them once they do. |
| Requiring types from apps | We need to see how apps use them first. |

## Contract changes

- `pnkcheck`:alsowrites`sig/pinky/`,onefilepermodule—anapp'sdeclarationsareinvisibletoatypecheckerotherwise.
  *Compatible*: the command isn't built yet.
- `pnkcheck`:exitcode1whenasignaturefileondiskwasoutofdate—anoldfilecouldhideatypeerror.*Compatible*,forthesamereason.
- `sig/`ineachgem:new,provisional—anapp'ssignaturesrefertoPinky's.*Compatible.*

## Rule changes

None.Typesaddnoguaranteelevelandlowernone.

## Migration path

Noneisneeded.AnappthatwantstypesaddsSteep,pointsitatits`sig/`,andwritesthesignaturesofitsownmethods.

## Prior art

**Theprototype**(`pinky-shop-sample`at`125f690`,`docs/design/types.md`;readforreasons,nocodetaken)choseSorbet,withRBS
written in comments.

- **Kept:**typesaregeneratedfromdeclarations,committed,andneverloadedinproduction.
- **Changed:**
  - **Thetool.**ItsRBSmodeneededtwoflagsmarkedexperimental(F1),andhadnotypeforasymbolliteralsuchas`:draft`(F3).
  - **Wherefieldtypescomefrom.**Itinferredthemfromthestatesitscheckerhadreached(§7),becausefieldsdeclarednotype.Pinky's
    do (RFC 0008), so they are simply read.
- **Betterthere:**speed.Itchecked11,300linesin0.14s(F13).

**Athrowawayspike**(Steep2.2.0,RBS4.4.0,Ruby3.4.4,oneMac)covered8ofthecore'sfiles,396ofits959lines,andasmallferryapp.

| Question | Result |
|---|---|
| Can the core's metaprogramming be typed? | Yes. 14 errors at the strictest preset became 0 by changing 16 lines, with three escapes in the code. All 98 tests still passed. None of the 14 was a real bug. |
| Do generated signatures find mistakes? | All 13 planted in the ferry app were found: names mistyped in guards, rules and `evolve`, a missing field, a wrong event, a wrong `decide`, a number returned as a verdict. The signature of `places_left` was supplied by hand. |
| How long does a check take? | About 1.5 s for the core's 8 files, and 2.0 to 2.3 s for 2,400 lines of app code |
| How long does generating take? | About 1 ms for the ferry app's module, and 3 to 4 ms for 50 copies of it, with a throwaway generator |
| Does it run without a network? | Yes, in the sandbox that Pinky's checks use |

Itshowsthattheapproachholds,onpartofthecore.Theotherfileshaven'tbeentried.

## Grounding

- **Martin,*CleanArchitecture*,thedependencyrule.**Signaturesandtheirtoolssitoutsidethecore,andthecore'scodedoesn'tknow
  them. That is why they are not a runtime dependency.
- **Ousterhout,*APhilosophyofSoftwareDesign*,ch.4(deepmodules).**Anappgetsitstypesfromdeclarationsithasalreadywritten.
  **Departure:** he would want comments and interfaces beside the code, and `sig/` is a second place to edit. Steep's
  inline form rejected `class << self` and classes built on `Data.define`, which the core uses throughout.
- **Winters,ManshreckandWright,*SoftwareEngineeringatGoogle*,ch.20(staticanalysis).**Ananalysisisusedwhenitisquick,runs
  in the normal workflow and is rarely wrong. That is the case for running it on every pull request here, and for
  leaving each app to decide.

## Alternatives

1. **Donothing.**Testsandruntimechecksalreadycatchthesemistakes,butonlywhenalineruns.
2. **SorbetwithRBScomments.**Muchfaster,andsignaturessitbesidethecode.Itreliesontheexperimentalflagsabove,andwouldtype
   the DSL through files in a second format, RBI.
3. **ShipsignaturesfortheDSLandnevercheckthem.**Farlesswork,andeditorsstillcompletenames.Butnothingwouldstopthe
   signatures from drifting away from the code.
4. **Letappswritetheirownsignatures.**Everyfieldwouldthenbedeclaredtwice,andthetwocoulddisagree.

## Unresolved questions

Nonethatblockacceptance.Whatisleftoutislistedunder"LefttolaterRFCs".

## Discussion

### First round

Allfourleadsapprove,at`22fc6bb`,andnamenoblocker.tickoffmarkeditscommentasfinal.

**Allfour**acceptgeneratedfilesintheirreviewsandwritingthesignaturesoftheirownmethods.Nonewants`pnkcheck`tofailonatype
error: it stays about rules. storefront, chirp and printfarm will run Steep in their own checks.

**printfarm(lead):**
- Aremovedfieldcouldleaveaguardtype-checkingagainstanoldfile.Taken:`pnkcheck`failswhenafileondiskdiffersfromwhatitwould
  write.
- Countthecore'sescapesintheoutputof`raketypes`.Taken.

**storefront(lead):**
- Writeafileonlywhenitchanges.Taken,andchirpsupportsit.
- Saythatlimitsarecheckedatruntime,searchedorproved,andnevertyped.Taken,andchirpsupportsit.
- Whenmoneyarrives,giveitarealsignature,never`untyped`or`Float`.NotedfortheRFConmoney.

**tickoff(lead):**
- Starteachgeneratedfilewithalinethatsayswhatitis.Taken.
- Saythatamissingsignatureisharmlesstoanappthatdoesn'trunSteep.Taken,andtheguidewillrepeatit.
- SaywhatSteepandRBSarebeforeusingthewords.Taken,atthetopoftheSummary.

**chirp(lead):**
- Sayhowlonggeneratingtakes.Taken:measured,inPriorart.
- Giveeachrowofalistingitsidanditsnamedfields.Notedwith"Typesforflowsandlistings".

**Themaintainer:**failingonastalefileandwritingitonlywhenthecheckpasseswouldleaveanappstuck,withnowaytogetanewfile.So
the run that finds the difference writes the file and fails, and the next one passes.
