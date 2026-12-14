# Regression tests for `ps2_archive_cleanser.sh`

This directory lives in the repository as `test-suite/`.

Black-box tests: the script is run for real, on small generated game archives, with the real `7z`, `rhash` and
`bchunk`. Small shims are used only where a real tool cannot be made to misbehave on demand (a failing or hanging
`7z`, a `nproc` that honours `OMP_NUM_THREADS`, a fake `/proc/meminfo`). Results are checked against independent
oracles (`rhash` for hashes, `7z l -slt` for archive structure, a re-implemented RAM formula), not against the
script's own output alone.

## Requirements

| Needed | Notes |
|---|---|
| Linux, Bash 4.4+, awk, sed, find, coreutils | GNU tools or compatible ones: the full suite also passes with BusyBox awk, `sed` and `grep` on Alpine (musl, with GNU coreutils: BusyBox `date` lacks `%:z`) and with uutils coreutils and mawk on Ubuntu |
| `7z` (7-Zip 23.01 to 26.06 tested), `rhash`, `bchunk` | the same tools the script needs |
| Python 3 + `pycdlib` | `pip install pycdlib` (builds the fake PS2 ISOs) |
| `shellcheck` | optional; the ShellCheck check is skipped without it |
| `unshare` + root (or user namespaces that allow it) | optional; used to fake `/proc/meminfo` in a private mount namespace. Without it the RAM-model and memory-guard tests are skipped |
| `/dev/shm` | optional; used by the ramdisk tests |

The work directory is created on a real disk: the first of `$TMPDIR`, `/var/tmp`, `~/.cache` that is not a tmpfs/ramfs (on
Fedora `/tmp` is a tmpfs, and a target on a tmpfs is - correctly - treated by the script as a ramdisk, which would change
the RAM requirements and summary text that the disk-mode tests check). Use `--workdir` to choose it explicitly. If no
disk-backed directory is available the disk-dependent tests are skipped, not failed.

Nothing outside the temporary directories is touched: the script is only ever run with `-d <temp dir>`, and the
fake `/proc/meminfo` exists only inside a private mount namespace.

## Usage

```bash
./run-tests.sh                                  # quick suite on ../ps2_archive_cleanser.sh (repository layout)
./run-tests.sh --full                            # + slow tests
./run-tests.sh --script /path/to/ps2_archive_cleanser.sh   # test another copy of the script
./run-tests.sh --sha3 <SHA3-512 from the release notes>   # also verifies the hash
./run-tests.sh ram guide                         # only some suites
./run-tests.sh --list                            # suite names
./run-tests.sh --keep                            # keep the work directory for debugging
./run-tests.sh --workdir /var/tmp/ps2ct          # choose a disk-backed work directory
./run-tests.sh --tz Asia/Kolkata                 # run in another time zone
```

## Reporting a failure

If a test fails on your system, run the suite through `collect-diagnostics.sh` and attach the result to an issue:

```bash
bash collect-diagnostics.sh --full        # or without --full for the quick suite; add --sha3 <hex> to verify the script
```

It creates `diag-<timestamp>.tar.gz` with `run.log` (every failure with its "expected ... got ..." detail) and
`environment.txt` (tool versions, file system types, memory, user id and paths). Look at `environment.txt` before you
share it if you do not want your user name and paths to be public.

Exit status is 0 when nothing failed. Skipped tests (missing optional tool, `--full` not given) and known issues
do not count as failures.

Result labels: `ok` passed, `FAIL` failed, `skip` not run (the reason is printed), `xfail` a documented known
issue that is still present, `XPASS` a known issue that no longer reproduces (move that test into a normal suite).

## Suites

| Suite | What it checks |
|---|---|
| `static` | `bash -n`, ShellCheck, optional SHA3-512, the 4 version strings agree, no `GB`, no "single-file" wording (the term is "single-volume"), no markdown link syntax in the script, `--help` <= 80 / guide <= 77 columns |
| `cli` | 19 option-contract rejections, `-d` rejections, pre-scan options, `--compression-threads` overflow/invalid values (both `--opt v` and `--opt=v`), `--env-ram-usage` validation. Each rejection must exit 1 and leave the directory untouched |
| `env` | empty `PATH` (no stderr, identical stdout), locale preamble vs an independent grep, CPU detection ignoring `OMP_NUM_THREADS`/`OMP_THREAD_LIMIT`, batched dependency check |
| `guide` | every cell of `--ram-usage-guide` (15 rows x 7 cells x 7 `--env-ram-usage` values) against an independent formula |
| `ram` | the "required usable RAM" the guard prints vs the formula, exact-KiB boundaries of the usable-RAM guard and the free-RAM floor, the `--env-ram-usage >= MemTotal` hard rejection |
| `step8` | manifest -> extras -> game pass order, block layout, `-ms=8g` only on the game pass, the same LZMA2 options on every pass (`-mx9 -md=512m -mfb=256 -mmc=256 -mqs=on`, `-snl` kept, no `-snh`) and in the Step 8 status line, `7z t`, game-only extraction is bit-identical, Step 9 reads the game's compression method (not block 0's), failure injection in every pass, SIGINT/SIGTERM in every pass |
| `progress` | the percentage parser on realistic 7-Zip output (names with `%` and leading-zero numbers), the Step 3 loop with simulated `7z x` output, real compression of names containing `%` |
| `memguard` | `check_memory_safety()` at exact boundaries (kills at <= 1% available, also at 0) and, in `--full`, live mid-pass kills |
| `prompts` | every yes/no prompt goes through `ask_yn()` and its default matches the prompt text, `ask_yn()` on its own (y/yes/n/no in any case, Enter, whitespace, repeated invalid answers, EOF), and real runs through a pty: invalid answers are rejected and re-asked at the launch, scan and guard prompts and the hash menu; closed stdin aborts cleanly |
| `summary` | the "Run Configuration Summary" printed before the batch starts: target, archive count and size, storage mode, compression line, required RAM, base timestamp, Redump, duplicate handling, output/input archive test and hash, in `-y` mode and in interactive mode, checked against independent formulas |
| `duplicates` | the `[o]verwrite / [s]kip / [E]xit` prompt (Enter = exit, invalid answers re-asked, EOF), skipped duplicates announced as "will be moved" and moved only after launch is confirmed, the all-duplicates confirmation (interactive and `-y`), `--skip-existing` / `--overwrite-existing`, a same-named file in `Skipped-PS2-Game-Archives/`, fail-fast on a non-directory there, and which archive counts as "first" for `-t first` after duplicates are skipped |
| `gamesdir` | `PS2-Games/` is created only after launch is confirmed; a directory this run created is removed again if it is still empty after a failure or SIGINT/SIGTERM, a pre-existing one never is; fail-fast when the path is a regular file; read-only target directory rejected up front |
| `validate_only` | `--validate-only`: changes nothing (ctime/mtime of the whole tree plus temp directories) in every scenario, exits like a real run with the same first error line (Redump mismatch, pre-2014 archive, guards, path-is-a-file, staging collision), prints the Mode line and the multi-line closing report ("Passed" / "Not checked" / "No files were modified") for each Redump/input-test combination, and its own report for the all-duplicates case (singular and plural, with Redump on, with the input test), accepts the other `-y` flags, `--help` text |
| `discovery` | the numbered archive lists (found / already exist / remaining): name and size on separate lines, number width following the archive count, exact MiB/GiB for 0 B, 1 MiB and 1.5 GiB, natural sort order, names with `%`, a leading `-` and non-ASCII characters; one rounding rule (the list and the totals round exactly half-way sizes the same way); a 1300-archive list whose sizes are read in several batches; the notice for ignored files (`.zip`, `.rar`, `.wim`, tar/compressed files, split volumes, singular and plural, both letter cases, a symlink, nothing counted for directories or non-archives) with the README pointer; "No .7z archives found" with the conversion pointer; a real run never touches the ignored files; the `--help` / `--version` wording and URLs |
| `input_test` | `--input-archives-test` and the interactive prompt: every archive is tested and every failure listed, nothing modified, only the remaining archives are tested (skipped duplicates are not, overwritten ones are), `-mmemuse` per `7z t`, SIGINT/SIGTERM mid-test, the 99% memory guard before and during a test, prompt order (hash menu, output test, input test, launch), wording, defaults and re-asking |
| `diagnostics` | v2.5.1-v2.5.3 features: encrypted archives: header-encrypted ones fail fast on a pty instead of hanging on a password prompt, data-encrypted ones (and archives with a single encrypted extra file) are rejected in Stage 1 before any input test or extraction, real 7-Zip error reasons and their fallbacks, live `Progress:` during `7z t`, every `7z l/t/x` call on an input `.7z` carries `-p`, the private `0700` temp directory for 7-Zip progress logs (removed on success, failure, SIGINT and SIGTERM, never in the staging area), an unusable `TMPDIR` (missing, regular file, dangling symlink, read-only, trailing slash) rejected before anything is touched, a failing `mktemp` (detected before the launch in `-y`, interactive and input-test runs; a declined launch leaves `TMPDIR` untouched), `-t7z` on every call on a `.7z` (real gzip/bzip2/xz/zip/tar files renamed to `.7z` are rejected in Stage 1), and the `Verification.txt` layout |
| `regression` | interactive run through a pty (prompt order), hashes vs `rhash`, hash menu, Redump match/mismatch, timestamps, duplicate handling, ramdisk modes, staging collision, symlink/relative/`CDPATH` paths, page-cache eviction |
| `caps` | size and count caps at the exact byte (BIN, extras, file counts; ISO in `--full`) |
| `known_issues` | documented weaknesses, reported as `xfail` until fixed (currently none) |

`--full` adds: 120 MiB games (3-pass progress, real game-pass signals, Step 3 signals, names with `%`), all thread
counts in the RAM model, the 8 GiB ISO cap, a 420 MiB game for the `LZMA2:29` check, live memory-guard kills,
and the write-amplification measurement that motivates the Step 8 order.

## How the tests are built

* `lib/lib.sh` - helpers (`ok`, `bad`, `eq`, `check`, `out_has`, `run_cleanser`, `newdir`, `snapall`, `with_meminfo`, ...).
* `fixtures/` - builds the fake games: ISO, BIN/CUE, game with `.jxl`/`.pdf` extras, two 2004-dated games, and
  (with `--full`) a 120 MiB game. Fixtures are regenerated on every run into a temp directory.
* `shims/` - `7z-log` (logs every call), `7z-fail` (fail or hang the n-th `7z a`), `7z-tfail` (fail `7z t`),
  `7z-slowx` (print fake extraction progress), `nproc-gnu` (GNU `nproc` semantics on a pretend machine).
* `tools/` - `sigrun.py` (send SIGINT/SIGTERM at a chosen moment and check the cleanup), `memkill.py` (live
  memory-guard test), `pty_drive.py` (answer interactive prompts by pattern), `wamp.py` (write amplification).
* `collect-diagnostics.sh` - runs the suite and saves everything needed to diagnose a failure (see above).
* `tests/NN_name.sh` - one file per suite; each is a plain Bash script that sources `lib/lib.sh`.

To add a check, append to the suite it belongs to, using `eq <description> <expected> <actual>`,
`check <description> <command...>`, or `out_has` / `out_lacks` on the last `run_cleanser` output. Expected values
that are tied to wording of a message (`Detected CPU thread count`, `less than the required`, ...) will need
updating if the script's messages change.

## Limits

* Time zones: 7-Zip prints archived timestamps in the local time zone, so the tests read them with `TZ=UTC`; everything
  else is checked in UTC or with explicit offsets. The quick suites were run under UTC, UTC+14 and UTC-3:30. Use
  `--tz ZONE` to run the whole suite in another zone.

* Fixtures are small. The real `-md=512m` dictionary, multi-GiB archives, real RAM tiers and bit-identical output
  across `--compression-threads 4..32` are not exercised; run those on real hardware.
* Non-writable directories and WSL2 behaviour are not covered (the tests usually run as a normal user or root on a
  native Linux filesystem).
* A runner started in the background has SIGINT ignored, and a shell script cannot trap a signal that was ignored on
  entry. `tools/sigrun.py` resets the dispositions in the child, so the signal tests also work under `nohup`/CI.
* Timing: the quick suite takes about 5-6 minutes on a single-core, 4 GB VM (less on a real machine); `--full` adds
  roughly 8-10 minutes and needs a few GiB of free temp space (the 8 GiB ISO cases use sparse files and are stopped
  as soon as Stage 1 has decided).

## Verified environments

Before the `v2.5.9` release the full suite (1007 checks) passed, with no failures and nothing skipped, in Fedora 44,
Debian 13 (Bash 5.2, mawk, 7-Zip 25.01), Ubuntu 26.04 (mawk, uutils coreutils), openSUSE Tumbleweed, Alpine Linux 3.24
(musl libc, BusyBox `awk`/`sed`/`grep`, GNU coreutils installed) and Arch Linux containers, with 7-Zip 25.01 to 26.06
(7-Zip 23.01 for the quick suite). The suites detect regressions: against older releases of the script the checks fail
exactly where the behavior or the wording changed.

## Maintaining

The suite follows the latest release. When a feature or a message changes on purpose, update the matching test, and
run the suite before tagging a release (with `--sha3` set to the hash you publish). Tests must never be the reason code
is written a certain way; if a test depends on incidental code shape, fix the test.

## License

Same as the script: GNU General Public License, version 2 or later (see the `LICENSE` file in the repository root).
