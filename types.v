module datastar

import json2

pub type Jsonifiable = json2.Any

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

@[params]
pub struct SSEOptions {
pub:
	write_headers bool = true
	headers       map[string]string
	flusher       ?Flusher
	closer        ?Closer
}

@[params]
pub struct SSEEventOptions {
pub:
	event_id       string
	retry_duration int
}
