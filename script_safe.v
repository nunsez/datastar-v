module datastar

import json2

// script_safe encodes `value` as JSON and escapes the characters that can
// terminate the surrounding `<script>` element.
//
// `json2.encode` alone is not safe inside a `<script>`: a value containing
// `</script>` closes the element early, so the rest of the payload is parsed
// as markup. That is an XSS vector as soon as the value comes from a request.
// Use `script_safe` instead of `json2.encode` for every value interpolated into
// JavaScript that is sent through `execute_script` or `dispatch_custom_event`.
//
// The escaping is valid JSON, so the decoded value is unchanged:
//
//	name := datastar.script_safe(req.query['name'])
//	sse.write(datastar.execute_script('console.log(${name})')!)!
pub fn script_safe[T](value T) string {
	// `&` first, so the other escapes are not rewritten again. JSON syntax has
	// no `<`, `>` or `&` outside string literals, so a plain replace only ever
	// touches the encoded payload.
	return json2.encode(value).replace('&', r'\u0026').replace('<', r'\u003c').replace('>', r'\u003e').replace('\u2028',
		r'\u2028').replace('\u2029', r'\u2029')
}
