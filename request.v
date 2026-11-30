module datastar

import json2
import net.http
import net.urllib

// is_datastar_request reports whether a request came from the Datastar client. It
// checks for the `Datastar-Request` header, which the client sends in every
// content type, including form mode. Use it to guard a route that answers with
// SSE, so opening that route in a browser does not render a raw frame.
pub fn is_datastar_request(req &http.Request) bool {
	return req.header.contains_custom(datastar_request_header)
}

// datastar_url builds the URL a `GET` or `DELETE` Datastar request uses: the
// signals are encoded as JSON and put into the `datastar` query parameter.
//
// It exists for tests, where hand-building that parameter is easy to get wrong:
//
//	url := datastar.datastar_url('/characters/search', {'q': 'Live & loud'})
//	req := http.Request{
//		method: .get
//		url:    url
//	}
//	signals := datastar.read_signals[SearchSignals](&req)!
//
// A path that already has a query string gets the parameter appended with `&`.
pub fn datastar_url[T](path string, signals T) string {
	encoded := urllib.query_escape(json2.encode(signals))
	if path == '' {
		return '?${datastar_query_key}=${encoded}'
	}
	separator := if path.ends_with('?') || path.ends_with('&') {
		''
	} else if path.contains('?') {
		'&'
	} else {
		'?'
	}
	return '${path}${separator}${datastar_query_key}=${encoded}'
}
