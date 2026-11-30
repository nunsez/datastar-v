module datastar

import io
import strings
import sync

// ServerSentEventGenerator writes frames to a stream. Every operation takes the
// same lock, so the stream can be written from several tasks.
pub struct ServerSentEventGenerator {
mut:
	writer  io.Writer
	flusher ?Flusher
	closer  ?Closer
	mu      sync.Mutex
	closed  bool
}

// new_sse writes the SSE headers unless `write_headers` is false, flushes, and
// returns a generator over `writer`.
pub fn new_sse(mut writer io.Writer, options SSEOptions) !&ServerSentEventGenerator {
	if options.write_headers {
		write_sse_headers(mut writer, options.headers)!
	} else if options.headers.len > 0 {
		return error('new_sse: headers are not written when write_headers is false')
	}
	mut sse := &ServerSentEventGenerator{
		writer:  writer
		flusher: options.flusher
		closer:  options.closer
	}
	sse.flush()!
	return sse
}

// is_header_name reports whether `name` is an RFC 7230 token, the only thing a
// header name may be.
fn is_header_name(name string) bool {
	if name == '' {
		return false
	}
	for c in name {
		if (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`) || (c >= `0` && c <= `9`) {
			continue
		}
		if c !in [`!`, `#`, `$`, `%`, `&`, `'`, `*`, `+`, `-`, `.`, `^`, `_`, 0x60, `|`, `~`] {
			return false
		}
	}
	return true
}

// is_header_value reports whether `value` can be written into a header line. A
// CR, LF or NUL would end the line and let the caller inject another header.
fn is_header_value(value string) bool {
	for c in value {
		if c == `\r` || c == `\n` || c < 0x20 && c != `\t` || c == 0x7f {
			return false
		}
	}
	return true
}

// write_sse_headers writes the status line and the SSE headers, with `extra`
// merged in. Header names are matched case-insensitively, so an override cannot
// add a duplicate header. Content-Type may be refined (`text/event-stream;
// charset=utf-8`) but not replaced: the Datastar client picks the handler by it.
fn write_sse_headers(mut writer io.Writer, extra map[string]string) ! {
	mut headers := sse_headers.clone()
	for key, value in extra {
		if !is_header_name(key) {
			return error('new_sse: invalid header name `${key}`')
		}
		if !is_header_value(value) {
			return error('new_sse: header `${key}` contains a line break')
		}
		mut name := key
		for existing in headers.keys() {
			if existing.to_lower() == key.to_lower() {
				name = existing
				break
			}
		}
		if name.to_lower() == 'content-type' {
			media_type := value.all_before(';').trim_space().to_lower()
			if media_type != sse_content_type {
				return error('new_sse: Content-Type must be ${sse_content_type}, not `${media_type}`')
			}
		}
		headers[name] = value
	}
	// Sorted, so the same options always produce the same bytes.
	mut names := headers.keys()
	names.sort()
	mut sb := strings.new_builder(128)
	sb.write_string('HTTP/1.1 200 OK\r\n')
	for name in names {
		sb.write_string('${name}: ${headers[name]}\r\n')
	}
	sb.write_string('\r\n')
	writer.write(sb.str().bytes())!
}

fn (mut sse ServerSentEventGenerator) flush() ! {
	if mut f := sse.flusher {
		f.flush()!
	}
}

// release_closer closes the underlying resource at most once. Errors are
// ignored: the stream is already unusable at every call site.
fn (mut sse ServerSentEventGenerator) release_closer() {
	if mut c := sse.closer {
		sse.closer = none
		c.close() or {}
	}
}

// abort marks the stream closed and releases the transport. A stream that failed
// to write cannot be used again, so the connection is not left to the caller.
fn (mut sse ServerSentEventGenerator) abort() {
	sse.closed = true
	sse.release_closer()
}

// write sends one Event to the stream.
pub fn (mut sse ServerSentEventGenerator) write(event Event) ! {
	sse.mu.lock()
	defer {
		sse.mu.unlock()
	}
	if sse.closed {
		return error('SSE stream is closed')
	}
	sse.writer.write(event.text().bytes()) or {
		sse.abort()
		return error('failed to write SSE event: ${err}')
	}
	sse.flush() or {
		sse.abort()
		return error('failed to flush SSE event: ${err}')
	}
}

// send_keepalive writes an SSE comment, which keeps an idle stream from being
// closed by proxies and clients.
pub fn (mut sse ServerSentEventGenerator) send_keepalive() ! {
	sse.mu.lock()
	defer {
		sse.mu.unlock()
	}
	if sse.closed {
		return error('SSE stream is closed')
	}
	sse.writer.write(': keepalive\n\n'.bytes()) or {
		sse.abort()
		return error('failed to write SSE keepalive: ${err}')
	}
	sse.flush() or {
		sse.abort()
		return error('failed to flush SSE keepalive: ${err}')
	}
}

// close ends the stream. It flushes the last frame, then closes the transport
// when a `Closer` was provided, and can be called more than once: the closer is
// released exactly once, even when an earlier write or flush already failed.
pub fn (mut sse ServerSentEventGenerator) close() ! {
	sse.mu.lock()
	defer {
		sse.mu.unlock()
	}
	mut err_msg := ''
	if !sse.closed {
		sse.closed = true
		sse.flush() or { err_msg = 'failed to flush SSE stream: ${err}' }
	}
	if mut c := sse.closer {
		sse.closer = none
		c.close() or {
			if err_msg == '' {
				err_msg = 'failed to close SSE stream: ${err}'
			}
		}
	}
	if err_msg != '' {
		return error(err_msg)
	}
}

// is_closed reports whether the stream is closed, including after a failed write.
// A timer loop should stop when it returns true.
pub fn (mut sse ServerSentEventGenerator) is_closed() bool {
	sse.mu.lock()
	defer {
		sse.mu.unlock()
	}
	return sse.closed
}
