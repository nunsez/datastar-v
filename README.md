# datastar-v

Datastar SDK for V. Generates Server-Sent Events (SSE) for patching DOM
elements and signals, and reading signals from incoming requests. Client-side
JavaScript is written explicitly with `execute_script`, as in the Rust SDK.

## Requirements

- V 0.5.2 or newer
- Core uses only the standard library (`io`, `net.http`, `net.urllib`, `json2`, `strings`, `sync`)
- The veb adapter uses `veb` from `vlib`; importing `datastar` alone does not require it

## Project layout

The repository contains two V modules:

- `.` — core SDK, imported as `datastar`
- `datastar_veb/` — veb adapter, imported as `datastar.datastar_veb`

V forbids a module named `veb` from importing the standard library module of the
same name, hence the distinct adapter name.

## Core API

```v
import datastar

mut sse := datastar.new_sse(mut writer)!

sse.write(datastar.patch_elements('<div id="counter">1</div>', selector: '#counter')!)!
sse.write(datastar.patch_signals('{"count":1}')!)!
sse.write(datastar.patch_signals_value({'count': 1})!)!

sse.write(datastar.remove_elements('#counter')!)!
sse.write(datastar.remove_signals(['temporary', 'stale'])!)!

sse.write(datastar.execute_script('console.log("hello")')!)!
sse.write(datastar.execute_script('window.location.href = "/next"')!)!
sse.write(datastar.execute_script('window.history.replaceState({}, "", "/next")')!)!

sse.close()!
```

The generator only exposes `write`, `send_keepalive`, `close` and `is_closed`;
every event is constructed in core and then written.

`new_sse` writes the SSE headers and flushes. Pass `write_headers: false` when
the transport already sent headers, for example in tests:

```v
mut sse := datastar.new_sse(mut writer, write_headers: false)!
```

`headers` may add headers and refine `Content-Type` (`text/event-stream;
charset=utf-8`), but not replace it: the client picks the handler by the media
type, so a different one breaks the stream.

A stream does not own its transport by default: `close()` flushes and stops,
which is right when something else manages the connection. When the stream does
own it, pass a `Closer` so that `close()` releases it, and so that a failed
write releases it immediately instead of leaking it:

```v
mut sse := datastar.new_sse(mut conn, closer: conn)!
```

The veb adapter does this for you (see below).

### Client-side JavaScript

There are no `console_log`, `console_error`, `redirect` or `replace_url`
helpers. Write that JavaScript yourself and pass it to `execute_script`, the
same way the Rust SDK uses `ExecuteScript::new(...)`. Use `script_safe` for
every value embedded into a script:

```v
name := datastar.script_safe('Alice')
sse.write(datastar.execute_script('console.log(${name})')!)!
```

`json2.encode` is **not** enough here. A value containing `</script>` closes the
injected `<script>` element early and the rest of the payload is parsed as
markup, which is an XSS vector as soon as the value comes from a request.
`script_safe` encodes the value as JSON and escapes `<`, `>`, `&`, `U+2028` and
`U+2029`, so the element cannot be terminated from inside. The output is still
valid JSON, so the decoded value is unchanged. `dispatch_custom_event` and
`prefetch` use it internally.

Two helpers carry non-trivial logic and therefore live in core: `prefetch`
(speculation rules, `type="speculationrules"`) and `dispatch_custom_event`
(CustomEvent with flags and an escaped detail).

Every core constructor returns an `Event` value; nothing is sent until you
write it. This keeps construction separate from delivery:

```v
e := datastar.prefetch(['/page-a', '/page-b'])!
sse.write(e)!

datastar_veb.send_event(mut ctx, datastar.dispatch_custom_event('greeting', {'name': 'Alice'})!)
```

`Event.text()` returns the raw SSE frame if you need it. `ExecuteScriptOptions`
supports `event_id`, `retry_duration`, `auto_remove`, `attributes` and
`raw_attributes`. By default the injected `<script>` removes itself via
`data-effect="el.remove()"`.

`attributes` is the safe map: values are HTML-escaped and names are validated, so
`{'nonce': nonce_from_request}` cannot break out of the tag. An empty value
becomes a valueless attribute (`{'defer': ''}` → `defer`). `raw_attributes` takes
ready-made strings and is inserted verbatim: use it for an attribute you have
already formatted, or for a name the check rejects.

## Reading signals

`read_signals` returns a decoded value. Where the client puts the signals depends
on the HTTP method, not on the action name:

| Request | Payload |
|---|---|
| `GET`, `DELETE` | `datastar` query parameter, URL-encoded JSON |
| everything else | request body, JSON |

```v
struct Signals {
	name string
}

signals := datastar.read_signals[Signals](req)!
```

With veb:

```v
signals := datastar_veb.read_signals[Signals](&ctx)!
```

The error is a `SignalsError`, so "the client sent nothing" stays separate from
"the client sent garbage":

```v
pub enum SignalsErrorKind {
	missing   // no signals at all: a normal state
	malformed // not JSON, not a JSON request, or JSON that does not fit T
}

pub struct SignalsError {
	Error // for IError.code(); classify with kind
pub:
	kind   SignalsErrorKind
	detail string
}
```

When "no signals" is normal, answer with a default in the `or` block:

```v
signals := datastar.read_signals[SearchSignals](req) or { SearchSignals{} }
```

That swallows malformed payloads too, which is visible at the call site. Where a
bad payload should be rejected, inspect the kind instead:

```v
signals := datastar.read_signals[SearchSignals](&req) or {
	if err is datastar.SignalsError && err.kind == .malformed {
		return ctx.bad_request('malformed Datastar signals')
	}
	SearchSignals{}
}
```

The veb adapter wraps `read_signals` for `veb.Context` and returns the same
`datastar.SignalsError`.

### Other frameworks

`read_signals` takes a `net.http.Request`, so a framework with its own request
type cannot use it. Extract the payload yourself and call `decode_signals`: it is
the framework-neutral half and returns the same `SignalsError`.

```v
// GET/DELETE: the framework has already decoded the query value.
// POST and others: the JSON body.
json_string := c.req.query(datastar.datastar_query_key) // or c.req.body_str() or { '' }
if !datastar.is_json_content_type(c.req.header('Content-Type')) {
	return c.bad_request('signals are JSON only')
}
signals := datastar.decode_signals[SearchSignals](json_string) or {
	if err is datastar.SignalsError && err.kind == .malformed {
		return c.bad_request('malformed Datastar signals')
	}
	SearchSignals{}
}
```

`decode_signals` does no content-type check of its own, because a query value has
none; call `is_json_content_type` on a body first, as `read_signals` does.

### Signals are JSON only

Datastar's `contentType: 'form'` does **not** send signals. The client sends the
form's fields (`application/x-www-form-urlencoded` or `multipart/form-data`), and
for `GET`/`DELETE` it appends them to the query string without a `datastar` key.
`read_signals` therefore has nothing to decode in form mode — a request whose
`Content-Type` is not JSON fails with `.malformed` and a message that says so,
instead of a `json2` parse error:

```html
<!-- no signals reach read_signals here -->
<form data-on:submit="@post('/x', { contentType: 'form' })">
```

Read form fields through veb instead: for `POST`/`PUT`/`PATCH` it parses
form-urlencoded, multipart and JSON bodies into `ctx.form`, and `ctx.query`
holds the query string for `GET`/`DELETE`.

```v
name := ctx.form['name'] or { '' }
```

Use form mode for progressive enhancement of an existing `<form>`, and JSON mode
(the default) when the handler needs typed signals.

### CSRF with Datastar

`veb.csrf.protect` reads the token from `ctx.form[config.token_name]`, and veb
flattens a **top-level** JSON body into `ctx.form` as well (`parse_json_form`).
A Datastar JSON request therefore passes the check when the token is a top-level
signal:

```html
<form data-signals="{csrftoken: '@{ctx.csrf_token}'}">
	<button data-on:click="@post('/collections/favorites/toggle')">Save</button>
</form>
```

Two constraints: the key must match `CsrfConfig.token_name` (default
`csrftoken`) and it must be top-level — nested objects are skipped when a JSON
body is flattened. A token inside a nested signal is invisible to `protect`.

There is no header fallback: `veb.csrf` offers only `protect`, which reads
`ctx.form`, and no standalone token validation, so a custom `X-CSRF-Token`
header cannot be checked without reimplementing the HMAC verification. Until
`veb.csrf` accepts a configurable header, put the token in the signals or stay
in form mode.

CSRF tokens are client-supplied in both cases; the protection comes from the
cookie-bound HMAC and from `check_origin_and_referer`, which `protect` performs,
so keep calling `protect` rather than comparing the token yourself.

### Guarding SSE routes

A route that answers with SSE renders a raw frame when it is opened in a browser
or fetched by anything that is not Datastar. `is_datastar_request` checks for the
`Datastar-Request` header — the same way Rust's optional extractor decides
whether a request came from Datastar — and it is set in every content type,
including form mode:

```v
@['/characters/search']
pub fn (app &App) search(mut ctx Context) veb.Result {
	if !datastar.is_datastar_request(&ctx.req) {
		return ctx.redirect('/characters')
	}
	signals := datastar_veb.read_signals[SearchSignals](&ctx.Context) or { SearchSignals{} }
	// ...
}
```

Prefer a redirect or a full page over an error: the route is still a valid URL
for a browser, and it only speaks SSE to a Datastar client.

## veb adapter

```v
import datastar
import datastar.datastar_veb

mut sse := datastar_veb.start_sse(mut ctx)!
defer {
	sse.close() or {}
}
sse.write(datastar.patch_signals_value({'count': 1})!)!
```

`start_sse` calls `takeover_conn()`, and veb hands the connection to the handler:
*you* are responsible for closing it. The adapter therefore registers the
connection as the stream's `Closer`, so `sse.close()` flushes the last frame and
closes the TCP connection. Always call `close()` — a stream that is never closed
leaks its file descriptor.

If `start_sse` fails, log the error and return `veb.no_result()`. The failure
means the request has no direct TCP connection (the HTTPS backend,
`veb.render_request` in tests, or a backend without a client fd). veb has already
handed the response over at that point and `takeover_mode` cannot be reset from
outside veb, so no error response can be sent — the error is for the log, not for
the client.

### Streaming lifecycle

`takeover_conn()` is a one-way door: veb will not write a response for the
request, and veb is single-threaded, so a handler that keeps writing blocks every
other request. Hand the stream to a task and return:

```v
@['/stream'; get]
pub fn (app &App) stream(mut ctx Context) veb.Result {
	mut sse := datastar_veb.start_sse(mut ctx.Context)!
	spawn stream_ticks(mut sse)
	return veb.no_result()
}

fn stream_ticks(mut sse datastar.ServerSentEventGenerator) {
	defer {
		sse.close() or {}
	}
	for tick in 1 .. 4 {
		event := datastar.patch_signals_value({'tick': tick}) or { return }
		sse.write(event) or { return }
		time.sleep(250 * time.millisecond)
	}
}
```

`start_sse` takes the connection over before it returns, so the task can start
writing at once. The task owns the stream and must `close()` it — a stream that is
never closed leaks its file descriptor, and the client never sees the end of the
response.

Two caveats that only show up in production:

- **Pooled resources.** A stream lives as long as the client stays connected. A
  handler that leases a database connection per request (a pool, a transaction)
  holds it for that whole time, and enough open streams will exhaust the pool.
  Finish the database work, release the connection, then start streaming — or
  keep streaming handlers off the pooled path entirely.
- **Proxies.** The headers include `X-Accel-Buffering: no`, which disables
  buffering in nginx. Other proxies buffer by default and deliver events in
  bursts once a buffer fills; disable buffering for the route (or keep the stream
  short) before relying on it behind them.

### One-shot responses

For a handler that returns a single event without taking over the connection,
construct it in core and pass the `Event` to `send_event`:

```v
e := datastar.patch_signals('{"count":1}')!
return datastar_veb.send_event(mut ctx, e)
```

`send_event` sets the SSE headers and hands `Event.text()` to veb, which writes
the body after the handler returns. It accepts any core event — the result of
`patch_elements`, `execute_script`, `event`, and so on — so no adapter-side mirror
of the core constructors is needed.

It returns `veb.Result` without an error on purpose: the body is written by veb
later, so a write failure cannot be observed here and cannot become a second
response — once a response is prepared, veb refuses another one. Call it without
an `or` block and make it the handler's only response.

For an already formatted SSE frame, wrap it with `raw_event`:

```v
e := datastar.raw_event('event: datastar-patch-signals\ndata: signals {"count":1}\n\n')
return datastar_veb.send_event(mut ctx, e)
```

#### Without an adapter

A framework that owns the response and cannot hand the SDK the raw connection
cannot use `new_sse`, but it does not need a mirror of `send_event` either.
`one_shot` packages an event as the headers to set and the body to write:

```v
response := datastar.one_shot(datastar.patch_signals_value({'count': 1})!)
for name, value in response.headers {
	ctx.set_header(name, value) or {}
}
ctx.write_body(response.body) or {}
```

Use the `response.headers` map instead of hand-listing headers: it is a copy of
`sse_headers`, so `X-Accel-Buffering: no` and `Connection: keep-alive` are not
forgotten, which is exactly what a proxy needs to stop buffering the stream.

For a long-lived stream, set `sse_headers` the same way and write frames to the
framework's body writer through `new_sse` with `write_headers: false`:

```v
for name, value in datastar.sse_headers {
	ctx.set_header(name, value) or {}
}
ctx.stream_body(fn [event] (mut w io.Writer) ! {
	mut sse := datastar.new_sse(mut w, write_headers: false)!
	sse.write(event)!
})!
```

`set_header`, `write_body` and `stream_body` stand for whatever the framework
offers; the SDK only needs the header map and the body bytes.

### Errors

A `500` is the wrong answer to a Datastar request: the client retries it and
leaves the DOM untouched, so the user sees a stale page and no message. Patch a
message into a placeholder element instead (`encoding.html.escape` keeps the
text out of the markup):

```v
// the page needs <div id="search-error"></div>
msg := 'could not load characters'
e := datastar.patch_elements('<div id="search-error" role="alert">${html.escape(msg)}</div>',
	selector: '#search-error'
)!
return datastar_veb.send_event(mut ctx, e)
```

## Low-level events

```v
sse.write(datastar.event(.patch_signals, ['signals {"count":1}'],
	event_id:       'event-1'
	retry_duration: 2500
))!

sse.send_keepalive()!
```

Events are values and can be created without a live stream:

```v
e := datastar.patch_signals('{"count":1}')!

data_lines := datastar.patch_signals_data('{"count":1}')
custom := datastar.event(.patch_signals, data_lines)!
assert e.text() == custom.text()
```

Write any `Event` to an open stream with `sse.write(e)!`; wrap an already
formatted SSE frame with `raw_event` and write it the same way. `Event.text()`
still exposes the frame for the one-shot adapter. The default retry duration is
`1000` ms and is omitted when it equals the default.

`patch_signals` and `patch_signals_value` validate their payload: it must be a
JSON **object**. The client applies a patch with `for (let k in patch)`, so
invalid JSON is a silent no-op and an array writes numeric keys into the signals
store. `patch_signals_data` is the raw builder and does not validate.

A frame is a list of single-line fields, so `event_id`, `selector` and
`view_transition_selector` are rejected when they contain a CR or LF: a newline
in `event_id` would inject arbitrary fields into the frame, and a newline in
`selector` would be silently truncated by the client. `elements` and `signals`
may span lines — each line becomes its own `data:` field.

## Testing

`datastar_url` builds the URL a `GET`/`DELETE` Datastar request uses, with the
signals JSON-encoded and query-escaped:

```v
url := datastar.datastar_url('/characters/search', {'q': 'Live & loud'})
// /characters/search?datastar=%7B%22q%22%3A%22Live+%26+loud%22%7D

req := http.Request{
	method: .get
	url:    url
}
signals := datastar.read_signals[SearchSignals](&req)!
```

For a mutation, set the header the client sets, and put the payload in the body:

```v
mut req := http.Request{
	method: .post
	data:   '{"q":"Live"}'
}
req.header.add_custom('Datastar-Request', 'true')
req.header.set(.content_type, 'application/json')
```

## Tests and examples

```sh
v test .
v run cmd/examples/basic.v
v run cmd/examples/complete.v
```

Both commands run from the repository root; `complete.v` demonstrates the veb
adapter.
