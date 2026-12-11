module datastar_veb

import datastar
import veb

// send_event answers a handler with a single SSE event over the normal response
// path: it sets the SSE headers and hands the frame to veb, which writes it after
// the handler returns.
//
// It returns no error on purpose. The body is written by veb, not here, so a
// write failure (client gone, broken pipe) cannot be observed at this point and
// cannot be turned into a second response: once a response is prepared, veb
// refuses another one. Call it directly, without an `or` block.
pub fn send_event(mut ctx veb.Context, event datastar.Event) veb.Result {
	response := datastar.one_shot(event)
	for key, value in response.headers {
		// The names and values are constants, so header validation cannot fail.
		ctx.set_custom_header(key, value) or {}
	}
	return ctx.send_response_to_client(datastar.sse_content_type, response.body)
}

// start_sse takes over the connection and returns a generator that owns it.
// veb hands connection ownership to the handler, so the generator registers the
// connection as its closer: `close()` flushes the stream and closes the TCP
// connection. Call `close()` (for example with `defer`), otherwise the
// connection is never released.
//
// The error means the request has no direct TCP connection (the HTTPS backend,
// `veb.render_request` in tests, or a backend without a client fd). veb has
// already handed the response over at that point and `takeover_mode` cannot be
// reset from outside veb, so no error response can be sent: log the error and
// return `veb.no_result()`.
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

// read_signals decodes the signals of a Datastar request; see
// `datastar.read_signals`.
pub fn read_signals[T](ctx &veb.Context) !T {
	return datastar.read_signals[T](&ctx.req)
}
