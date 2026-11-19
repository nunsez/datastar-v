module datastar_veb

import datastar
import net.http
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
	send_event(mut ctx, event)!
	assert ctx.res.body == 'event: datastar-patch-signals\ndata: onlyIfMissing true\ndata: signals {"count":1}\n\n'
	assert ctx.res.header.get(.content_type)? == 'text/event-stream'
	assert ctx.res.header.get(.cache_control)? == 'no-cache'
	assert ctx.res.header.get(.connection)? == 'keep-alive'
}

fn test_send_raw_event() ! {
	mut ctx := veb.Context{}
	frame := 'event: datastar-patch-signals\ndata: signals {"count":1}\n\n'
	send_event(mut ctx, datastar.raw_event(frame))!
	assert ctx.res.body == frame
}

fn test_send_event_with_execute_script() ! {
	mut ctx := veb.Context{}
	event := datastar.execute_script('console.log("hi")')!
	send_event(mut ctx, event)!
	assert ctx.res.body.contains('<script data-effect="el.remove()">console.log("hi")</script>')
	assert ctx.res.header.get(.content_type)? == 'text/event-stream'
}
