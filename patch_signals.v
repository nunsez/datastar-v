module datastar

// PatchSignalsOptions configures a signals patch: the frame fields and
// `only_if_missing`.
@[params]
pub struct PatchSignalsOptions {
pub:
	event_id        string
	retry_duration  int
	only_if_missing bool
}

// RemoveSignalsOptions carries the frame fields of `remove_signals`.
@[params]
pub struct RemoveSignalsOptions {
pub:
	event_id       string
	retry_duration int
}
