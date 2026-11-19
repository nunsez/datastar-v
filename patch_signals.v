module datastar

@[params]
pub struct PatchSignalsOptions {
pub:
	event_id        string
	retry_duration  int
	only_if_missing bool
}

@[params]
pub struct RemoveSignalsOptions {
pub:
	event_id        string
	retry_duration  int
	only_if_missing bool
}
