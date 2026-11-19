module datastar

import json2
import strings

@[noinit]
pub struct Event {
	frame string
}

pub fn (event Event) text() string {
	return event.frame
}

pub fn event(event_type EventType, data_lines []string, options SSEEventOptions) Event {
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

pub fn raw_event(frame string) Event {
	return Event{ frame: frame }
}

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

pub fn patch_elements(elements string, options PatchElementsOptions) !Event {
	if elements == '' && options.selector == '' {
		return error('patch_elements: elements or selector is required')
	}
	if elements == '' && options.mode != .remove {
		return error('patch_elements: elements must not be empty unless mode is remove')
	}
	return event(.patch_elements, patch_elements_data(elements, options),
		event_id:       options.event_id
		retry_duration: options.retry_duration
	)
}

pub fn patch_signals(signals string, options PatchSignalsOptions) !Event {
	if signals == '' {
		return error('patch_signals: signals is required')
	}
	return event(.patch_signals, patch_signals_data(signals, options),
		event_id:       options.event_id
		retry_duration: options.retry_duration
	)
}

pub fn patch_signals_value[T](signals T, options PatchSignalsOptions) !Event {
	return patch_signals(json2.encode(signals), options)
}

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

pub fn remove_signals(keys []string, options RemoveSignalsOptions) !Event {
	if keys.len == 0 {
		return error('remove_signals: at least one key is required')
	}
	mut parts := []string{cap: keys.len}
	for key in keys {
		parts << '${json2.encode(key)}:null'
	}
	return patch_signals('{${parts.join(',')}}',
		event_id:        options.event_id
		retry_duration:  options.retry_duration
		only_if_missing: options.only_if_missing
	)
}

pub fn remove_signal(key string, options RemoveSignalsOptions) !Event {
	return remove_signals([key], options)
}
