module datastar

import json2
import net.http
import net.urllib

pub fn is_datastar_request(req &http.Request) bool {
	return req.header.contains_custom(datastar_request_header)
}

pub fn read_signals[T](req &http.Request) !T {
	mut json_string := ''
	if req.method == .get || req.method == .delete {
		if req.url == '' {
			return error('failed to parse Datastar signals: empty input')
		}
		url := urllib.parse_request_uri(req.url)!
		json_string = url.query().get(datastar_query_key) or { '' }
	} else {
		json_string = req.data
	}
	if json_string == '' {
		return error('failed to parse Datastar signals: empty input')
	}
	return json2.decode[T](json_string)!
}
