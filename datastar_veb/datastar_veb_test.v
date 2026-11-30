module datastar_veb

import datastar
import net
import net.http
import time
import veb

struct TestSignals {
	name string
}

fn test_start_sse_requires_connection() ! {
	mut ctx := veb.Context{}
	start_sse(mut ctx) or {
		assert err.msg().contains('requires a direct TCP connection')
		return
	}
	assert false
}

fn test_read_signals_from_context() ! {
	ctx := veb.Context{
		req: http.Request{
			method: .post
			data:   '{"name":"veb"}'
		}
	}
	signals := read_signals[TestSignals](&ctx)!
	assert signals.name == 'veb'
}

fn test_send_event() ! {
	mut ctx := veb.Context{}
	event := datastar.patch_signals('{"count":1}', only_if_missing: true)!
	send_event(mut ctx, event)
	assert ctx.res.body == 'event: datastar-patch-signals\ndata: onlyIfMissing true\ndata: signals {"count":1}\n\n'
	assert ctx.res.header.get(.content_type)? == 'text/event-stream'
	assert ctx.res.header.get(.cache_control)? == 'no-cache'
	assert ctx.res.header.get(.connection)? == 'keep-alive'
}

fn test_send_raw_event() ! {
	mut ctx := veb.Context{}
	frame := 'event: datastar-patch-signals\ndata: signals {"count":1}\n\n'
	send_event(mut ctx, datastar.raw_event(frame))
	assert ctx.res.body == frame
}

fn test_send_event_with_execute_script() ! {
	mut ctx := veb.Context{}
	event := datastar.execute_script('console.log("hi")')!
	send_event(mut ctx, event)
	assert ctx.res.body.contains('<script data-effect="el.remove()">console.log("hi")</script>')
	assert ctx.res.header.get(.content_type)? == 'text/event-stream'
}

// veb hands the connection to the handler after `takeover_conn()`, so the
// adapter must close it: otherwise every SSE stream leaks a file descriptor.
fn test_start_sse_close_releases_the_tcp_connection() ! {
	mut listener := net.listen_tcp(.ip, '127.0.0.1:0')!
	defer {
		listener.close() or {}
	}
	mut client := net.dial_tcp(listener.addr()!.str())!
	defer {
		client.close() or {}
	}
	client.set_read_timeout(2 * time.second)
	mut server := listener.accept()!
	mut ctx := veb.Context{
		conn: server
	}
	mut sse := start_sse(mut ctx)!
	sse.write(datastar.patch_signals('{"a":1}')!)!
	sse.close()!
	assert sse.is_closed()
	// Drain the stream and wait for its end. A released connection reports it
	// immediately; a leaked one only fails on the 2s read timeout, and that
	// difference is what this test asserts.
	mut total := 0
	mut buf := []u8{len: 4096}
	mut released := false
	for _ in 0 .. 8 {
		start := time.now()
		n := client.read(mut buf) or {
			released = time.since(start) < time.second
			break
		}
		if n == 0 {
			released = true
			break
		}
		total += n
	}
	assert total > 0
	assert released, 'close() must close the TCP connection, not only stop the stream'
}

fn test_read_signals_default_in_or_block_from_context() {
	ctx := veb.Context{
		req: http.Request{
			method: .get
			url:    '/plain'
		}
	}
	signals := read_signals[TestSignals](&ctx) or { TestSignals{ name: 'fallback' } }
	assert signals.name == 'fallback'
}
