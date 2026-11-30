module datastar

// PatchElementsOptions configures an elements patch: the target selector, the
// patch mode and namespace, and the optional view transition.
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

// RemoveElementsOptions carries the frame fields of `remove_elements`.
@[params]
pub struct RemoveElementsOptions {
pub:
	event_id       string
	retry_duration int
}
