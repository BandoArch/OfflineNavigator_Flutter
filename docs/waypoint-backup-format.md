# Offline Navigator waypoint backup — JSON v1

This is an ordinary, independently parseable **UTF-8 JSON document**, not a SQLite database, MBTiles file, proprietary container or encrypted archive. **It contains potentially sensitive saved locations, names and notes.** Store it privately. It contains no cached/live GPS fixes, maps, permissions, internal paths or application configuration. There is no app upload/sync service; a document provider chosen by the user may itself upload files.

## Envelope

Exactly these members are supported in version 1:

| Member | Type | Meaning |
| --- | --- | --- |
| `format` | string | Exactly `offline-navigator-waypoints`. This format identifier does not depend on the template Android application ID. |
| `version` | integer | Exactly `1`. This is the interchange format version, not a database migration request. |
| `exported_at` | string | UTC export time, `YYYY-MM-DDTHH:mm:ss.SSSZ`. |
| `waypoints` | array | Zero to **10,000** waypoint objects. An empty array is a valid backup. |

Maximum encoded/imported file length: **16,777,216 bytes (16 MiB)**, including whitespace and the final newline. Both byte and count limits apply; notes-heavy collections can reach the byte limit first. Export fails before a destination is opened if the complete set cannot fit. No partial/subset backup is silently substituted.

## Waypoint objects

| Member | Type | Rules |
| --- | --- | --- |
| `id` | string | Exactly 32 lowercase hexadecimal characters; stable identity preserved on restore. Unique within the file. |
| `name` | string | 1–120 Unicode scalar values; existing waypoint normalization/control-character rules below. |
| `latitude` | JSON number | Finite WGS84 decimal degrees, **−85.05112878 through +85.05112878**, matching existing Web Mercator waypoint storage. |
| `longitude` | JSON number | Finite WGS84 decimal degrees, **−180 through +180**. |
| `notes` | string or null | Optional; missing is equivalent to null. Otherwise 1–4000 Unicode scalar values with the existing normalization rules. |
| `created_at` | string | Original creation time, UTC millisecond ISO 8601. |
| `modified_at` | string | Original modification time, UTC millisecond ISO 8601; must be at least `created_at`. |

All members except `notes` are required. Numbers must not be strings, booleans, null, NaN or infinity. Zero is a legal coordinate, never a replacement for bad input. Doubles use Dart JSON's round-trip representation without display rounding; restore converts JSON numbers to SQLite REAL/double. This preserves the application's binary floating-point values, not arbitrary-precision decimal arithmetic or surveyed accuracy.

Timestamps must have exactly three fractional digits and `Z`, parse to the same calendar representation without normalization, have four-digit years, and be strictly after the Unix epoch. Invalid dates such as February 30, offsets instead of `Z`, pre-epoch times and microsecond precision are rejected. Export truncates its own clock to milliseconds; stored waypoint timestamps already use milliseconds and are not changed. No relationship between export time and waypoint time is imposed because clocks can change; future-looking but otherwise valid timestamps are not proof of authenticity.

### Text rules

Valid Unicode (including supplementary-plane characters/emoji) is preserved. Unpaired UTF-16 surrogate escapes are rejected. Names must already match `normalizeWaypointName`: trimmed, runs of whitespace collapsed to one space, no unsupported C0/DEL control characters. Notes must already match existing storage normalization: LF line endings, horizontal whitespace runs collapsed, each line trimmed and outer whitespace removed; empty/whitespace-only notes must be null or absent. Notes may contain LF but not other unsupported controls. Noncanonical text is **rejected**, never silently rewritten during import. This ensures stable identity/content comparisons and matches normal app-created data.

## Parsing, serialization and versioning

- Strict UTF-8 decoding and complete JSON parsing occur before any database mutation. Export emits UTF-8 without a BOM; a BOM is not part of the documented canonical format.
- Duplicate JSON object member names (including equivalent escaped keys) and duplicate waypoint IDs are rejected rather than allowing last-value-wins interpretation.
- Wrong format, unsupported versions, missing/unknown fields and invalid record types are rejected. Version 1 does not guess a future format or silently discard fields. Database schema version remains **1**, with no rewrite/migration.
- Structural guards reject nesting deeper than 12, more than 10,002 JSON containers or more than 80,008 separators outside strings. These are generous shape bounds for the documented flat schema, applied before allocating the decoded JSON graph.
- Export uses the field order shown above, records sorted by ID in a consistent database read snapshot, compact JSON and one final LF. Given the same records and export time, bytes are deterministic. Import accepts other field/record order and ordinary JSON whitespace within the byte limit.
- Input byte buffers, decoded records and preview live only for the operation/screen. Parsing is performed in a worker isolate. Serialized data and native channel buffers still require memory; **16 MiB is a payload limit, not a claim of 16 MiB peak RAM**.

## Non-destructive merge policy

The UI previews **new**, **identical/skipped** and **conflicting/keep saved** counts and lists conflict names. Explicit confirmation is required after preview.

1. An absent ID is inserted with its original ID, name, coordinates, notes and timestamps. `name_key` is derived locally for existing search behavior; it is not an interchange field.
2. An existing ID with identical name, coordinates, notes, creation and modification time is skipped.
3. An existing ID with **any** differing content or timestamp is a conflict. **The saved record wins and remains unchanged**; the incoming record is skipped. There is no overwrite, automatic newer-wins decision, renaming, regenerated ID or destructive replacement mode.
4. Different IDs are intentionally separate waypoints, even when names/coordinates match. Reimporting an unchanged backup adds nothing. Restoring an older backup cannot revert an edited saved record.
5. Capacity is the combined saved count plus new IDs, capped at 10,000. If it would exceed that, the entire restore is refused, not partially applied.
6. Preview signature covers saved count and complete saved content for every ID in that backup. It is rechecked under `BEGIN IMMEDIATE`; relevant edits/count changes require a fresh preview/confirmation. Unrelated edits that do not change count or affected IDs do not invalidate it.
7. All inserts, the result-list read and commit use **one SQLite transaction**, prepared parameters and the existing serialized worker connection. Any failure rolls back the entire operation. No updates/deletes/drop/recreate statements are issued by restore. The controller publishes returned committed items without a fallible post-commit reload.

The local preview signature is a concurrency guard, **not** a signature/authentication field in the file. JSON v1 is not encrypted, authenticated or tamper-proof. A successful document-provider write acknowledgement does not independently certify provider durability; keep trusted copies and test restore carefully.

## Synthetic example

These are invented test coordinates at zero, not a device position:

```json
{
  "format": "offline-navigator-waypoints",
  "version": 1,
  "exported_at": "2026-01-02T03:04:05.678Z",
  "waypoints": [
    {
      "id": "00000000000000000000000000000001",
      "name": "Synthetic Café 地点 😀",
      "latitude": 0.0,
      "longitude": 0.0,
      "notes": "Test only\nNot a real saved location",
      "created_at": "2023-11-14T22:13:20.123Z",
      "modified_at": "2023-11-14T22:13:20.456Z"
    }
  ]
}
```

See [a007-validation.md](a007-validation.md) for implementation, SAF boundaries, test counts, APK and Android acceptance status.
