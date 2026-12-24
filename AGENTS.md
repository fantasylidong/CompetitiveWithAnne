Always reply in Chinese.

Validate changes with `python3 -B scripts/check_repo_policy.py --diff HEAD` and `python3 -B scripts/check_infected_wave_timing.py`, and compile `.sp` plugins with `scripts/spcomp-docker.sh <src.sp> <out.smx>`.

## Irreducible Domain Rules

- Keep `Update_log.md`, `Update_log.en.md`, `Update_log.ja.md`, and `Update_log.ko.md` semantically consistent whenever gameplay/plugins/configs change.
- Stripper parity (`cfg/stripper/zonemod` -> `cfg/stripper/zonemod_anne`): this repository is maintained standalone and no longer tracks an upstream fork; whenever applicable official-map changes are edited or ported into `cfg/stripper/zonemod`, mirror them into `cfg/stripper/zonemod_anne` (global filter freshness and custom-map geometry rules are checked by `check_stripper_anne.py`).
- Anne version boundary: ordinary feature fixes or ConVar tuning must NEVER trigger a monthly version rollover or archive; only roll versions forward when explicitly requested (live server deploys are separate).
- Async `anne_db` reconnect hygiene: guard reconnect callbacks with a generation counter, delete stale/old handles, never keep >1 connect in flight for the same config, and only disconnect/reconnect on connection-loss errors (not normal SQL errors).
- `l4d_stats` invariant: route new score bonuses through `Stats_ApplyClientScore` in `events_*.inc`; never overwrite `score_quarter` from `score_log` sums.
