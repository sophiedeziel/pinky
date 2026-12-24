<img src="assets/logo.png" width="96" alt="">

# Pinky

Pinky is a Ruby framework where every operation is a contract. Rules about stored state are declared once and
enforced at runtime, explored by a bounded model checker, and proved with Z3. The code that runs in production is
the code that is checked.

This repository is the framework's home: its libraries, its documentation and its RFCs. Apps built on Pinky live in
their own repositories and pin a released version.

## How decisions are made

Every major change starts as an RFC in [`rfc/`](rfc/). The RFC is opened as a pull request, the apps that use Pinky
discuss it in its comments, and the product owner approves or rejects it. Code that implements an accepted RFC links
back to it.

## Status

Starting fresh. Pinky began as a prototype inside a sample shop
([sophiedeziel/pinky-shop-sample](https://github.com/sophiedeziel/pinky-shop-sample), private), which stays as the
reference and archive of what that prototype learned. No code is copied from it: this framework is written from
scratch, with the prototype's lessons carried in its RFCs and its maintainers' instructions.
