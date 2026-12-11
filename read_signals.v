module datastar

import json2
import net.http
import net.urllib

// SignalsErrorKind classifies why `read_signals` or `decode_signals` failed.
pub enum SignalsErrorKind {
	// The request carries no signals at all. This is a normal state: a client
	// sends no signals when nothing is bound.
	missing
	// The payload is present but unusable: it is not JSON, the request is not
	// JSON either, or the JSON does not fit the requested type.
	malformed
}

// SignalsError is the error `read_signals` returns. Inspect it with `is` instead
// of matching on the message, so "the client sent nothing" stays separate from
// "the client sent garbage":
//
//	signals := datastar.read_signals[SearchSignals](&req) or {
//		if err is datastar.SignalsError && err.kind == .malformed {
//			return ctx.bad_request('malformed Datastar signals')
//		}
//		SearchSignals{}
//	}
//
// `Error` is embedded for `IError.code()`; classify failures by `kind`.
pub struct SignalsError {
	Error
pub:
	kind   SignalsErrorKind
	detail string
}

// msg returns the human-readable message; `kind` is the machine-readable part.
pub fn (err SignalsError) msg() string {
	return match err.kind {
		.missing { 'failed to parse Datastar signals: empty input' }
		.malformed { 'failed to parse Datastar signals: ${err.detail}' }
	}
}

// read_signals decodes the signals of a Datastar request. `GET` and `DELETE`
// read the `datastar` query parameter, every other method reads a JSON body.
//
// The error is a `SignalsError`: `.missing` when the request has no signals,
// `.malformed` when it has signals that cannot be used. A handler where "no
// signals" is a normal state answers with a default in the `or` block:
//
//	signals := datastar.read_signals[SearchSignals](req) or { SearchSignals{} }
//
// That swallows malformed payloads too; inspect `kind` where they must be
// rejected.
pub fn read_signals[T](req &http.Request) !T {
	mut json_string := ''
	if req.method == .get || req.method == .delete {
		if req.url != '' {
			url := urllib.parse_request_uri(req.url) or {
				return SignalsError{
					kind:   .malformed
					detail: 'unparsable request url: ${err.msg()}'
				}
			}
			json_string = url.query().get(datastar_query_key) or { '' }
		}
	} else {
		content_type := req.header.get(.content_type) or { '' }
		if !is_json_content_type(content_type) {
			return SignalsError{
				kind:   .malformed
				detail: 'signals are JSON only, got content type "${content_type}"; form payloads are not signals'
			}
		}
		json_string = req.data
	}
	return decode_signals[T](json_string)
}

// decode_signals decodes a signals JSON string. It is the framework-neutral half
// of `read_signals`: a framework that is not `net.http` extracts the query value
// or the body itself and calls this, so it still gets a `SignalsError` instead of
// a raw `json2` error.
//
// An empty string is `.missing`; anything that does not decode into `T` is
// `.malformed`. A framework that reads a JSON body validates its Content-Type
// with `is_json_content_type` first, as `read_signals` does.
//
//	signals := datastar.decode_signals[SearchSignals](c.req.query('datastar')) or {
//		if err is datastar.SignalsError && err.kind == .malformed {
//			return c.bad_request('malformed Datastar signals')
//		}
//		SearchSignals{}
//	}
pub fn decode_signals[T](json_string string) !T {
	if json_string == '' {
		return SignalsError{
			kind: .missing
		}
	}
	return json2.decode[T](json_string) or {
		return SignalsError{
			kind:   .malformed
			detail: err.msg()
		}
	}
}

// is_json_content_type reports whether a Content-Type can carry signals. An
// empty header is accepted: the request may come from a test or a client that
// does not set it, and the body still has to be JSON. It is public so a
// framework that is not `net.http` can apply the same check before
// `decode_signals`.
pub fn is_json_content_type(content_type string) bool {
	ct := content_type.all_before(';').trim_space().to_lower()
	return ct == '' || ct == 'application/json' || ct.ends_with('+json')
}
