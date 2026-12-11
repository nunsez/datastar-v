module datastar

import json2
import strings

// Event is one formatted SSE frame. The constructors in this module build it;
// `raw_event` is the only escape hatch.
@[noinit]
pub struct Event {
	frame string
}

// text returns the frame as it is written to the stream.
pub fn (event Event) text() string {
	return event.frame
}

// has_sse_break reports whether a value would end its SSE field early: every
// field is one line, so a CR or LF turns the rest of the value into new fields.
fn has_sse_break(value string) bool {
	return value.contains('\n') || value.contains('\r')
}

// event builds one SSE frame. The frame is a series of single-line fields, so a
// value that carries a newline (an `event_id` here, a `selector` in
// `patch_elements`) is rejected instead of silently injecting fields.
pub fn event(event_type EventType, data_lines []string, options SSEEventOptions) !Event {
	if has_sse_break(options.event_id) {
		return error('event: event_id must not contain a newline')
	}
	mut sb := strings.new_builder(256)
	sb.write_string('event: ${event_type.as_str()}\n')
	if options.event_id != '' {
		sb.write_string('id: ${options.event_id}\n')
	}
	if options.retry_duration > 0 && options.retry_duration != default_sse_retry_duration_ms {
		sb.write_string('retry: ${options.retry_duration}\n')
	}
	for line in data_lines {
		sb.write_string('data: ${line}\n')
	}
	sb.write_string('\n')
	return Event{ frame: sb.str() }
}

// raw_event wraps a hand-built frame. Nothing is validated: the caller owns the
// framing.
pub fn raw_event(frame string) Event {
	return Event{ frame: frame }
}

// OneShot is a complete single-event SSE response: the headers a framework must
// set and the body it must write. It exists for a framework that owns the
// response and cannot hand the SDK the raw connection, so `new_sse` is not
// usable there: build the response from one event and hand both parts to the
// framework.
//
//	response := datastar.one_shot(datastar.patch_signals_value({'count': 1})!)
//	for name, value in response.headers {
//		ctx.set_header(name, value) or {}
//	}
//	ctx.write_body(response.body) or {}
//
// The headers are a copy of `sse_headers`, so `X-Accel-Buffering: no` is not
// dropped by an adapter that remembered only `Content-Type`.
pub struct OneShot {
pub mut:
	headers map[string]string
	body    string
}

// one_shot packages one event as a complete SSE response; see `OneShot`.
pub fn one_shot(event Event) OneShot {
	return OneShot{
		headers: sse_headers.clone()
		body:    event.text()
	}
}

// patch_elements_data builds the data lines of an elements patch. It does not
// validate `options.selector`: use `patch_elements` unless you need the raw
// builder.
pub fn patch_elements_data(elements string, options PatchElementsOptions) []string {
	mut data_lines := []string{}
	if options.selector != '' {
		data_lines << '${dataline_selector} ${options.selector}'
	}
	if options.mode != .outer {
		data_lines << '${dataline_mode} ${options.mode.str()}'
	}
	if options.namespace != .html {
		data_lines << '${dataline_namespace} ${options.namespace.str()}'
	}
	if options.use_view_transition {
		data_lines << '${dataline_use_view_transition} true'
		if options.view_transition_selector != '' {
			data_lines << '${dataline_view_transition_selector} ${options.view_transition_selector}'
		}
	}
	if elements != '' {
		for line in elements.split_into_lines() {
			data_lines << '${dataline_elements} ${line}'
		}
	}
	return data_lines
}

// patch_signals_data builds the data lines of a signals patch. It does not
// validate `signals`: use `patch_signals` unless you need the raw builder.
pub fn patch_signals_data(signals string, options PatchSignalsOptions) []string {
	mut data_lines := []string{}
	if options.only_if_missing {
		data_lines << '${dataline_only_if_missing} true'
	}
	for line in signals.split_into_lines() {
		data_lines << '${dataline_signals} ${line}'
	}
	return data_lines
}

// patch_elements patches `elements` into the page. Without a `selector` the
// client finds each target by the top-level element's `id`, and only `.outer` and
// `.replace` accept that.
pub fn patch_elements(elements string, options PatchElementsOptions) !Event {
	if elements == '' && options.selector == '' {
		return error('patch_elements: elements or selector is required')
	}
	if elements == '' && options.mode != .remove {
		return error('patch_elements: elements must not be empty unless mode is remove')
	}
	// The client only falls back to the elements' own ids for these two modes;
	// every other mode needs a target.
	if options.selector == '' && options.mode !in [.outer, .replace] {
		return error('patch_elements: selector is required unless mode is .outer or .replace')
	}
	if has_sse_break(options.selector) {
		return error('patch_elements: selector must not contain a newline')
	}
	if has_sse_break(options.view_transition_selector) {
		return error('patch_elements: view_transition_selector must not contain a newline')
	}
	return event(.patch_elements, patch_elements_data(elements, options),
		event_id:       options.event_id
		retry_duration: options.retry_duration
	)
}

// patch_signals merges a JSON object into the client's signals store.
//
// The payload is validated. The client applies a patch with `for (let k in
// patch)`, so invalid JSON is a silent no-op and an array writes numeric keys
// into the signals store; both are rejected here instead of failing in the
// browser. Use `event(.patch_signals, patch_signals_data(...))` for raw control.
pub fn patch_signals(signals string, options PatchSignalsOptions) !Event {
	if signals == '' {
		return error('patch_signals: signals is required')
	}
	// Fail fast: the client silently ignores a payload it cannot parse, which is
	// far harder to debug than an error where the event is built.
	decoded := json2.decode[json2.Any](signals) or {
		return error('patch_signals: signals is not valid JSON: ${err.msg()}')
	}
	if decoded !is map[string]json2.Any {
		return error('patch_signals: signals must be a JSON object')
	}
	return event(.patch_signals, patch_signals_data(signals, options),
		event_id:       options.event_id
		retry_duration: options.retry_duration
	)
}

// patch_signals_value encodes `signals` and sends it as a signals patch. The
// value must encode to a JSON object; see `patch_signals`.
pub fn patch_signals_value[T](signals T, options PatchSignalsOptions) !Event {
	return patch_signals(json2.encode(signals), options)
}

// remove_elements deletes the elements matching `selector`.
pub fn remove_elements(selector string, options RemoveElementsOptions) !Event {
	if selector == '' {
		return error('remove_elements: selector is required')
	}
	return patch_elements('',
		selector:       selector
		mode:           .remove
		event_id:       options.event_id
		retry_duration: options.retry_duration
	)
}

// remove_signals deletes signals by patching them to null.
pub fn remove_signals(keys []string, options RemoveSignalsOptions) !Event {
	if keys.len == 0 {
		return error('remove_signals: at least one key is required')
	}
	mut parts := []string{cap: keys.len}
	for key in keys {
		parts << '${json2.encode(key)}:null'
	}
	return patch_signals('{${parts.join(',')}}',
		event_id:       options.event_id
		retry_duration: options.retry_duration
	)
}

// remove_signal deletes one signal.
pub fn remove_signal(key string, options RemoveSignalsOptions) !Event {
	return remove_signals([key], options)
}
