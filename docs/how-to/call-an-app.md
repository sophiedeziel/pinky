# Call an app from other code

This page calls an app's modules from code that isn't part of it, such as a web server, a job or a script. The examples use
the app that [`pnk new`](../reference/pnk.md#pnk-new-name) creates.

## 1. Load the app once

```ruby
require_relative "app"
```

Do it when the program starts. `app.rb` loads every module.

**The data is in memory.** It is lost when the process ends, and two processes don't share it. So run your server as one
process for now. It can have several threads: Pinky runs their calls one at a time.

## 2. Read the answer

Every call gives an answer. Ask it `ok?` first:

```ruby
answer = Passes.issue(rides: 10)
if answer.ok?
  puts "Pass created: #{answer.value[:pass_id]}"
else
  puts answer.refusal.message
end
```

| Method | When accepted | When refused |
|---|---|---|
| `ok?` | `true` | `false` |
| `value` | A hash, or an array of hashes for a listing | `nil` |
| `refusal` | `nil` | The refusal |

A refusal is a normal answer, and never raised. It has three parts:

| Method | What it is | Use it to |
|---|---|---|
| `code` | A Symbol, such as `:not_enough_rides` | Decide what your program does |
| `message` | A sentence. Its wording may change in any release of Pinky. | Show or log. It can repeat what the sender typed, at full length: escape it in an HTML page. |
| `next` | What the person can do, or `nil` | Show |

Two codes are Pinky's own. All the others are the app's.

- `:invalid_input`: the input is missing, unknown, of the wrong type or past its limits, or it is text that isn't valid
  UTF-8.
- `:not_found`: the id names nothing.

## 3. Convert the input first

[`Passes.inputs(:issue)`](../reference/inputs.md) says what a call takes: each input's name, type and limits.

Pinky converts nothing. A web form gives text, and `"4"` isn't a whole number:

```ruby
Passes.issue(rides: "4")
# refused :invalid_input: rides must be an integer, got "4" (Next: Correct the input, and call again.)
```

**Numbers:** `Integer(text, 10, exception: false)` gives a whole number, or `nil` when the text isn't one. It
also takes `"1_000"`, `"0d10"` and `" 7 "`. If only digits will do, check `text.match?(/\A\d+\z/)` first.

**Text must be valid UTF-8.** What a server hands you may not be:

- the path, a header or the body of a request can arrive as binary text (`ASCII-8BIT`), even when its bytes are UTF-8;
- a form field can be marked as UTF-8 and hold bytes that aren't.

Which ones depends on the server. This method handles both. It gives a UTF-8 copy. It gives `nil` for text that isn't
valid, and for what isn't text, such as a field that wasn't sent, a list or an uploaded file:

```ruby
def utf8(text)
  return unless text.is_a?(String)

  copy = text.dup.force_encoding(Encoding::UTF_8)
  copy if copy.valid_encoding?
end
```

**Ids** have no form as text that can be read back yet ([#103](https://github.com/sophiedeziel/pinky/issues/103)). To put one
in a link, keep a hash in memory from a reference of your own to the id.

## 4. Catch a broken rule

A call that breaks a rule raises `Pinky::Violation`. It is a bug in the app. Nothing from that call is
stored, but earlier calls of the same request stay.

**`rescue StandardError` doesn't catch it,** and neither does a bare `rescue`. This is on purpose, so that code can't hide a
broken rule by accident. At the edge of your program, where you turn any error into an answer, name both:

```ruby
rescue StandardError, Pinky::Violation => e
```

Without it, the server decides what the visitor gets. Seen with Rack 3.2.9:

| Server | What it sends |
|---|---|
| Puma 8.2.1, in development, as `rackup` starts it | Status 500, with the error and its backtrace |
| Puma 8.2.1, in production | Status 500, and an empty page |
| WEBrick 1.9.2 | Status 200, and an empty page. Monitoring counts it as a success. |

Log the error there, and don't go on as if the call had worked.

## A whole example

This is a small Rack application that sells passes. Add three gems to the `Gemfile`, then run `bundle install`:

```ruby
gem "rack"
gem "rackup"
gem "webrick"
```

Put this in `config.ru`:

```ruby
require_relative "app"

class Web
  def call(env)
    request = Rack::Request.new(env)
    return page(404, "There is no such page.") unless request.post? && request.path_info == "/passes"

    rides = Integer(request.POST["rides"].to_s, 10, exception: false)
    return page(400, "Give a number of rides.") unless rides

    answer = Passes.issue(rides:)
    return page(201, "The pass is ready.") if answer.ok?

    page(422, [answer.refusal.message, answer.refusal.next].compact.join(". "))
  rescue Rack::BadRequest
    page(400, "The form can't be read.")
  rescue StandardError, Pinky::Violation => e
    warn e.full_message
    page(500, "Something went wrong.")
  end

  private

  def page(status, text) = [status, { "content-type" => "text/plain; charset=utf-8" }, ["#{text}\n"]]
end

run Web.new
```

Start it:

```sh
bundle exec rackup
```

Then, in another terminal, buy a pass:

```sh
curl -d rides=10 localhost:9292/passes
```

```text
The pass is ready.
```

And ask for one with no rides:

```sh
curl -d rides=0 localhost:9292/passes
```

```text
rides must be at least 1, got 0. Correct the input, and call again.
```

## Read more

- [Test an app](test-an-app.md)
- [The keywords of an app](../reference/keywords.md): `refusal:` and `next:`, where the app writes them
- [RFC 0008](../../rfc/0008-public-surface.md): what a caller may rely on
