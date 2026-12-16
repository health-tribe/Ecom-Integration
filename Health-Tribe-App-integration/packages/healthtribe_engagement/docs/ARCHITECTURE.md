# Architecture

Events and normalized account-scoped snapshots -> serialized service -> profile/store -> independent rules -> priority selector -> notification port. The core observes only. No network dependency. FilePort uses atomic rename and is single writer; host should supply an existing protected persistence port. Fixed IST calendar default, injected calendar policy. Future social events are registered but no social verification exists. Configuration is constructor-injected, disabled by default; no remote config.
