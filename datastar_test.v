module datastar

import json2
import net.http
import net.urllib
import time

// MemoryWriter keeps the bytes it was given. `str` is not `strings.Builder.str`,
// which empties the builder: tests read the output more than once.
struct MemoryWriter {
mut:
	buf []u8
}

fn (mut w MemoryWriter) write(data []u8) !int {
	w.buf << data
	return data.len
}

fn (mut w MemoryWriter) flush() ! {}

fn (mut w MemoryWriter) str() string {
	return w.buf.bytestr()
}

fn new_test_sse() !(&MemoryWriter, &ServerSentEventGenerator) {
	mut writer := &MemoryWriter{}
	mut sse := new_sse(mut writer, write_headers: false)!
	return writer, sse
}

fn send_patch_elements(mut sse ServerSentEventGenerator, elements string, options PatchElementsOptions) ! {
	e := patch_elements(elements, options)!
	sse.write(e)!
}

fn send_remove_elements(mut sse ServerSentEventGenerator, selector string, options RemoveElementsOptions) ! {
	e := remove_elements(selector, options)!
	sse.write(e)!
}

fn send_patch_signals(mut sse ServerSentEventGenerator, signals string, options PatchSignalsOptions) ! {
	e := patch_signals(signals, options)!
	sse.write(e)!
}

fn send_patch_signals_value[T](mut sse ServerSentEventGenerator, signals T, options PatchSignalsOptions) ! {
	e := patch_signals_value(signals, options)!
	sse.write(e)!
}

fn send_remove_signals(mut sse ServerSentEventGenerator, keys []string, options RemoveSignalsOptions) ! {
	e := remove_signals(keys, options)!
	sse.write(e)!
}

fn send_remove_signal(mut sse ServerSentEventGenerator, key string, options RemoveSignalsOptions) ! {
	e := remove_signal(key, options)!
	sse.write(e)!
}

fn send_execute_script(mut sse ServerSentEventGenerator, script string, options ExecuteScriptOptions) ! {
	e := execute_script(script, options)!
	sse.write(e)!
}

fn send_raw(mut sse ServerSentEventGenerator, event_type EventType, data_lines []string, options SSEEventOptions) ! {
	e := event(event_type, data_lines, options)!
	sse.write(e)!
}

fn test_sse_frame() ! {
	mut writer, mut sse := new_test_sse()!
	send_raw(mut sse, .patch_elements, ['selector #x', 'elements <div>x</div>'],
		event_id:       '1'
		retry_duration: 2500
	)!
	output := writer.str()
	assert output == 'event: datastar-patch-elements\nid: 1\nretry: 2500\ndata: selector #x\ndata: elements <div>x</div>\n\n'
}

fn test_raw_event_preserves_frame() ! {
	frame := 'event: datastar-patch-signals\nid: raw-1\ndata: signals {"count":1}\n\n'
	e := raw_event(frame)
	assert e.text() == frame
	mut writer, mut sse := new_test_sse()!
	sse.write(e)!
	assert writer.str() == frame
}

fn test_sse_default_retry_is_omitted() ! {
	mut writer, mut sse := new_test_sse()!
	send_raw(mut sse, .patch_signals, ['signals {}'],
		retry_duration: default_sse_retry_duration_ms
	)!
	output := writer.str()
	assert !output.contains('retry:')
}

fn test_event() ! {
	e := event(.patch_signals, ['signals {"count":1}'],
		event_id:       'event-1'
		retry_duration: 2500
	)!
	assert e.text() == 'event: datastar-patch-signals\nid: event-1\nretry: 2500\ndata: signals {"count":1}\n\n'
}

fn test_event_uses_event_type() ! {
	assert event(.patch_elements, [])!.text() == 'event: datastar-patch-elements\n\n'
	assert event(.patch_signals, [])!.text() == 'event: datastar-patch-signals\n\n'
}

fn test_patch_elements_data() {
	data_lines := patch_elements_data('<div>x</div>',
		selector:  '#x'
		mode:      .append
		namespace: .svg
	)
	assert data_lines == ['selector #x', 'mode append', 'namespace svg', 'elements <div>x</div>']
}

fn test_patch_signals_data() {
	data_lines := patch_signals_data('{"count":1}', only_if_missing: true)
	assert data_lines == ['onlyIfMissing true', 'signals {"count":1}']
}

fn test_patch_elements_event() ! {
	e := patch_elements('<div>x</div>',
		selector:       '#x'
		event_id:       'event-1'
		retry_duration: 2500
	)!
	assert e.text() == 'event: datastar-patch-elements\nid: event-1\nretry: 2500\ndata: selector #x\ndata: elements <div>x</div>\n\n'
}

fn test_patch_signals_event() ! {
	e := patch_signals('{"count":1}', only_if_missing: true)!
	assert e.text() == 'event: datastar-patch-signals\ndata: onlyIfMissing true\ndata: signals {"count":1}\n\n'
}

fn test_patch_signals_value_event() ! {
	e := patch_signals_value({
		'count': 1
	})!
	assert e.text() == 'event: datastar-patch-signals\ndata: signals {"count":1}\n\n'
}

fn test_patch_elements_event_validation() ! {
	patch_elements('') or {
		assert err.msg().contains('elements or selector')
		return
	}
	assert false
}

fn test_sse_headers() ! {
	mut writer := &MemoryWriter{}
	mut sse := new_sse(mut writer,
		headers: {
			'X-Test':  'yes'
			'A-First': 'yes'
		}
	)!
	// The order is fixed, so the same options always write the same bytes: the
	// extra header sorts before the defaults instead of landing wherever the map
	// happens to iterate.
	assert writer.str() == 'HTTP/1.1 200 OK\r\n' +
		'A-First: yes\r\n' + 'Cache-Control: no-cache\r\n' + 'Connection: keep-alive\r\n' +
		'Content-Type: text/event-stream\r\n' + 'X-Accel-Buffering: no\r\n' +
		'X-Test: yes\r\n' + '\r\n'
	sse.close()!
}

fn test_sse_headers_override() ! {
	mut writer := &MemoryWriter{}
	mut sse := new_sse(mut writer,
		headers: {
			'Content-Type': 'text/event-stream; charset=utf-8'
		}
	)!
	output := writer.str()
	assert output.count('Content-Type:') == 1
	assert output.contains('Content-Type: text/event-stream; charset=utf-8\r\n')
	sse.close()!
}

fn test_sse_keepalive() ! {
	mut writer, mut sse := new_test_sse()!
	sse.send_keepalive()!
	output := writer.str()
	assert output == ': keepalive\n\n'
}

fn test_sse_close() ! {
	mut writer, mut sse := new_test_sse()!
	sse.close()!
	assert sse.is_closed()
	send_raw(mut sse, .patch_signals, ['signals {}']) or {
		assert err.msg() == 'SSE stream is closed'
		return
	}
	assert false
}

fn test_patch_elements_default() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_elements(mut sse, '<div id="x">hi</div>')!
	output := writer.str()
	assert output == 'event: datastar-patch-elements\ndata: elements <div id="x">hi</div>\n\n'
}

fn test_patch_elements_all_options() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_elements(mut sse, '<circle id="dot" />',
		event_id:                 'elements-1'
		retry_duration:           2000
		selector:                 '#vis'
		mode:                     .append
		namespace:                .svg
		use_view_transition:      true
		view_transition_selector: '#main'
	)!
	output := writer.str()
	assert output == 'event: datastar-patch-elements\nid: elements-1\nretry: 2000\ndata: selector #vis\ndata: mode append\ndata: namespace svg\ndata: useViewTransition true\ndata: viewTransitionSelector #main\ndata: elements <circle id="dot" />\n\n'
}

fn test_patch_elements_multiline() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_elements(mut sse, '<div>\n<span>hi</span>\n</div>')!
	output := writer.str()
	assert output.contains('data: elements <div>\ndata: elements <span>hi</span>\ndata: elements </div>')
}

fn test_remove_elements() ! {
	mut writer, mut sse := new_test_sse()!
	send_remove_elements(mut sse, '#feed, #otherid')!
	output := writer.str()
	assert output == 'event: datastar-patch-elements\ndata: selector #feed, #otherid\ndata: mode remove\n\n'
}

fn test_patch_elements_validation() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_elements(mut sse, '') or {
		assert err.msg().contains('elements or selector')
		assert writer.str() == ''
		return
	}
	assert false
}

fn test_patch_elements_remove_requires_selector_or_elements() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_elements(mut sse, '', mode: .remove) or {
		assert err.msg().contains('elements or selector')
		assert writer.str() == ''
		return
	}
	assert false
}

fn test_patch_signals() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_signals(mut sse, '{"foo":1}', only_if_missing: true)!
	output := writer.str()
	assert output == 'event: datastar-patch-signals\ndata: onlyIfMissing true\ndata: signals {"foo":1}\n\n'
}

fn test_patch_signals_value() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_signals_value(mut sse, {
		'foo': 'bar'
	})!
	output := writer.str()
	assert output == 'event: datastar-patch-signals\ndata: signals {"foo":"bar"}\n\n'
}

fn test_patch_signals_multiline() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_signals(mut sse, '{"foo":1,\n"bar":2}')!
	output := writer.str()
	assert output.contains('data: signals {"foo":1,\ndata: signals "bar":2}')
}

fn test_remove_signals() ! {
	mut writer, mut sse := new_test_sse()!
	send_remove_signals(mut sse, ['foo', 'bar'])!
	output := writer.str()
	assert output == 'event: datastar-patch-signals\ndata: signals {"foo":null,"bar":null}\n\n'
}

fn test_remove_signal() ! {
	mut writer, mut sse := new_test_sse()!
	send_remove_signal(mut sse, 'foo')!
	output := writer.str()
	assert output == 'event: datastar-patch-signals\ndata: signals {"foo":null}\n\n'
}

fn test_execute_script_auto_remove() ! {
	mut writer, mut sse := new_test_sse()!
	send_execute_script(mut sse, 'alert(1)')!
	output := writer.str()
	assert output.contains('data: selector body')
	assert output.contains('data: mode append')
	assert output.contains('<script data-effect="el.remove()">alert(1)</script>')
}

fn test_execute_script_attributes() ! {
	mut writer, mut sse := new_test_sse()!
	send_execute_script(mut sse, 'run()', auto_remove: false, raw_attributes: ['type="module"'])!
	output := writer.str()
	assert output.contains('<script type="module">run()</script>')
}

fn test_prefetch() ! {
	e := prefetch(['/a', '/b'])!
	assert e.text().contains('type="speculationrules"')
	assert e.text().contains('"prefetch"')
	assert e.text().contains('"urls":["/a","/b"]')
	assert !e.text().contains('data-effect')
}

fn test_prefetch_validation() ! {
	prefetch([]string{}) or {
		assert err.msg().contains('at least one URL is required')
		return
	}
	assert false
}

fn test_prefetch_custom_attributes() ! {
	e := prefetch(['/a'],
		attributes:     {
			'nonce': 'abc'
		}
		raw_attributes: ['data-test="1"']
	)!
	assert e.text().contains('type="speculationrules"')
	assert e.text().contains('nonce="abc"')
	assert e.text().contains('data-test="1"')
	assert !e.text().contains('data-effect')
}

fn test_prefetch_event_id_and_retry() ! {
	e := prefetch(['/a'], event_id: 'prefetch-1', retry_duration: 2000)!
	assert e.text().contains('id: prefetch-1')
	assert e.text().contains('retry: 2000')
}

fn test_dispatch_custom_event() ! {
	e := dispatch_custom_event('ping', {
		'x': 1
	}, selector: '#target')!
	assert e.text().contains('new CustomEvent("ping"')
	assert e.text().contains('detail: {"x":1}')
	assert e.text().contains('document.querySelectorAll("#target")')
	assert e.text().contains('bubbles: true')
	assert e.text().contains('cancelable: true')
	assert e.text().contains('composed: true')
}

fn test_dispatch_custom_event_validation() ! {
	dispatch_custom_event('', map[string]string{}) or {
		assert err.msg().contains('event name is required')
		return
	}
	assert false
}

fn test_dispatch_custom_event_default_document() ! {
	e := dispatch_custom_event('ping', {
		'x': 1
	})!
	assert e.text().contains('const elements = [document];')
	assert e.text().contains('new CustomEvent("ping"')
}

fn test_dispatch_custom_event_flags_false() ! {
	e := dispatch_custom_event('ping', map[string]string{},
		bubbles:    false
		cancelable: false
		composed:   false
	)!
	assert e.text().contains('bubbles: false')
	assert e.text().contains('cancelable: false')
	assert e.text().contains('composed: false')
}

fn test_dispatch_custom_event_string_detail() ! {
	e := dispatch_custom_event('ping', 'hello')!
	assert e.text().contains('detail: "hello"')
}

fn test_dispatch_custom_event_array_detail() ! {
	e := dispatch_custom_event('ping', [1, 2])!
	assert e.text().contains('detail: [1,2]')
}

fn test_dispatch_custom_event_selector_with_quote() ! {
	e := dispatch_custom_event('ping', map[string]string{}, selector: '#a"b')!
	assert e.text().contains(r'document.querySelectorAll("#a\"b")')
}

fn test_dispatch_custom_event_empty_selector_uses_document() ! {
	e := dispatch_custom_event('ping', map[string]string{}, selector: '')!
	assert e.text().contains('const elements = [document];')
}

fn test_dispatch_custom_event_event_id_and_retry() ! {
	e := dispatch_custom_event('ping', map[string]string{},
		event_id:       'event-1'
		retry_duration: 2000
	)!
	assert e.text().contains('id: event-1')
	assert e.text().contains('retry: 2000')
}

struct TestSignals {
	foo string
	n   int
}

fn test_read_signals_get() ! {
	json := urllib.query_escape('{"foo":"bar","n":3}')
	req := http.Request{
		method: .get
		url:    '/?${datastar_query_key}=${json}'
	}
	signals := read_signals[TestSignals](&req)!
	assert signals.foo == 'bar'
	assert signals.n == 3
}

fn test_is_datastar_request() ! {
	mut req := http.Request{
		method: .get
		url:    '/'
	}
	assert !is_datastar_request(&req)
	req.header.add_custom('datastar-request', 'true')!
	assert is_datastar_request(&req)
}

fn test_read_signals_delete() ! {
	json := urllib.query_escape('{"foo":"baz"}')
	req := http.Request{
		method: .delete
		url:    '/?${datastar_query_key}=${json}'
	}
	signals := read_signals[TestSignals](&req)!
	assert signals.foo == 'baz'
}

fn test_read_signals_post() ! {
	req := http.Request{
		method: .post
		data:   '{"foo":"post","n":7}'
	}
	signals := read_signals[TestSignals](&req)!
	assert signals.foo == 'post'
	assert signals.n == 7
}

fn test_read_signals_empty() ! {
	req := http.Request{
		method: .get
		url:    '/plain'
	}
	read_signals[TestSignals](&req) or {
		assert err.msg().contains('failed to parse Datastar signals')
		return
	}
	assert false
}

fn test_decode_signals_valid() ! {
	signals := decode_signals[TestSignals]('{"foo":"decoded","n":4}')!
	assert signals.foo == 'decoded'
	assert signals.n == 4
}

fn test_decode_signals_missing() {
	decode_signals[TestSignals]('') or {
		assert err is SignalsError
		assert err.kind == .missing
		return
	}
	assert false
}

fn test_decode_signals_malformed_json() {
	decode_signals[TestSignals]('{not json') or {
		assert err is SignalsError
		assert err.kind == .malformed
		return
	}
	assert false
}

fn test_decode_signals_wrong_shape() {
	// Valid JSON that does not fit T is malformed, not missing.
	decode_signals[TestSignals]('[]') or {
		assert err is SignalsError
		assert err.kind == .malformed
		return
	}
	assert false
}

fn test_is_json_content_type() {
	assert is_json_content_type('')
	assert is_json_content_type('application/json')
	assert is_json_content_type('application/json; charset=utf-8')
	assert is_json_content_type('application/vnd.api+json')
	assert !is_json_content_type('application/x-www-form-urlencoded')
	assert !is_json_content_type('multipart/form-data; boundary=x')
}

fn test_one_shot_packages_headers_and_body() ! {
	event := patch_signals('{"count":1}', only_if_missing: true)!
	response := one_shot(event)
	assert response.body == event.text()
	assert response.headers['Content-Type'] == sse_content_type
	assert response.headers['Cache-Control'] == 'no-cache'
	assert response.headers['Connection'] == 'keep-alive'
	assert response.headers['X-Accel-Buffering'] == 'no'
}

fn test_one_shot_headers_are_a_copy() ! {
	mut response := one_shot(patch_signals('{}')!)
	response.headers['Content-Type'] = 'text/plain'
	assert sse_headers['Content-Type'] == sse_content_type
}

struct FailingWriter {}

fn (mut w FailingWriter) write(_ []u8) !int {
	return error('write failed')
}

struct ToggleFlusher {
mut:
	fail bool
}

fn (mut f ToggleFlusher) flush() ! {
	if f.fail {
		return error('flush failed')
	}
}

fn test_sse_is_closed_initial_and_idempotent_close() ! {
	mut writer, mut sse := new_test_sse()!
	assert !sse.is_closed()
	sse.close()!
	sse.close()!
	assert sse.is_closed()
}

fn test_sse_send_keepalive_after_close() ! {
	mut writer, mut sse := new_test_sse()!
	sse.close()!
	sse.send_keepalive() or {
		assert err.msg() == 'SSE stream is closed'
		return
	}
	assert false
}

fn test_write_raw_event() ! {
	mut writer, mut sse := new_test_sse()!
	frame := 'event: custom\ndata: hello\n\n'
	sse.write(raw_event(frame))!
	assert writer.str() == frame
}

fn test_sse_send_empty_data_lines() ! {
	mut writer, mut sse := new_test_sse()!
	send_raw(mut sse, .patch_signals, [])!
	output := writer.str()
	assert output == 'event: datastar-patch-signals\n\n'
}

fn test_sse_send_negative_retry_omitted() ! {
	mut writer, mut sse := new_test_sse()!
	send_raw(mut sse, .patch_signals, ['signals {}'], retry_duration: -1)!
	output := writer.str()
	assert !output.contains('retry:')
}

fn test_new_sse_flush_error() ! {
	mut writer := &MemoryWriter{}
	mut flusher := &ToggleFlusher{
		fail: true
	}
	new_sse(mut writer, flusher: flusher) or {
		assert err.msg().contains('flush failed')
		return
	}
	assert false
}

fn test_send_write_error_closes_stream() ! {
	mut writer := &FailingWriter{}
	mut sse := new_sse(mut writer, write_headers: false)!
	send_raw(mut sse, .patch_signals, ['signals {}']) or {
		assert err.msg().contains('failed to write')
		assert sse.is_closed()
		return
	}
	assert false
}

fn test_send_flush_error_closes_stream() ! {
	mut writer := &MemoryWriter{}
	mut flusher := &ToggleFlusher{}
	mut sse := new_sse(mut writer, flusher: flusher)!
	flusher.fail = true
	send_raw(mut sse, .patch_signals, ['signals {}']) or {
		assert err.msg().contains('failed to flush')
		assert sse.is_closed()
		return
	}
	assert false
}

fn test_keepalive_write_error_closes_stream() ! {
	mut writer := &FailingWriter{}
	mut sse := new_sse(mut writer, write_headers: false)!
	sse.send_keepalive() or {
		assert err.msg().contains('failed to write')
		assert sse.is_closed()
		return
	}
	assert false
}

fn test_close_flush_error() ! {
	mut writer := &MemoryWriter{}
	mut flusher := &ToggleFlusher{}
	mut sse := new_sse(mut writer, flusher: flusher)!
	flusher.fail = true
	sse.close() or {
		assert err.msg().contains('flush failed')
		return
	}
	assert false
}

fn test_remove_elements_validation() ! {
	mut writer, mut sse := new_test_sse()!
	send_remove_elements(mut sse, '') or {
		assert err.msg().contains('selector is required')
		assert writer.str() == ''
		return
	}
	assert false
}

fn test_patch_elements_empty_with_selector_validation() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_elements(mut sse, '', selector: '#x') or {
		assert err.msg().contains('elements must not be empty')
		assert writer.str() == ''
		return
	}
	assert false
}

fn test_patch_signals_validation() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_signals(mut sse, '') or {
		assert err.msg().contains('signals is required')
		assert writer.str() == ''
		return
	}
	assert false
}

fn test_remove_signals_validation() ! {
	mut writer, mut sse := new_test_sse()!
	send_remove_signals(mut sse, []string{}) or {
		assert err.msg().contains('at least one key is required')
		assert writer.str() == ''
		return
	}
	assert false
}

fn test_execute_script_validation() ! {
	mut writer, mut sse := new_test_sse()!
	send_execute_script(mut sse, '') or {
		assert err.msg().contains('script is required')
		assert writer.str() == ''
		return
	}
	assert false
}

fn test_patch_elements_mode_and_mathml() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_elements(mut sse, '<math></math>', mode: .replace, namespace: .mathml)!
	output := writer.str()
	assert output.contains('data: mode replace')
	assert output.contains('data: namespace mathml')
}

fn test_patch_elements_view_transition_selector_without_transition() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_elements(mut sse, '<div>x</div>', view_transition_selector: '#main')!
	output := writer.str()
	assert !output.contains('viewTransitionSelector')
}

fn test_patch_elements_view_transition_without_selector() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_elements(mut sse, '<div>x</div>', use_view_transition: true)!
	output := writer.str()
	assert output.contains('data: useViewTransition true')
	assert !output.contains('viewTransitionSelector')
}

fn test_patch_elements_remove_mode_with_elements() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_elements(mut sse, '<div>x</div>', selector: '#x', mode: .remove)!
	output := writer.str()
	assert output.contains('data: mode remove')
	assert output.contains('data: elements <div>x</div>')
}

fn test_patch_elements_crlf_and_trailing_newline() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_elements(mut sse, '<div>\r\n<span>x</span>\r\n</div>\r\n')!
	output := writer.str()
	assert output.contains('data: elements <div>\ndata: elements <span>x</span>\ndata: elements </div>')
}

fn test_execute_script_boolean_attribute() ! {
	mut writer, mut sse := new_test_sse()!
	send_execute_script(mut sse, 'run()',
		auto_remove: false
		attributes:  {
			'defer': ''
		}
	)!
	output := writer.str()
	assert output.contains('<script defer>run()</script>')
}

fn test_execute_script_map_attribute() ! {
	mut writer, mut sse := new_test_sse()!
	send_execute_script(mut sse, 'run()',
		auto_remove: false
		attributes:  {
			'type': 'module'
		}
	)!
	output := writer.str()
	assert output.contains('<script type="module">run()</script>')
}

fn test_execute_script_sorts_map_attributes() ! {
	mut writer, mut sse := new_test_sse()!
	send_execute_script(mut sse, 'run()',
		auto_remove:    false
		raw_attributes: ['type="module"']
		attributes:     {
			'nonce': 'n1'
			'defer': ''
			'async': ''
		}
	)!
	// Raw attributes first, then the map ones in key order: async, defer, nonce.
	assert writer.str().contains('<script type="module" async defer nonce="n1">run()</script>')
}

fn test_execute_script_raw_and_map_attributes() ! {
	mut writer, mut sse := new_test_sse()!
	send_execute_script(mut sse, 'run()',
		auto_remove:    false
		raw_attributes: ['type="module"']
		attributes:     {
			'defer': ''
		}
	)!
	output := writer.str()
	assert output.contains('<script type="module" defer>run()</script>')
}

fn test_execute_script_without_auto_remove() ! {
	mut writer, mut sse := new_test_sse()!
	send_execute_script(mut sse, 'run()', auto_remove: false)!
	output := writer.str()
	assert output.contains('<script>run()</script>')
	assert !output.contains('data-effect')
}

fn test_execute_script_event_id_and_retry() ! {
	mut writer, mut sse := new_test_sse()!
	send_execute_script(mut sse, 'run()', event_id: 'script-1', retry_duration: 2000)!
	output := writer.str()
	assert output.contains('id: script-1')
	assert output.contains('retry: 2000')
}

fn test_patch_signals_value_struct() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_signals_value(mut sse, TestSignals{
		foo: 'x'
		n:   3
	})!
	output := writer.str()
	assert output.contains('data: signals {"foo":"x","n":3}')
}

fn test_patch_signals_value_nested() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_signals_value(mut sse, {
		'outer': map[string]int{
			'inner': 1
		}
	})!
	output := writer.str()
	assert output.contains('data: signals {"outer":{"inner":1}}')
}

fn test_patch_signals_value_escaping() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_signals_value(mut sse, {
		'x': 'a"b'
	})!
	output := writer.str()
	assert output.contains(r'data: signals {"x":"a\"b"}')
}

fn test_remove_signals_escaping() ! {
	mut writer, mut sse := new_test_sse()!
	send_remove_signals(mut sse, ['a b', 'c"d'])!
	output := writer.str()
	assert output.contains(r'data: signals {"a b":null,"c\"d":null}')
}

fn test_read_signals_invalid_json() ! {
	req := http.Request{
		method: .post
		data:   'not json'
	}
	read_signals[TestSignals](&req) or {
		assert err.msg() != ''
		return
	}
	assert false
}

fn test_read_signals_put() ! {
	req := http.Request{
		method: .put
		data:   '{"foo":"put","n":2}'
	}
	signals := read_signals[TestSignals](&req)!
	assert signals.foo == 'put'
	assert signals.n == 2
}

fn test_read_signals_get_with_other_query_params() ! {
	json := urllib.query_escape('{"foo":"bar"}')
	req := http.Request{
		method: .get
		url:    '/?x=1&${datastar_query_key}=${json}&y=2'
	}
	signals := read_signals[TestSignals](&req)!
	assert signals.foo == 'bar'
}

fn test_read_signals_get_full_url() ! {
	json := urllib.query_escape('{"foo":"full"}')
	req := http.Request{
		method: .get
		url:    'http://localhost/path?${datastar_query_key}=${json}'
	}
	signals := read_signals[TestSignals](&req)!
	assert signals.foo == 'full'
}

fn test_read_signals_post_empty_body() ! {
	req := http.Request{
		method: .post
		data:   ''
	}
	read_signals[TestSignals](&req) or {
		assert err.msg().contains('failed to parse Datastar signals')
		return
	}
	assert false
}

fn test_patch_elements_all_modes() ! {
	for mode in [ElementPatchMode.outer, .inner, .remove, .replace, .prepend, .append, .before,
		.after] {
		mut writer, mut sse := new_test_sse()!
		send_patch_elements(mut sse, '<div>x</div>', selector: '#x', mode: mode)!
		output := writer.str()
		if mode == .outer {
			assert !output.contains('data: mode')
		} else {
			assert output.contains('data: mode ${mode.str()}')
		}
	}
}

fn test_patch_elements_all_namespaces() ! {
	for namespace in [Namespace.html, .svg, .mathml] {
		mut writer, mut sse := new_test_sse()!
		send_patch_elements(mut sse, '<div>x</div>', namespace: namespace)!
		output := writer.str()
		if namespace == .html {
			assert !output.contains('data: namespace')
		} else {
			assert output.contains('data: namespace ${namespace.str()}')
		}
	}
}

fn test_remove_signals_event_id_and_retry() ! {
	mut writer, mut sse := new_test_sse()!
	send_remove_signals(mut sse, ['foo'], event_id: 'signals-1', retry_duration: 2000)!
	output := writer.str()
	assert output.contains('id: signals-1')
	assert output.contains('retry: 2000')
}

fn test_keepalive_flush_error_closes_stream() ! {
	mut writer := &MemoryWriter{}
	mut flusher := &ToggleFlusher{}
	mut sse := new_sse(mut writer, flusher: flusher)!
	flusher.fail = true
	sse.send_keepalive() or {
		assert err.msg().contains('failed to flush')
		assert sse.is_closed()
		return
	}
	assert false
}

fn test_read_signals_get_empty_url() ! {
	req := http.Request{
		method: .get
		url:    ''
	}
	read_signals[TestSignals](&req) or {
		assert err.msg().contains('failed to parse Datastar signals')
		return
	}
	assert false
}

fn test_remove_elements_event_id_and_retry() ! {
	mut writer, mut sse := new_test_sse()!
	send_remove_elements(mut sse, '#x', event_id: 'elements-1', retry_duration: 2000)!
	output := writer.str()
	assert output.contains('id: elements-1')
	assert output.contains('retry: 2000')
}

fn test_patch_signals_event_id_and_retry() ! {
	mut writer, mut sse := new_test_sse()!
	send_patch_signals(mut sse, '{}', event_id: 'signals-1', retry_duration: 2000)!
	output := writer.str()
	assert output.contains('id: signals-1')
	assert output.contains('retry: 2000')
}

fn test_read_signals_get_empty_datastar_value() ! {
	req := http.Request{
		method: .get
		url:    '/?${datastar_query_key}='
	}
	read_signals[TestSignals](&req) or {
		assert err.msg().contains('failed to parse Datastar signals')
		return
	}
	assert false
}

// A `</script>` in an interpolated value must not close the injected script
// element, otherwise the rest of the payload is parsed as markup (XSS).
const script_breakout = '</script><img src=x onerror=alert(1)>'

fn test_script_safe_escapes_script_breakout() {
	out := script_safe(script_breakout)
	assert !out.contains('<')
	assert !out.contains('>')
	assert out.contains(r'\u003c/script\u003e')
	// The escaping must stay valid JSON and decode back to the original value.
	decoded := json2.decode[string](out)!
	assert decoded == script_breakout
}

fn test_script_safe_keeps_plain_values() {
	assert script_safe('Alice') == '"Alice"'
	assert script_safe(42) == '42'
	assert script_safe(true) == 'true'
	assert script_safe({
		'x': 1
	}) == '{"x":1}'
}

fn test_script_safe_escapes_ampersand() {
	assert script_safe('a&b') == r'"a\u0026b"'
}

fn test_script_safe_escapes_line_separators() {
	out := script_safe('a\u2028b\u2029c')
	assert !out.contains('\u2028')
	assert !out.contains('\u2029')
	assert out == r'"a\u2028b\u2029c"'
}

fn test_dispatch_custom_event_escapes_detail() ! {
	e := dispatch_custom_event('ping', {
		'msg': script_breakout
	})!
	assert !e.text().contains('<img')
	assert e.text().contains(r'detail: {"msg":"\u003c/script\u003e')
}

fn test_dispatch_custom_event_escapes_event_name() ! {
	e := dispatch_custom_event(script_breakout, map[string]string{})!
	assert !e.text().contains('<img')
	assert e.text().contains(r'new CustomEvent("\u003c/script\u003e')
}

fn test_dispatch_custom_event_escapes_selector() ! {
	e := dispatch_custom_event('ping', map[string]string{}, selector: script_breakout)!
	assert !e.text().contains('<img')
	assert e.text().contains(r'document.querySelectorAll("\u003c/script\u003e')
}

fn test_execute_script_with_script_safe_value() ! {
	name := script_safe(script_breakout)
	e := execute_script('console.log(${name})')!
	assert !e.text().contains('<img')
	assert e.text().contains(r'console.log("\u003c/script\u003e')
}

fn test_prefetch_escapes_urls() ! {
	e := prefetch(['/a</script><img src=x>'])!
	assert !e.text().contains('<img')
	assert e.text().contains(r'/a\u003c/script\u003e\u003cimg src=x\u003e')
}

// ClosableWriter records the order of flush and close calls, so the transport
// lifecycle of a stream can be asserted.
struct ClosableWriter {
mut:
	log         []string
	fail_write  bool
	fail_flush  bool
	fail_close  bool
	close_count int
}

fn (mut w ClosableWriter) write(data []u8) !int {
	if w.fail_write {
		return error('write failed')
	}
	return data.len
}

fn (mut w ClosableWriter) flush() ! {
	w.log << 'flush'
	if w.fail_flush {
		return error('flush failed')
	}
}

fn (mut w ClosableWriter) close() ! {
	w.close_count++
	w.log << 'close'
	if w.fail_close {
		return error('close failed')
	}
}

fn test_sse_close_releases_closer() ! {
	mut writer := &ClosableWriter{}
	mut sse := new_sse(mut writer, write_headers: false, flusher: writer, closer: writer)!
	send_raw(mut sse, .patch_signals, ['signals {}'])!
	sse.close()!
	// new_sse flushes once, the write flushes once, close flushes once.
	assert writer.log == ['flush', 'flush', 'flush', 'close']
	assert writer.close_count == 1
	assert sse.is_closed()
}

fn test_sse_close_releases_closer_once() ! {
	mut writer := &ClosableWriter{}
	mut sse := new_sse(mut writer, write_headers: false, closer: writer)!
	sse.close()!
	sse.close()!
	assert writer.close_count == 1
}

fn test_sse_without_closer_does_not_close_anything() ! {
	mut writer := &ClosableWriter{}
	mut sse := new_sse(mut writer, write_headers: false)!
	sse.close()!
	assert writer.close_count == 0
}

fn test_sse_write_error_releases_closer() ! {
	mut writer := &ClosableWriter{
		fail_write: true
	}
	mut sse := new_sse(mut writer, write_headers: false, closer: writer)!
	send_raw(mut sse, .patch_signals, ['signals {}']) or {
		assert err.msg().contains('failed to write')
		assert sse.is_closed()
		assert writer.close_count == 1
		return
	}
	assert false
}

fn test_sse_flush_error_releases_closer() ! {
	mut writer := &ClosableWriter{}
	mut sse := new_sse(mut writer, write_headers: false, flusher: writer, closer: writer)!
	writer.fail_flush = true
	send_raw(mut sse, .patch_signals, ['signals {}']) or {
		assert err.msg().contains('failed to flush')
		assert writer.close_count == 1
		return
	}
	assert false
}

fn test_sse_close_error_is_reported_and_closer_released() ! {
	mut writer := &ClosableWriter{
		fail_close: true
	}
	mut sse := new_sse(mut writer, write_headers: false, closer: writer)!
	sse.close() or {
		assert err.msg().contains('failed to close SSE stream')
		assert sse.is_closed()
		assert writer.close_count == 1
		// A second close must not retry the failed closer.
		sse.close() or { assert err.msg().contains('failed to close') }
		assert writer.close_count == 1
		return
	}
	assert false
}

fn test_sse_close_after_write_failure_does_not_reclose() ! {
	mut writer := &ClosableWriter{
		fail_write: true
	}
	mut sse := new_sse(mut writer, write_headers: false, closer: writer)!
	send_raw(mut sse, .patch_signals, ['signals {}']) or {}
	sse.close()!
	assert writer.close_count == 1
}

fn signals_error_kind[T](req &http.Request) ?SignalsErrorKind {
	read_signals[T](req) or {
		if err is SignalsError {
			return err.kind
		}
		return none
	}
	return none
}

fn test_read_signals_missing_is_a_signals_error() {
	req := http.Request{
		method: .get
		url:    '/plain'
	}
	assert signals_error_kind[TestSignals](&req)? == .missing
	// The message stays the same, so existing handlers keep working.
	read_signals[TestSignals](&req) or {
		assert err is SignalsError
		assert err.msg() == 'failed to parse Datastar signals: empty input'
	}
}

fn test_read_signals_malformed_json() {
	req := http.Request{
		method: .post
		data:   '{"foo":'
	}
	assert signals_error_kind[TestSignals](&req)? == .malformed
	read_signals[TestSignals](&req) or {
		assert err is SignalsError
		assert err.msg().contains('failed to parse Datastar signals')
	}
}

fn test_read_signals_wrong_shape_is_malformed() {
	req := http.Request{
		method: .post
		data:   '{"n":"not a number"}'
	}
	assert signals_error_kind[TestSignals](&req)? == .malformed
}

fn test_read_signals_rejects_non_json_content_type() {
	mut req := http.Request{
		method: .post
		data:   'foo=bar'
	}
	req.header.set(.content_type, 'application/x-www-form-urlencoded')
	read_signals[TestSignals](&req) or {
		assert err is SignalsError
		assert err.kind == .malformed
		assert err.msg().contains('JSON only')
		assert err.msg().contains('application/x-www-form-urlencoded')
		return
	}
	assert false
}

fn test_read_signals_accepts_json_content_type_variants() {
	for content_type in ['application/json', 'application/json; charset=utf-8',
		'application/vnd.datastar+json'] {
		mut req := http.Request{
			method: .post
			data:   '{"foo":"ok"}'
		}
		req.header.set(.content_type, content_type)
		signals := read_signals[TestSignals](&req)!
		assert signals.foo == 'ok', content_type
	}
}

fn test_read_signals_default_in_or_block() {
	// The documented pattern for handlers where "no signals" is a normal state:
	// it covers both a request without signals and a malformed payload.
	fallback := TestSignals{
		foo: 'fallback'
	}
	missing := http.Request{
		method: .get
		url:    '/plain'
	}
	assert (read_signals[TestSignals](&missing) or { fallback }).foo == 'fallback'
	malformed := http.Request{
		method: .post
		data:   '{"foo":'
	}
	assert (read_signals[TestSignals](&malformed) or { fallback }).foo == 'fallback'
	found := http.Request{
		method: .post
		data:   '{"foo":"bar"}'
	}
	assert (read_signals[TestSignals](&found) or { fallback }).foo == 'bar'
}

fn test_datastar_url() {
	url := datastar_url('/characters/search', {
		'q': 'Live & loud'
	})
	assert url == '/characters/search?datastar=%7B%22q%22%3A%22Live+%26+loud%22%7D'
}

fn test_datastar_url_appends_to_an_existing_query() {
	assert datastar_url('/x?page=2', {
		'q': 'a'
	}) == '/x?page=2&datastar=%7B%22q%22%3A%22a%22%7D'
	// A trailing separator is not doubled.
	assert datastar_url('/x?', {
		'q': 'a'
	}) == '/x?datastar=%7B%22q%22%3A%22a%22%7D'
	assert datastar_url('/x?page=2&', {
		'q': 'a'
	}) == '/x?page=2&datastar=%7B%22q%22%3A%22a%22%7D'
}

fn test_datastar_url_with_empty_path() {
	assert datastar_url('', {
		'q': 'a'
	}) == '?datastar=%7B%22q%22%3A%22a%22%7D'
}

fn test_datastar_url_round_trips_through_read_signals() {
	url := datastar_url('/characters/search', TestSignals{
		foo: 'a b&c=d#e+f?g'
		n:   3
	})
	req := http.Request{
		method: .get
		url:    url
	}
	signals := read_signals[TestSignals](&req)!
	assert signals.foo == 'a b&c=d#e+f?g'
	assert signals.n == 3
}

fn test_patch_signals_rejects_invalid_json() {
	patch_signals('{"count":') or {
		assert err.msg().contains('not valid JSON')
		return
	}
	assert false
}

fn test_patch_signals_rejects_non_object_json() {
	// The client applies a patch with `for (let k in patch)`: an array writes
	// numeric keys into the signals store, and every other non-object is a silent
	// no-op. Both are rejected here instead.
	for payload in ['[1,2]', '"text"', 'null', '42', 'true'] {
		patch_signals(payload) or {
			assert err.msg().contains('must be a JSON object')
			continue
		}
		assert false, payload
	}
	patch_signals_value([1, 2]) or {
		assert err.msg().contains('must be a JSON object')
		return
	}
	assert false
}

fn test_patch_signals_data_stays_low_level() {
	// `patch_signals_data` is the raw builder and does not validate: callers that
	// need full control build the event themselves.
	assert patch_signals_data('not json') == ['signals not json']
}

fn test_event_rejects_a_newline_in_event_id() {
	for value in ['a\nb', 'a\rb', 'a\r\nb'] {
		event(.patch_signals, ['signals {}'], event_id: value) or {
			assert err.msg().contains('event_id must not contain a newline')
			continue
		}
		assert false, value
	}
}

fn test_patch_elements_rejects_a_newline_in_its_fields() {
	patch_elements('<div/>', selector: '#a\nb') or {
		assert err.msg().contains('selector must not contain a newline')
		return
	}
	assert false
	patch_elements('<div/>',
		selector:                 '#a'
		use_view_transition:      true
		view_transition_selector: '#a\rb'
	) or {
		assert err.msg().contains('view_transition_selector must not contain a newline')
		return
	}
	assert false
}

fn test_execute_script_escapes_attribute_values() ! {
	e := execute_script('console.log(1)',
		attributes: {
			'nonce': 'a"b&c<d>e'
		}
	)!
	assert e.text().contains('nonce="a&#34;b&amp;c&lt;d&gt;e"')
}

fn test_execute_script_rejects_an_invalid_attribute_name() {
	execute_script('console.log(1)',
		attributes: {
			'a" onerror="alert(1)': 'x'
		}
	) or {
		assert err.msg().contains('invalid attribute name')
		return
	}
	assert false
}

fn test_execute_script_keeps_raw_attributes_verbatim() ! {
	e := execute_script('console.log(1)', raw_attributes: ['data-raw="a&b"'])!
	assert e.text().contains('data-raw="a&b"')
}

fn test_execute_script_accepts_alpine_style_attribute_names() ! {
	e := execute_script('console.log(1)',
		attributes: {
			'@click':     'go()'
			':class':     'active'
			'x-on:click': 'go()'
		}
	)!
	assert e.text().contains('@click="go()"')
	assert e.text().contains(':class="active"')
	assert e.text().contains('x-on:click="go()"')
}

fn test_patch_elements_requires_a_selector_outside_outer_and_replace() {
	// The client throws PatchElementsExpectedSelector for these, so fail here.
	for mode in [ElementPatchMode.inner, .remove, .prepend, .append, .before, .after] {
		patch_elements('<div>x</div>', mode: mode) or {
			assert err.msg().contains('selector is required unless mode is .outer or .replace')
			continue
		}
		assert false, mode.str()
	}
	patch_elements('<div>x</div>')!
	patch_elements('<div id="x">x</div>', mode: .replace)!
}

fn test_sse_headers_override_is_case_insensitive() ! {
	mut writer := &MemoryWriter{}
	mut sse := new_sse(mut writer,
		headers: {
			'content-type': 'text/event-stream; charset=utf-8'
		}
	)!
	output := writer.str()
	assert output.count('Content-Type:') == 1
	assert output.contains('Content-Type: text/event-stream; charset=utf-8\r\n')
	sse.close()!
}

fn test_sse_headers_must_keep_the_content_type() {
	new_sse(mut &MemoryWriter{},
		headers: {
			'Content-Type': 'text/html'
		}
	) or {
		assert err.msg().contains('Content-Type must be text/event-stream')
		return
	}
	assert false
}

fn test_sse_headers_reject_a_line_break() {
	new_sse(mut &MemoryWriter{},
		headers: {
			'X-Extra': 'a\r\nX-Injected: 1'
		}
	) or {
		assert err.msg().contains('header `X-Extra` contains a line break')
		return
	}
	assert false
}

fn test_sse_headers_reject_an_invalid_name() {
	new_sse(mut &MemoryWriter{},
		headers: {
			'X Bad': 'value'
		}
	) or {
		assert err.msg().contains('invalid header name')
		return
	}
	assert false
}

fn test_sse_headers_without_write_headers_are_rejected() {
	new_sse(mut &MemoryWriter{},
		write_headers: false
		headers:       {
			'X-Extra': 'value'
		}
	) or {
		assert err.msg().contains('headers are not written when write_headers is false')
		return
	}
	assert false
}

// SlowWriter is a plain buffered writer: it is not thread-safe, like the
// transports the stream is normally given, and it appends byte by byte so that a
// frame written without the stream lock would visibly interleave with another.
struct SlowWriter {
mut:
	buf []u8
}

fn (mut w SlowWriter) write(data []u8) !int {
	for byte in data {
		w.buf << byte
	}
	return data.len
}

fn (mut w SlowWriter) str() string {
	return w.buf.bytestr()
}

fn write_frames(mut sse ServerSentEventGenerator, task int, count int, done chan int) {
	defer {
		done <- task
	}
	for n in 0 .. count {
		event := patch_signals_value({
			'task': task
			'n':    n
		}) or { return }
		sse.write(event) or { return }
	}
}

fn test_concurrent_writes_are_serialized() ! {
	mut writer := &SlowWriter{}
	mut sse := new_sse(mut writer, write_headers: false)!
	tasks := 4
	per_task := 25
	done := chan int{cap: tasks}
	for task in 0 .. tasks {
		spawn write_frames(mut sse, task, per_task, done)
	}
	for _ in 0 .. tasks {
		_ := <-done
	}
	sse.close()!
	output := writer.str()
	// The writer is not thread-safe, so the frames stay whole only because each
	// one is written under the stream lock. Drop the lock in `write` and this
	// fails on torn frames.
	assert output.count('event: datastar-patch-signals\n') == tasks * per_task
	assert output.count('data: signals ') == tasks * per_task
	assert output.count('\n\n') == tasks * per_task
	assert output.ends_with('\n\n')
}

// BlockingWriter stops inside its first write until the test releases it, so the
// stream lock is held for a known, controlled amount of time.
struct BlockingWriter {
mut:
	started chan bool
	release chan bool
	buf     []u8
}

fn (mut w BlockingWriter) write(data []u8) !int {
	w.started <- true
	_ := <-w.release
	w.buf << data
	return data.len
}

fn (mut w BlockingWriter) str() string {
	return w.buf.bytestr()
}

fn write_one(mut sse ServerSentEventGenerator, event Event) {
	sse.write(event) or {}
}

fn close_stream(mut sse ServerSentEventGenerator, closed chan bool) {
	sse.close() or {}
	closed <- true
}

// close() must not finish while a write is in flight: the transport is released
// at that point, so a late frame would be lost or truncated.
fn test_close_waits_for_the_write_in_flight() ! {
	started := chan bool{cap: 1}
	release := chan bool{cap: 1}
	closed := chan bool{cap: 1}
	mut writer := &BlockingWriter{
		started: started
		release: release
	}
	mut sse := new_sse(mut writer, write_headers: false)!
	spawn write_one(mut sse, patch_signals('{"n":1}')!)
	_ := <-started
	spawn close_stream(mut sse, closed)
	select {
		_ := <-closed {
			assert false, 'close() returned while a write was in flight'
		}
		50 * time.millisecond {
		}
	}
	release <- true
	_ := <-closed
	assert sse.is_closed()
	assert writer.str().contains('data: signals {"n":1}')
}
