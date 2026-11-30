module main

import datastar
import datastar.datastar_veb
import time
import veb

pub struct App {
mut:
	counter int
}

pub struct Context {
	veb.Context
}

@['/']
pub fn (app &App) index(mut ctx Context) veb.Result {
	return ctx.html('
<!doctype html>
<html>
<head>
	<script type="module" src="https://cdn.jsdelivr.net/gh/starfederation/datastar@1.0.1/bundles/datastar.js"></script>
</head>
<body data-signals:name="\'World\'">
	<h1>Datastar V full example</h1>
	<div id="counter">${app.counter}</div>
	<button data-on:click="@post(\'/increment\')">Increment</button>
	<input data-bind:name />
	<button data-on:click="@post(\'/greet\')">Greet</button>
	<div data-text="$greeting"></div>
</body>
</html>')
}

@['/increment'; post]
pub fn (mut app App) increment(mut ctx Context) veb.Result {
	mut sse := datastar_veb.start_sse(mut ctx.Context) or {
		eprintln('failed to start SSE: ${err}')
		return veb.no_result()
	}
	defer {
		sse.close() or {}
	}
	app.counter++
	patch_event := datastar.patch_elements('<div id="counter">${app.counter}</div>',
		selector: '#counter'
	) or {
		eprintln('failed to build event: ${err}')
		return veb.no_result()
	}
	sse.write(patch_event) or {
		eprintln('failed to send event: ${err}')
		return veb.no_result()
	}
	signals_event := datastar.patch_signals_value({
		'counter': app.counter
	}) or {
		eprintln('failed to build event: ${err}')
		return veb.no_result()
	}
	sse.write(signals_event) or {
		eprintln('failed to send event: ${err}')
		return veb.no_result()
	}
	script_event := datastar.execute_script('console.log("counter is ${app.counter}")') or {
		eprintln('failed to build event: ${err}')
		return veb.no_result()
	}
	sse.write(script_event) or {
		eprintln('failed to send event: ${err}')
		return veb.no_result()
	}
	return veb.no_result()
}

@['/greet'; post]
pub fn (app &App) greet(mut ctx Context) veb.Result {
	signals := datastar_veb.read_signals[GreetingSignals](&ctx.Context) or {
		return ctx.text(err.msg())
	}
	mut sse := datastar_veb.start_sse(mut ctx.Context) or {
		eprintln('failed to start SSE: ${err}')
		return veb.no_result()
	}
	defer {
		sse.close() or {}
	}
	signals_event := datastar.patch_signals_value({
		'greeting': 'Hello, ${signals.name}!'
	}) or {
		eprintln('failed to build event: ${err}')
		return veb.no_result()
	}
	sse.write(signals_event) or {
		eprintln('failed to send event: ${err}')
		return veb.no_result()
	}
	custom_event := datastar.dispatch_custom_event('greeting', {
		'name': signals.name
	}) or {
		eprintln('failed to build event: ${err}')
		return veb.no_result()
	}
	sse.write(custom_event) or {
		eprintln('failed to send event: ${err}')
		return veb.no_result()
	}
	return veb.no_result()
}

// stream keeps the connection open and writes from another task: the handler
// returns at once, so it must not hold a pooled resource (see the README).
@['/stream'; get]
pub fn (app &App) stream(mut ctx Context) veb.Result {
	mut sse := datastar_veb.start_sse(mut ctx.Context) or {
		eprintln('failed to start SSE: ${err}')
		return veb.no_result()
	}
	spawn stream_ticks(mut sse)
	return veb.no_result()
}

fn stream_ticks(mut sse datastar.ServerSentEventGenerator) {
	defer {
		sse.close() or {}
	}
	for tick in 1 .. 4 {
		event := datastar.patch_signals_value({
			'tick': tick
		}) or { return }
		sse.write(event) or { return }
		time.sleep(250 * time.millisecond)
	}
}

struct GreetingSignals {
	name string
}

fn main() {
	mut app := &App{}
	veb.run[App, Context](mut app, 8080)
}
