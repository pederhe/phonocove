# Local agent recipes

Use the server's advertised schemas. These examples show tool arguments. Substitute IDs returned by the current player. No request may exceed 8 KiB including the tool name and arguments.

## Read a library

- `get_library_stats({})` returns counts, a snapshot ID and `asOf` in Unix seconds. `search_library({"query":"Jazz"})` returns `tracks`. Use `get_artist_details({"artist":"Blue"})` for exact credits and aliases. The older `find_similar_artists` concerns identity and spelling.
- `get_favorites({})` includes rated items, even low ratings. `get_listening_stats({"ids":["TRACK"]})` returns plays, optional lastPlayed, liked, favoriteAlbum and optional star ratings. Omit ids to walk the catalog. Plays count at the earlier of 30 seconds and half the duration. An absent lastPlayed is unknown.
- `list_playlists({})` lists names. `list_playlists({"name":"Week 1"})` returns tracks and listening data. A smart playlist is evaluated now. For multi-page tools with `items`, send `offset` from the previous `nextOffset` until absent. Within one pass keep the same filters and snapshot. Batch ID lookups accept 50 IDs. Stats and other paged results contain up to 20 rows.
- `get_library_changes({"since":0})` returns current additions, changed sources and local track corrections. For incremental work save the start time from `get_library_stats` only after processing all pages. This is not a deletion log. Rescan current membership if removals matter. Keep a separate list of failed analyses, or revisit `list_unanalyzed_tracks`. Missing individual fields in partially analyzed songs require `get_audio_features_batch`.

## AI picks and personal stations

Read `get_recommendations({})` first. It returns the current `provider` when configured (`codex`, `agy`, or `claude`), `busy`, `loaded`, and optionally `daily` and `lastJob`. With no provider, the listener can choose one in For You → Recommendation Settings. Wait for loading to finish. Both start tools must echo the configured provider. Never change services for the listener.

For a requested new For You selection, call `start_ai_recommendations` once. The example assumes the player reports Codex. Both tools default to whole albums across the library, independent of the current page. Use `tracks` for individual songs.

```json
{"provider":"codex","scope":"albums"}
```

Read `list_stations({})` for saved `items`, `limit` (8) and local `ideas`. Pass a station `id` to read its cached result. For a new station, call `create_station` with a short listening request of up to 200 characters. To use a suggested idea, copy its request and optional `anchorId` from the current index.

```json
{"provider":"codex","request":"Quiet piano trios for a rainy evening","scope":"tracks"}
```

For a requested refresh, pass the exact saved request and its current `id` as `replaceId` to `create_station`. Success returns a new station ID. On `conflict`, `stale_id` or `station_limit`, re-read the list and report the conflict or limit. Do not create a duplicate or delete another station.

Both starts return `running` and a `jobId`. Poll `get_recommendations({"jobId":"JOB"})` every few seconds for up to two minutes. A successful job returns `succeeded`, `result.items` and, for a station, `stationId`. Each available choice includes temporary track IDs (`ids`) and a reason. Skip unavailable choices. Verify a station with `list_stations({"id":"STATION"})`. A failed job includes `problem`. Stop on `failed`, `cancelled`, `superseded`, or `unknown_job`. Only the latest agent job is tracked in memory. After a connection timeout, inspect `lastJob` and the saved results before considering any retry. If still running, report the pending job ID. Reading never calls the provider.

## Analyze locally

`list_unanalyzed_tracks({})` lists tracks without agent features. `get_audio_features_batch({"ids":["TRACK"]})` returns available measurements plus optional `features`. When needed, `get_track_files({"ids":["TRACK"]})` returns path, offline flag, startSeconds and durationSeconds. Use these segment bounds even when multiple IDs share a file. Check that the file did not change during analysis.

`set_music_features` replaces the agent feature object for each ID. Each batch accepts at most 25 distinct current IDs. Include source and version and at least one measured or inferred field. Leave unavailable fields out. Do not overwrite richer existing analysis with a partial result. If different tools contribute, identify the combined pipeline and versions. Values here are illustrative.

```json
{"items":[{"id":"TRACK","features":{"source":"Example analyzer","version":"1","bpm":78,"energy":0.32,"instrumentalness":0.95,"key":"D minor","moods":["Calm"],"instruments":["Piano"],"styles":["Minimalism"],"scenes":["Reading"]}}]}
```

## Preview and save

`preview_category` evaluates the same rule used by the player. Check `albums`, `tracks` and sample `items`. Example of a quiet, slow selection with alternative mood labels and an exclusion:

```json
{"rule":{"features":{"maxBPM":89.99,"maxEnergy":0.399,"moods":["Calm","Airy"]},"filters":{"exclude":"Live"}}}
```

Use inclusive Min/Max ranges named `minBPM`, `maxBPM`, `minEnergy`, `maxEnergy`, `minInstrumentalness`, `maxInstrumentalness`. BPM is positive up to 500. The other two ranges are 0–1. A required but missing property fails. Match alternatives within each tag array, intersect the populated fields. Use actual labels from the library.

- `albumActivity` is one of `unopened`, `partial`, `covered` or `forgotten` (known last play over 90 days ago). The app considers the entire album family before track filters. Covered requires a counted play for every track in one edition, including every disc.
- `filters.any` changes ordinary track conditions to OR. Album activity, folders, exclusions, feature filters and each group still constrain results. A typical group is `{"mode":"any","terms":[{"field":"genre","value":"Jazz"},{"field":"tags","value":"Blue"}]}`. Put groups in `rule.groups`. Other modes are `all` and `none`. Personal tags use exact matching. Other fields use substring matches.
- `list_categories({})` lists names and IDs. Pass `{"id":"CATEGORY"}` to retrieve a definition and results. To create, send the preview definition plus `name` to `save_category`. To replace, include its existing `id` and full intended definition. Omit empty folders and unset optional fields. Do not send offset or result fields. Existing manual labels stay separate.
- `save_playlist({"name":"Week 2","ids":["TRACK"]})` creates a fixed list. Use `mode` of `append` for further batches of up to 120 IDs. Duplicates are skipped. Use `replace` only for a requested replacement. For a smart list pass `rule` instead of `ids`. Read back with `list_playlists`.
- For `stale_id` wait for indexing and re-resolve. For `conflict` inspect the existing name and definition. For `invalid_arguments` check bounds, ID count, schema and types. Keep a failing batch separate from successful ones.
