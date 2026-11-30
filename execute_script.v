module datastar

import encoding.html
import strings

// ExecuteScriptOptions configures the injected `<script>`: its attributes, the
// frame `id` and `retry`, and whether the tag removes itself after running.
@[params]
pub struct ExecuteScriptOptions {
pub:
	event_id       string
	retry_duration int
	auto_remove    bool = true
	attributes     map[string]string
	raw_attributes []string
}

// is_valid_attribute_name reports whether `name` can be written into a tag
// unescaped. The HTML spec forbids space, quotes, `<`, `>`, `/`, `=` and control
// characters in attribute names; `@click`, `:class` and `x-on:click` stay legal,
// so Alpine/Vue style attributes keep working.
fn is_valid_attribute_name(name string) bool {
	if name == '' {
		return false
	}
	for c in name {
		if c <= 0x20 || c >= 0x7f || c in [`"`, `'`, `<`, `>`, `/`, `=`] {
			return false
		}
	}
	return true
}

// build_script_tag builds the injected `<script>` element. Values from
// `options.attributes` are escaped and their names validated; `raw_attributes`
// are inserted verbatim and stay the caller's responsibility.
fn build_script_tag(script string, options ExecuteScriptOptions) !string {
	mut attrs := []string{cap: options.attributes.len + options.raw_attributes.len + 1}
	attrs << options.raw_attributes
	// Sorted, so the same options always produce the same tag.
	mut keys := options.attributes.keys()
	keys.sort()
	for key in keys {
		value := options.attributes[key]
		if !is_valid_attribute_name(key) {
			return error('execute_script: invalid attribute name `${key}`')
		}
		if value == '' {
			attrs << key
		} else {
			attrs << '${key}="${html.escape(value)}"'
		}
	}
	if options.auto_remove {
		attrs << 'data-effect="el.remove()"'
	}
	mut tag := strings.new_builder(64 + script.len)
	tag.write_string('<script')
	for attr in attrs {
		tag.write_string(' ')
		tag.write_string(attr)
	}
	tag.write_string('>')
	tag.write_string(script)
	tag.write_string('</script>')
	return tag.str()
}

// execute_script patches a `<script>` that runs `script` in the page. Interpolate
// values with `script_safe`.
pub fn execute_script(script string, options ExecuteScriptOptions) !Event {
	if script == '' {
		return error('execute_script: script is required')
	}
	tag := build_script_tag(script, options)!
	return patch_elements(tag,
		selector:       'body'
		mode:           .append
		event_id:       options.event_id
		retry_duration: options.retry_duration
	)
}

struct PrefetchRule {
	source string
	urls   []string
}

struct SpeculationRules {
	prefetch []PrefetchRule
}

// prefetch asks the browser to prefetch `urls`, using a speculation rules script.
pub fn prefetch(urls []string, options ExecuteScriptOptions) !Event {
	if urls.len == 0 {
		return error('prefetch: at least one URL is required')
	}
	rules := SpeculationRules{
		prefetch: [PrefetchRule{ source: 'list', urls: urls }]
	}
	mut attributes := options.attributes.clone()
	attributes['type'] = 'speculationrules'
	return execute_script(script_safe(rules),
		event_id:       options.event_id
		retry_duration: options.retry_duration
		auto_remove:    false
		attributes:     attributes
		raw_attributes: options.raw_attributes
	)
}

// DispatchCustomEventOptions configures `dispatch_custom_event`: the target
// selector and the `CustomEvent` flags.
@[params]
pub struct DispatchCustomEventOptions {
pub:
	event_id       string
	retry_duration int
	selector       string = 'document'
	bubbles        bool   = true
	cancelable     bool   = true
	composed       bool   = true
}

// dispatch_custom_event fires a `CustomEvent` named `event_name` with `detail`
// in the page. `detail` is encoded with `script_safe`.
pub fn dispatch_custom_event[T](event_name string, detail T, options DispatchCustomEventOptions) !Event {
	if event_name == '' {
		return error('dispatch_custom_event: event name is required')
	}
	elements_js := if options.selector == '' || options.selector == 'document' {
		'[document]'
	} else {
		'document.querySelectorAll(${script_safe(options.selector)})'
	}
	js := '
{
	const elements = ${elements_js};
	const event = new CustomEvent(${script_safe(event_name)}, {
		bubbles: ${options.bubbles},
		cancelable: ${options.cancelable},
		composed: ${options.composed},
		detail: ${script_safe(detail)},
	});
	elements.forEach((element) => {
		element.dispatchEvent(event);
	});
}'
	return execute_script(js,
		event_id:       options.event_id
		retry_duration: options.retry_duration
	)
}
