# Event contract

See EventType in lib/src/models/models.dart. Events require stable id, account, type, occurrence timestamp, optional entity and local activity day. Host must emit only confirmed events. App open is not meaningful health activity. Historical step sync is not a completed daily goal. Social events are reserved only. No arbitrary metadata or sensitive payloads.
