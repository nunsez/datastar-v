module datastar

@[params]
pub struct PatchElementsOptions {
pub:
	event_id                 string
	retry_duration           int
	selector                 string
	mode                     ElementPatchMode = .outer
	namespace                Namespace        = .html
	use_view_transition      bool
	view_transition_selector string
}

@[params]
pub struct RemoveElementsOptions {
pub:
	event_id       string
	retry_duration int
}
