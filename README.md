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

sse.write(datastar.patch_elements('<div id="counter">1</div>', selector: '#counter', mode: .outer)!)!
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

## Reading signals

`read_signals` returns a decoded value. `GET` and `DELETE` requests use the
`datastar` query parameter; other methods use the request body. Missing or
empty signals are a parse error.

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

`is_datastar_request` checks for the `Datastar-Request` header, the same way
Rust's optional extractor decides whether a request came from Datastar:

```v
if !datastar.is_datastar_request(&ctx.req) {
	return ctx.text('not a Datastar request')
}
signals := datastar.read_signals[Signals](&ctx.req)!
```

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
custom := datastar.event(.patch_signals, data_lines)
assert e.text() == custom.text()
```

Write any `Event` to an open stream with `sse.write(e)!`; wrap an already
formatted SSE frame with `raw_event` and write it the same way. `Event.text()`
still exposes the frame for the one-shot adapter. The default retry duration is
`1000` ms and is omitted when it equals the default.

## Tests and examples

```sh
v test .
v run cmd/examples/basic.v
v run cmd/examples/complete.v
```

Both commands run from the repository root; `complete.v` demonstrates the veb
adapter.
