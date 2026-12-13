# Meter readings (P1 evidence log)

Home Assistant appends the HomeWizard P1 meter's own cumulative registers —
the numbers a human would write down from the meter, relayed over the P1
telegram, not live power and not a computed estimate — to a CSV file every
day, plus once on every HA start. The file, not the recorder, is the
long-term record: the recorder purges after ~10 days by default, so it
cannot hold year-boundary evidence. The daily series brackets the boundary:
the 31 December and 1 January rows corroborate each other.

Everything lives in `modules/nixos/home-assistant.nix`:

- `shell_command.meter_snapshot` — renders the current register values into
  one CSV row and appends it to `/var/lib/hass/evidence/meter.csv` (the NixOS
  config dir; `/config/evidence/meter.csv` in a container install). The
  command creates the directory and header row on first run and never
  rewrites them. HA's systemd unit may write under the config dir
  (`ReadWritePaths`), so no allowlist is needed.
- A `homeassistant.packages` automation **Meter snapshot** — daily at
  00:05, plus on `homeassistant start` so a reboot around the year boundary
  cannot skip the row. A `wait_template` (10 min) holds the start case until
  the P1 entities report, instead of logging a row of `unknown`s; a
  duplicate row when both triggers fire close together is harmless.
  Declaring it under `packages` merges it with the UI-managed
  `automation ui` include instead of replacing it.
- A **P1 meter unavailable** automation — persistent notification if
  `sensor.p1_meter_energy_import` stays `unavailable` for an hour, so a
  silent HomeWizard dropout is visible. It uses
  `persistent_notification.create` because no mobile-app notify target name
  is known here; add one to that automation's actions if you want a phone
  push as well.

## Columns

```text
timestamp,import_t1_kwh,import_t2_kwh,import_total_kwh,export_t1_kwh,export_t2_kwh,export_total_kwh,gas_m3,gas_reading_timestamp
```

Entities read (Developer Tools → States, filter `p1`):

| Column | Entity |
| --- | --- |
| `import_t1_kwh` / `import_t2_kwh` | `sensor.p1_meter_energy_import_tariff_1` / `_tariff_2` |
| `import_total_kwh` | `sensor.p1_meter_energy_import` |
| `export_t1_kwh` / `export_t2_kwh` | `sensor.p1_meter_energy_export_tariff_1` / `_tariff_2` |
| `export_total_kwh` | `sensor.p1_meter_energy_export` |
| `gas_m3` | `sensor.gas_meter_gas` |
| `gas_reading_timestamp` | see below |

`timestamp` is the snapshot time with UTC offset (`%Y-%m-%dT%H:%M:%S%z`, local
time). The tariff columns and total columns cross-check each other
(t1 + t2 = total).

Gas only refreshes every few minutes, so the last column documents that the
register was fresh, not stuck. It prefers the gas entity's own `timestamp`
attribute when one is exposed. Current HA builds do **not** expose one on
`sensor.gas_meter_gas` (the python-homewizard-energy library parses a
timestamp per external device, but the HA external-sensor entity does not
surface it as a state attribute), so the column falls back to when HA last
reported the gas sensor (`last_reported`, UTC), and is empty while the gas
sensor is unavailable. If a future HA build exposes the attribute, the
column picks it up with no config change.

## Checking it

```sh
# on hl
cat /var/lib/hass/evidence/meter.csv
```

Or run it on demand: *Developer Tools → Actions → `shell_command.meter_snapshot`*,
then check the file gained a row. A `unavailable` value in a row means that
register was not reporting at snapshot time — the file records that honestly
rather than dropping the row.

Note the file is only on hl's disk: it is not in git and not covered by any
backup described in this repo. Copy it somewhere durable if the readings
themselves need to survive the server (e.g. alongside the provider's annual
statement).

## Alternative: read the meter directly

Bypassing HA entirely is also possible: enable *Local API* for the P1 meter
in the HomeWizard app, then `GET http://<p1-ip>/api/v1/data` returns
`total_power_import_t1_kwh`, `total_power_export_t1_kwh`, `total_gas_m3` and
`total_gas_m3_timestamp` (newer firmware wants a token from `/api/user` after
a button press, sent as a header). A cron job on any always-on box can append
those to the same CSV shape. The HA route above is preferred here because HA
is already polling the meter and the same failure alert covers both.
