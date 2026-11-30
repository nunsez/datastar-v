module datastar

import json2

pub type Jsonifiable = json2.Any

// Flusher flushes the transport after every frame. Pass one through
// `SSEOptions.flusher` when the writer buffers, otherwise frames can sit in the
// buffer instead of reaching the client.
pub interface Flusher {
mut:
	flush() !
}

// Closer releases the resource an SSE stream was written to. Pass one through
// `SSEOptions.closer` when the stream owns its transport, so that `close()` — and
// any write failure — releases it. Without a closer `close()` only flushes.
// The generator takes ownership only after `new_sse` returns successfully; a
// failed `new_sse` leaves the transport to the caller.
pub interface Closer {
mut:
	close() !
}

// SSEOptions configures `new_sse`: whether to write the HTTP headers, extra or
// overriding headers, and the optional flusher and closer.
@[params]
pub struct SSEOptions {
pub:
	write_headers bool = true
	headers       map[string]string
	flusher       ?Flusher
	closer        ?Closer
}

// SSEEventOptions are the frame-level fields every event shares: the `id:` and
// the `retry:` duration.
@[params]
pub struct SSEEventOptions {
pub:
	event_id       string
	retry_duration int
}
