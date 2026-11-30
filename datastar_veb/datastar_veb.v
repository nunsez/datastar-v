module datastar_veb

import datastar
import veb

pub fn send_event(mut ctx veb.Context, event datastar.Event) !veb.Result {
	for key, value in datastar.sse_headers {
		ctx.set_custom_header(key, value)!
	}
	return ctx.send_response_to_client(datastar.sse_content_type, event.text())
}

// start_sse takes over the connection and returns a generator that owns it.
// veb hands connection ownership to the handler, so the generator registers the
// connection as its closer: `close()` flushes the stream and closes the TCP
// connection. Call `close()` (for example with `defer`), otherwise the
// connection is never released.
pub fn start_sse(mut ctx veb.Context) !&datastar.ServerSentEventGenerator {
	ctx.takeover_conn()
	if isnil(ctx.conn) {
		return error('datastar: veb SSE requires a direct TCP connection')
	}
	mut conn := ctx.conn
	return datastar.new_sse(mut conn, closer: conn) or {
		conn.close() or {}
		return error('datastar: failed to start SSE: ${err}')
	}
}

pub fn read_signals[T](ctx &veb.Context) !T {
	return datastar.read_signals[T](&ctx.req)
}
