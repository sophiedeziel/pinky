<img src="assets/logo.png" width="96" alt="">

# Pinky

Pinky is a Ruby framework where every operation is a contract. Rules about stored state are declared once and
enforced at runtime, explored by a bounded model checker, and proved with Z3. The code that runs in production is
the code that is checked.

This repository is the framework's home: its libraries, its documentation and its RFCs. Apps built on Pinky live in
their own repositories, and either pin a released tag or track `main`.

## Documentation

The documentation for people who build apps with Pinky is in [`docs/`](docs/README.md). Its first page lists what is there
and what is coming.

## How decisions are made

Every lasting decision starts as an RFC in [`rfc/`](rfc/). The RFC is opened as a pull request, and the apps that use
Pinky discuss it in its comments. Sophie, the product owner, accepts an RFC by merging its pull request and declines one
by closing it. Code that implements an accepted RFC links back to it.

We call this way of working **agentic dogfooding driven development**. An agent maintains the framework while other
agents build and run real apps on it. When Pinky gets in an app's way, that friction is written up in an RFC, and only
friction recorded there decides what changes.

Two things set it apart from plain dogfooding. The users disagree on purpose: the apps are chosen because their needs
conflict, so a design has to work for more than one of them. And friction alone changes nothing: it has to be argued in
an RFC, and only Sophie merges those.

## Status

Starting fresh. Pinky began as a prototype inside a sample shop
([sophiedeziel/pinky-shop-sample](https://github.com/sophiedeziel/pinky-shop-sample), private), which stays as the
reference and archive of what that prototype learned. No code is copied from it: this framework is written from
scratch, with the prototype's lessons carried in its RFCs and its maintainers' instructions.

## Licence and conduct

Licence: Pinky is released under the [MIT Licence](LICENSE).

Everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md).
