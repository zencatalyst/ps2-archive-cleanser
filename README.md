<div align="center">

<img src="assets/logo.png" alt="PS2 Archive Cleanser Logo" width="280">

# 💿 PS2 Archive Cleanser ☄️

**Extract, verify, clean and recompress your PlayStation 2 game archives, in one command.**

Turns a folder of `.7z` PS2 dumps into a highly compressed, consistent, verified, fast-to-extract library.

[![Release](https://img.shields.io/github/v/release/zencatalyst/ps2-archive-cleanser?color=blue)](https://github.com/zencatalyst/ps2-archive-cleanser/releases/latest)
[![License: GPL v2+](https://img.shields.io/badge/license-GPL--2.0--or--later-blue.svg)](#-license)
![Shell](https://img.shields.io/badge/shell-bash-4EAA25?logo=gnubash&logoColor=white)
![Platform](https://img.shields.io/badge/platform-Linux-informational?logo=linux&logoColor=white)
![ShellCheck](https://img.shields.io/badge/ShellCheck-clean-brightgreen)

[Features](#-features) · [Quick start](#-quick-start) · [Converting to .7z](#-converting-other-formats-or-folders-to-7z) · [How it works](#%EF%B8%8F-how-it-works) · [Options](#%EF%B8%8F-options) · [Completion](#%EF%B8%8F-bash-completion) · [Safety](#%EF%B8%8F-safety-and-what-gets-changed) · [Testing](#-testing) · [FAQ](#-troubleshooting)

</div>

---

## ✨ Features

- **Aggressive, extraction-friendly recompression.** LZMA2 (`-mmf=bt4`) with 4 compression threads by default (configurable from `4` to `32` in even steps via `--compression-threads`), a 512 MiB dictionary (512 MiB parallel chunks), `-mfb=256`, and `-mmc=256`. All valid even thread counts (`4`–`32`) produce bit-identical archives. Every archive is built with 2 or 3 independent internal blocks (`Verification.txt`, optional `.jxl`/`.pdf` extras, and the core disc image block), so `7zip`, PeaZip, and similar tools can decompress in parallel (up to 9 threads on DVD-5 and 16 on DVD-9) with a large speed-up over single-threaded LZMA archives, and extract manifests or extras without reading the game block.
- **Strict input validation.** Accepts only single-volume, unencrypted `.7z` archives. Enforces a flat root directory, no internal symlinks, no `.7z`/`.7Z` extension-case collisions, matching base file names (including multi-track `Name (Track n).bin` layouts), valid CUE `FILE` references (with UTF-8 BOM support), exact sector alignment (2048-byte ISO or 2352-byte raw BIN), non-empty disc and extra files, and PS2 size/count caps (up to 200 input files, max 99 BIN tracks, max 99 combined `.jxl`/`.pdf` extras, 8,152 MiB ISO, 808 MiB combined BIN tracks, 39.50 MiB extras, and 8,192 MiB total uncompressed size).
- **Real PS2 disc checks.** Inspects the disc filesystem for a root `SYSTEM.CNF`, a `BOOT2 = cdrom0:` entry, and the target boot executable inside the image.
- **Two-stage [Redump](https://redump.info/) verification.** Drop a Redump PS2 `.dat` file next to your archives and the script checks name, size, and CRC32 *before* extraction, then name, size, and SHA-1 on the extracted discs.
- **Embedded manifest & Creator's Note.** Generates a `Verification.txt` (capped at 512 KiB) containing a 100-column Creator's Note box (optional custom note or `-`), the BOOT2 executable, Redump verification status, and CRC32, SHA-1, SHA-512, and SHA3-512 checksums for every surviving file.
- **Consistent timestamps.** Disc files keep their original ISO-9660 mastering date in UTC, and outer archives and auxiliary files are stamped in a neat, predictable sequence.
- **Dry-run validation and input testing.** `--validate-only` runs full setup and Stage 1 validation without modifying any files, and `--input-archives-test` runs a read-only `7z t` across all remaining input archives before launch.
- **Safe by design.** Every new archive is CRC-compared against the original and, by default, tested with `7z t` before replacing anything. Output folder creation and duplicate moves are deferred until launch is confirmed, `7zip` progress logs stay isolated in a private temp directory, and Ctrl-C cleans up after itself.
- **Interactive or unattended (with Bash completion).** Walk through guided prompts with a pre-launch Run Configuration Summary, run a whole library with `-y` from a script or cron job, and use `completions/ps2_archive_cleanser.sh` for tab completion.
- **Flexible targeting and ramdisk staging.** Point to any folder with `-d` / `--target-dir`, stage extractions in memory with `--ramdisk-dir`, or run directly on a ramdisk-backed target directory with automatic RAM budgeting (`--ram-usage-guide`, `--env-ram-usage`).

## 🚀 Quick start

> [!CAUTION]
> **`v1.0.0` is deprecated** due to critical bugs and should not be used. Upgrade to `v2.7.2-2026-12-25` or later.

```bash
# 1. Get the script
git clone https://github.com/zencatalyst/ps2-archive-cleanser.git
chmod +x ps2-archive-cleanser/ps2_archive_cleanser.sh

# 2a. Interactive mode (pointing at your .7z folder, or omit -d to use the current directory)
./ps2-archive-cleanser/ps2_archive_cleanser.sh -d ~/ps2-archives

# 2b. Dry-run validation without modifying any files
./ps2-archive-cleanser/ps2_archive_cleanser.sh -y -t first --validate-only -d ~/ps2-archives

# 2c. Unattended run: keep the first archive's timestamp as the base
./ps2-archive-cleanser/ps2_archive_cleanser.sh -y -t first -d ~/ps2-archives
```

> [!WARNING]
> The script **replaces your input archives** with the cleaned versions (moved into `PS2-Games/`) and **deletes any `.txt` files inside them**. Run `--validate-only` first or test on a **copy** of your library until you are comfortable with the results. See [Safety](#%EF%B8%8F-safety-and-what-gets-changed).

If `-d` / `--target-dir` is omitted, the script operates on the **current working directory**.

## 📋 Requirements

### Software

| Requirement | Notes |
| :--- | :--- |
| **Linux + GNU or `uutils` `coreutils`** | Uses `/proc/meminfo` and standard Linux utilities (`date`, `stat`, `sort`, `find`, `xargs`, `df`, `touch`, `mktemp`, `dd`, `grep`, `tr`, `tail`, `cut`, `mv`, `rm`, `rmdir`, `mkdir`, `basename`, `sync`, `sleep`). Requires **GNU `coreutils` or `uutils` `coreutils`**—BusyBox `sort` (rejects `-k2,2V`) and BusyBox `date` (lacks `%:z` and ISO 8601 offset parsing) are **not** supported, so minimal BusyBox systems such as Alpine need the `coreutils` package installed. BusyBox `awk` and `grep` on `musl` are supported (`sed` is not used by the script). |
| **Bash 5.2 or newer** *(hard minimum)* | Enforced at startup (`Bash <ver> detected; Bash 5.2 or newer is required.`). Distributions shipping Bash 5.1 (such as Ubuntu 22.04 and RHEL 9) are refused. Tested with Bash `5.2` and `5.3`. |
| **[7zip](https://www.7-zip.org/) (`7z`) 23.01 or newer** *(hard minimum)* | Enforced at startup (`7z version <M.m> detected; 7zip 23.01 or newer is required.`), rejecting legacy `p7zip`. Full suite verified with `7zip` `25.01`–`26.06` (`23.01` also verified in quick-mode runs). |
| **[RHash](https://github.com/rhash/RHash) (`rhash`)** | Computes CRC32, SHA-1, SHA-512, and SHA3-512 checksums. |
| **[bchunk](http://he.fi/bchunk/) (`bchunk`)** | Used to inspect BIN/CUE CD images. |
| **`awk`** | `gawk`, `mawk`, and BusyBox `awk` are all verified. |

Install these dependencies from your distribution's package repositories so they are available on your `PATH`. At startup—before touching the target directory—the script checks for all **24 required external commands** (`7z`, `bchunk`, `rhash`, `awk`, `date`, `stat`, `sort`, `find`, `xargs`, `df`, `touch`, `mktemp`, `dd`, `grep`, `tr`, `tail`, `cut`, `mv`, `rm`, `rmdir`, `mkdir`, `basename`, `sync`, `sleep`) along with the Bash `5.2+` and `7zip` `23.01+` version floors, listing every missing command and version error together in one message.

### Hardware

At the default **4 compression threads** (`-md=512m`), `7zip` uses up to **~11.51 GiB** of RAM during compression (scaling up to **~89.60 GiB** at 32 threads), and the same budget is passed to `7z x` and `7z t` via `-mmemuse`. Using `--ramdisk-dir` requires up to an additional **~8.00 GiB** of RAM to stage extracted DVD-9 files, while a ramdisk-backed target directory (`tmpfs`/`ramfs`) can use up to **~35.51 GiB** of workload RAM at 4 threads (input + extracted + new archive in memory simultaneously).

Run `./ps2_archive_cleanser.sh --ram-usage-guide` (optionally with `--env-ram-usage <VAL>`) to display the exact per-thread RAM table for all even thread counts from `4` to `32`.

#### Default 4 compression threads

| Tier | RAM | CPU | Storage (min. 24 GiB free) |
| :--- | :--- | :--- | :--- |
| **Minimum** (tolerable) | 16 GiB + 4 GiB swap | 2 cores (min. 4 threads) | 2.5" HDD |
| **Budget** (moderate) | 16 GiB + 8 GiB swap | 4 cores (min. 8 threads) | 3.5" HDD |
| **Medium** (good) | 24 GiB + 8 GiB swap *(required for `--ramdisk-dir`)* | 6 cores (min. 12 threads) | 2.5" SSD |
| **High-end** (high) | 40 GiB + 8 GiB swap *(required for ramdisk-based `--target-dir`)* | 8 cores (min. 16 threads) | NVMe SSD |

#### 32 compression threads with a ramdisk-based target

| Tier | RAM | CPU | Storage (min. 24 GiB free) |
| :--- | :--- | :--- | :--- |
| **Ultimate** (maximum) | 128+ GiB | 24 cores (min. 48 threads) | NVMe SSD |

## 📁 What goes in, what comes out

### Input

Place your **single-volume, unencrypted `.7z` archives** in the target directory. Each archive must have a **flat** root (no subfolders) and its disc files must be named after the archive:

```text
Game (USA).7z
├── Game (USA).iso              # DVD game: one ISO (<= 8,152 MiB)
├── Game (USA).txt              # optional, will be removed
└── Cover.jxl / Manual.pdf      # optional extras, kept (<= 99 files, <= 39.50 MiB combined)

Game (Europe).7z
├── Game (Europe).bin           # CD game: single-track BIN + CUE (<= 808 MiB)
└── Game (Europe).cue

Game (Japan).7z
├── Game (Japan) (Track 1).bin  # multi-track CD: Redump-style track names
├── Game (Japan) (Track 2).bin
└── Game (Japan).cue
```

**Input rules and caps:**

- **Container:** Single-volume, unencrypted `.7z` only (any internal codec supported by FOSS `7zip` works—LZMA, LZMA2, Copy, PPMd, BZip2, Deflate, etc.). Non-`.7z` files renamed to `.7z`, encrypted `.7z` archives (header-encrypted or data-encrypted, even a single encrypted extra file), archives with empty or dot-segment base names (`.7z`, `..7z`, `...7z`), archives containing internal symbolic links, and input names differing only in `.7z`/`.7Z` case are rejected in Stage 1. Archive/file names with wildcard characters (`?`, `*`), BIN/CUE names starting with `-`, read-only (`0444`) input `.7z` files, and `.cue` sheets with a UTF-8 BOM are all handled safely.
- **Ignored files:** Symlinked `.7z` files are skipped for safety with a notice. Other archive formats (`.zip`, `.rar`, `.wim`, `.tar`, `.gz`/`.tgz`, `.bz2`/`.tbz`/`.tbz2`, `.xz`/`.txz`, `.zst`/`.tzst`, `.lz`, `.lz4`, `.lzma`, `.lzh`/`.lha`, `.cab`, `.arj`, `.ace`) and split volumes (`.7z.001+`, `.zip.001+`, `.rar.001+`, `.z01+`, `.r00+`) in the target directory are ignored with a notice and never modified.
- **Allowed extensions inside `.7z`:** `.iso`, `.bin`, `.cue`, `.txt`, `.jxl`, `.pdf`. Any other file type (such as `.nfo` or `.jpg`) is rejected. The optional `.txt`, `.jxl`, and `.pdf` files can have any filename at the root.
- **File count & size limits:** Maximum **200** input files per archive, max **99** BIN tracks (Red Book CD-ROM ceiling), max **99** combined `.jxl`/`.pdf` extras (ensuring at most 199 non-`.txt` files and leaving room for `Verification.txt`), **8,152 MiB** ISO, **808 MiB** combined BIN tracks, **39.50 MiB** (40,448 KiB) extras, and **8,192 MiB** (8.00 GiB) total uncompressed contents. Zero-byte disc images and zero-byte `.jxl`/`.pdf` extras are rejected.
- **Fail-fast validation:** Any non-compliant archive stops the run in Stage 1 *before* any file is moved or modified, naming the offending archive and reason.

### Output

```text
your-archives/
├── PS2-Games/                          ← cleaned, verified archives end up here
│   ├── Game (USA).7z
│   └── Game (Europe).7z
└── Skipped-PS2-Game-Archives/          ← duplicates you chose to skip
```

During a run, two temporary folders, `temporary-extracted-archives/` (inside `--ramdisk-dir` when enabled) and `temporary-processed-archives/`, hold work in progress and are removed when the run ends. `7zip` progress logs are stored separately in a private `0700` directory under `${TMPDIR:-/tmp}` and cleaned up automatically.

Each finished archive contains `Verification.txt`, your `.jxl`/`.pdf` extras (if any), and the disc files.

## 🔄 Converting other formats or folders to `.7z`

Because `ps2_archive_cleanser.sh` only processes **single-volume, unencrypted `.7z`** archives (and distribution `7zip` builds generally lack RAR support), convert `.zip`, `.rar`, `.wim`, `.tar.*`, split archives (`.7z.001+`, `.zip.001+`, `.rar.001+`, `.z01+`, `.r00+`), or loose game folders into uncompressed `.7z` archives first using [PeaZip](https://peazip.github.io/) (available for **Windows, Linux, and macOS**).

### PeaZip Store-mode conversion steps

#### Converting existing archives (`.zip`, `.rar`, `.wim`, split volumes, etc.)

1. Open the folder containing your archives in PeaZip and select the archive(s) you want to convert. *(For split archives, select the first volume such as `.7z.001`, `.part1.rar`, or `.zip.001`.)*
2. Click the **Convert** button (PeaZip extracts each archive and re-packs it).
3. Set **Type** to **`7Z`** and **Level** to **`Store`** (fast copy with no wasted recompression time before the cleanser runs).
4. **Keep "Add each object to a separate archive" checked** (this is the default when **Convert** is clicked from the file browser). If unchecked, PeaZip merges all selected archives into a single `.7z` file.
5. Click **OK** to produce single-volume `.7z` archives.

#### Converting a loose game folder

Do **not** click **Convert** on the folder itself—that places the folder inside the root of the `.7z` archive, which fails the script's flat-root check. Instead:

1. Open the game folder inside PeaZip and select all files inside it (`Ctrl+A`).
2. Click the **Convert** button.
3. **Uncheck "Add each object to a separate archive"** (so the disc image, `.cue`, and any extras go into one archive).
4. Set **Type** to **`7Z`** and **Level** to **`Store`**, confirm the output archive name matches the game's base filename (for example `Game (USA).7z`), and click **OK**.

> [!NOTE]
> **Things to keep in mind when using Store-mode conversion:**
> - **Validation rules still apply:** Every converted `.7z` must be a single-volume, unencrypted archive with all files directly at the archive root (no top-level subfolder), base filenames matching the archive name, and allowed extensions only. Encrypted archives must be decrypted first (Stage 1 rejects encrypted archives).
> - **Free disk space:** Store-mode `.7z` archives are uncompressed, so you will need free space up to the **full uncompressed size** of the games you convert.
> - **Report side effects:** Because `ps2_archive_cleanser.sh` reads the Store `.7z` as its input, the before/after savings summary compares against the Store archive rather than the original `.zip`/`.rar`, and the Step 3 extracted-files listing shows `Method: Copy` for each file.

## ⚙️ How it works

```mermaid
flowchart TD
    A["📦 Input .7z archives<br/>(target directory)"] --> B["🔍 Stage 1 Validation<br/>encryption · layout · names · caps · Redump pre-flight"]
    B --> C["⚙️ Setup & Optional Input Test<br/>duplicates · timestamps · hash · note · optional 7z t · Summary"]
    C --> D["1–2 · Read original CRCs & methods"]
    D --> E["3 · Extract & hash<br/>(disk or ramdisk)"]
    E --> F["4–5 · Clean .txt · verify PS2 disc<br/>SYSTEM.CNF · BOOT2 · mastering date"]
    F --> G["6–7 · Redump SHA-1 · Verification.txt<br/>+ timestamp alignment"]
    G --> H["8 · 2- to 3-pass LZMA2 recompression<br/>manifest → extras → game (512 MiB, -mmf=bt4, -mmc=256)"]
    H --> I["9 · Verify<br/>CRC comparison + LZMA2:29 check + optional 7z t"]
    I --> J["10 · Stamp & move<br/>→ PS2-Games/"]
```

| Step | What happens |
| :---: | :--- |
| **Setup** | Checks all 24 required commands and Bash/7zip version floors, runs system CPU/RAM/storage guards, lists `.7z` archives (with numbered multi-line alignment and notices for ignored symlinks or non-`.7z`/split files), runs Stage 1 validation (encryption, flat root, names, caps, Redump CRC32 pre-flight), resolves duplicates, confirms options (including optional Creator's Note), optionally runs read-only `7z t` on remaining input archives, and prints the **Run Configuration Summary** (with a Creator's Note preview box when set). With `--validate-only`, exits cleanly here without modifying any files. |
| **1–2** | Reads original compression methods and CRC32s of every non-`.txt` file in the archive. |
| **3** | Extracts the archive inside its staging folder (with `-spd` wildcards disabled, `-mmemuse` memory cap, live progress, and 99% memory guard) and computes hashes once for all surviving files (ordered disc → `.cue` → `.jxl` → `.pdf`), displaying the chosen hash (`SHA-1` by default). |
| **4** | Removes redundant `.txt` files. |
| **5** | Verifies the PS2 disc structure (2048-byte ISO / 2352-byte BIN sectors, CUE references, root `SYSTEM.CNF`, `BOOT2 = cdrom0:`, and target executable) and reads the internal ISO-9660 mastering date. |
| **6** | With a Redump DAT: verifies filename, size, and SHA-1 of the extracted disc images. Writes `Verification.txt` (including the 100-column Creator's Note box, listing disc → `.cue` → `.jxl` → `.pdf`; capped at 512 KiB). |
| **7** | Stamps `Verification.txt`, `.jxl`, and `.pdf` files by category (`+1 s` per category). |
| **8** | Recompresses in 2 to 3 independent passes (`Verification.txt` → optional `.jxl`/`.pdf` extras → core disc files with `-ms=8g`) using `-t7z -m0=LZMA2 -mmf=bt4 -mmt=<N> -mx9 -md=512m -mfb=256 -mmc=256 -mqs=on -spd -sccUTF-8 -bb0 -bse0 -bsp1 -snl -mtm=on -mtc=off -mta=off`. Ordering tiny blocks first avoids re-copying multi-GiB game blocks during appends; failed passes report `7zip`'s error reason. |
| **9** | Compares every CRC32 against the original, checks that the disc image used `LZMA2:29` (prints an alert if a different method was used, which is normal for games 384 MiB or smaller), and (by default) runs `7z t` with live progress on the new archive. |
| **10** | Stamps the archive, replaces the original, cleans up staging, moves the result to `PS2-Games/`, evicts it from the Linux page cache, and prints a before/after size comparison. |

At the end you get an Execution Summary with the total time spent, archives processed, and total library size before and after.

### `Verification.txt` & Creator's Note

Every archive contains a generated `Verification.txt` header with a 100-column **Creator's Note** box directly above the Redump verification line.

- **Formatting rules:** Up to **15 lines**, each at most **90 printable ASCII characters** (`0x20`–`0x7E`) after trimming trailing spaces/tabs and expanding remaining tabs (`\t`) to 4 spaces. Leading and trailing blank lines are trimmed automatically. In interactive mode, enter lines one by one (press Enter for a blank line, or type `DONE` on its own line to finish early).
- **Default box** (when no Creator's Note is provided):

```text
****************************************************************************************************
| Creator's Note: -                                                                                |
****************************************************************************************************
```

- **Custom box** (shown as a preview under the Run Configuration Summary before launch):

```text
****************************************************************************************************
| Creator's Note:                                                                                  |
|                                                                                                  |
|    Dumped from original retail disc and verified against Redump.                                 |
|                                                                                                  |
|        Archivist: zencatalyst                                                                    |
|                                                                                                  |
****************************************************************************************************
```

### Timestamps

- **Disc files** (`.iso`, `.bin`) are stamped in UTC with their original ISO-9660 mastering timestamp (falling back cleanly to `2013-12-31 00:00:00 UTC` if unreadable or malformed); `.cue` sheets are stamped 1 second later.
- **Archives and auxiliary files** (`Verification.txt`, `.jxl`, `.pdf`) are regularized in sequence: **+1 minute per archive, +1 second per category** (`Verification.txt` at `+1 s`, all `.jxl` files together `+1 s` later if present, all `.pdf` files together `+1 s` after `.jxl` or `Verification.txt` if present, and the outer archive `+1 s` after the latest category — at most `+4 s` total, so archives never overlap the next archive's `+1 minute` stride). The base is either the **first remaining archive's modification time** or an **ISO 8601 timestamp you choose** (`YYYY-MM-DDTHH:mm:ssZ` or `YYYY-MM-DDTHH:mm:ss±hh:mm`, minimum `2014-01-01T00:00:00Z`). The chosen timezone offset is recorded in `Verification.txt`. If a disc's mastering date is newer than or equal to the scheduled archive base time, that archive's base time automatically advances so the archive is never older than the game inside it.

### Redump verification

1. Download the PlayStation 2 datfile from [redump.info](https://redump.info/).
2. Put the `.dat` file in the target directory next to your archives (if multiple valid PS2 `.dat` files exist, the script selects the newest by its XML `<version>` header, using natural filename order as a tie-breaker, and prints a notice).
3. Run the script. It detects the file automatically (interactive mode asks you to confirm; `-y` enables it by default).

Archives that are missing from the DAT, or whose files don't match it, stop the run immediately and are reported by name.

## 🎛️ Options

Run `./ps2_archive_cleanser.sh --help` for the full text. All options below **except** `-h`, `-v`, `--ram-usage-guide`, `-d` / `--target-dir`, `--ramdisk-dir`, `--compression-threads`, and `--env-ram-usage` require `-y` / `--yes` so unattended runs stay explicit.

| Option | Description | Default with `-y` |
| :--- | :--- | :--- |
| `-h`, `--help` | Show help (including README link) and exit. | |
| `-v`, `--version` | Show version, repository URL, and license information and exit. | |
| `--ram-usage-guide` | Display the per-thread RAM usage & requirements table (`4`–`32` threads, in GiB) and exit. May be combined with `--env-ram-usage <VAL>`. | |
| `-y`, `--yes` | Non-interactive mode: answers *yes* to workflow confirmation prompts (scanning, validation, creating `PS2-Games/`, launching). **Requires `-t`.** | |
| `-t`, `--timestamp <ISO8601\|first>` | Base archive timestamp: a custom ISO 8601 value (`YYYY-MM-DDTHH:mm:ssZ` or `YYYY-MM-DDTHH:mm:ss±hh:mm`, min `2014-01-01T00:00:00Z`), or `first` to keep the first remaining archive's modification time. Also accepts `--timestamp=<value>`. | *required* |
| `--redump-verification`<br>`--no-redump-verification` | Enable or disable Redump `.dat` verification. Aborts if enabled and no valid `.dat` is found. | enabled |
| `--skip-existing`<br>`--overwrite-existing` | Skip archives that already exist in `PS2-Games/` (moving them to `Skipped-PS2-Game-Archives/`), or reprocess and overwrite them. | skip |
| `--output-archives-test`<br>`--no-output-archives-test` | Enable or disable the `7z t` test on newly created (output) archives in Step 9. | enabled |
| `--input-archives-test`<br>`--no-input-archives-test` | Enable or disable a read-only `7z t` test on all remaining input archives during setup before launch. Tests every remaining archive and lists all failures before exiting. | disabled |
| `--validate-only` | Run setup and Stage 1 validation, print the Run Configuration Summary and multi-line `Passed` / `Not checked` report, and exit without modifying any files. Combine with `--input-archives-test` to also test input archive integrity. | off |
| `--display-hash <SHA-1\|SHA-512\|SHA3-512>` | Hash algorithm shown for extracted files in Step 3. Also accepts `--display-hash=<value>`, or `1`/`2`/`3`. | `SHA-1` |
| `--creator-note <TEXT>` | Add a line to the Creator's Note box in `Verification.txt` (repeatable up to 15 times; max 90 printable ASCII characters per line after tab expansion to 4 spaces; pass `''` for a blank line; leading/trailing blank lines trimmed). Space-separated form rejects known script flags (use `--creator-note=<TEXT>` to pass a flag name literally). Mutually exclusive with `--creator-note-file`. | none |
| `--creator-note-file <FILE>` | Read the Creator's Note for `Verification.txt` from a plain-text file (max 15 lines, max 90 printable ASCII characters per line after tab expansion, max 4 KiB). Also accepts `--creator-note-file=<FILE>`. Mutually exclusive with `--creator-note`. | none |
| `-d`, `--target-dir <DIR>` | Directory containing your `.7z` game archives (defaults to the current working directory). Works in interactive **and** `-y` mode. | current directory |
| `--ramdisk-dir <DIR>` | Extract into `<DIR>/temporary-extracted-archives` on a `tmpfs`/`ramfs` mount. Works in interactive **and** `-y` mode. | off |
| `--compression-threads <N>` | LZMA2 compression thread count (`-mmt`): even integer from `4` to `32`. Works in interactive **and** `-y` mode. All valid values produce bit-identical archives; also scales `-mmemuse`. | `4` |
| `--env-ram-usage <VAL>` | Override assumed OS/environment RAM usage (`128m` to `1024g`, e.g. `512m`, `1g`, `8g`). Works in interactive, `-y`, and `--ram-usage-guide` modes. Rejected during execution if ≥ detected `MemTotal`. | `3g` |
| `--force-with-risks` | Let `-y` proceed despite CPU threads `< 4`, usable RAM (`MemTotal`) below the required threshold, target free space `< 24.00 GiB`, or ramdisk-based staging directory free space `< 8.50 GiB`. | off |

### Examples

```bash
# Dry-run validation + read-only integrity test on input archives (no files modified)
./ps2_archive_cleanser.sh -y -t first --validate-only --input-archives-test -d ~/ps2-archives

# Unattended run, base timestamp = first archive's modification time
./ps2_archive_cleanser.sh -y -t first -d ~/ps2-archives

# Unattended run, custom base timestamp (with timezone), SHA-512 shown in Step 3
./ps2_archive_cleanser.sh -y -t 2020-03-04T00:00:00+09:00 --display-hash SHA-512 -d ~/ps2-archives

# Embed a multi-line Creator's Note (or pass --creator-note-file note.txt)
./ps2_archive_cleanser.sh -y -t first -d ~/ps2-archives \
  --creator-note "Dumped from original retail disc." \
  --creator-note "" \
  --creator-note "    Archivist: zencatalyst"

# Reprocess archives that already exist in PS2-Games/, skip Step 9 7z t test
./ps2_archive_cleanser.sh -y -t first --overwrite-existing --no-output-archives-test -d ~/ps2-archives

# Stage extractions in RAM with 8 compression threads (needs sufficient RAM + tmpfs mount)
./ps2_archive_cleanser.sh -y -t first --ramdisk-dir /dev/shm --compression-threads 8 -d ~/ps2-archives

# Check per-thread RAM requirements for a minimal server with 1 GiB OS RAM overhead
./ps2_archive_cleanser.sh --ram-usage-guide --env-ram-usage 1g
```

### Interactive mode

Without `-y`, the script walks you through a guided sequence of prompts (re-prompting on invalid answers). Pressing **Enter** accepts the default shown in brackets, and the more impactful confirmations default to **No** or **Exit**.

| # | Prompt | Default |
| :-: | :--- | :-: |
| 1 | Scan for game archives in the target directory? | No |
| 2 | Verify against the Redump DAT file? *(or: proceed without Redump verification?)* | Yes *(No)* |
| 3 | Proceed with the directory-structure scan and validation? | Yes |
| 4 | *(if duplicates exist)* Choose an action: `[o]verwrite / [s]kip / [E]xit` *(if all archives are skipped, confirms moving them to `Skipped-PS2-Game-Archives/` and exiting — default Yes)* | Exit |
| 5 | Keep working with these archives? | No |
| 6 | *(if missing)* Create `PS2-Games`? *(creation deferred until launch)* | No |
| 7 | Change the base timestamp? *(then enter an ISO 8601 value)* | Yes |
| 8 | Which hash to display (`1`–`3`)? | `1` (SHA-1) |
| 9 | Perform `7z t` on the new (output) archives? | Yes |
| 10 | Run `7z t` on the remaining input archives now (read-only)? | No |
| 11 | Add a Creator's Note to `Verification.txt`? *(if yes, prompts `Line 1/15`–`15/15 (or DONE)`)* | No |
| 12 | *(after Run Configuration Summary and optional Creator's Note preview)* Everything set. Launch the task? | Yes |

On systems below the recommended thresholds, extra *"Do you want to proceed anyway?"* warnings appear at startup (CPU threads `< 4`, usable RAM, free target space `< 24.00 GiB`, and with `--ramdisk-dir`, free ramdisk space `< 8.50 GiB`), all defaulting to **No**.

## ⌨️ Bash completion

`completions/ps2_archive_cleanser.sh` provides Bash tab completion for all CLI flags (queried dynamically from the script so they stay in sync, resolving `~/`, quoted, and backslash-escaped command paths) and option values: `-t`/`--timestamp` (`first`), `--display-hash` (`SHA-1`, `SHA-512`, `SHA3-512`, `1`–`3`), `--compression-threads` (even `4`–`32`), `--env-ram-usage` (`512m`, `1g`, `2g`, `3g`, `4g`, `8g`), directory paths for `-d`/`--target-dir` and `--ramdisk-dir`, and file paths for `--creator-note-file` (supporting both `--opt val` and `--opt=val` forms, while suppressing flag suggestions after `--bool-flag=` and short options followed by `=`).

**Install for autoloading** (when `ps2_archive_cleanser.sh` is on your `PATH`, e.g., `~/.local/bin`):

```bash
# User-local
mkdir -p ~/.local/share/bash-completion/completions
cp completions/ps2_archive_cleanser.sh ~/.local/share/bash-completion/completions/ps2_archive_cleanser.sh

# Or system-wide
sudo install -Dm644 completions/ps2_archive_cleanser.sh /usr/share/bash-completion/completions/ps2_archive_cleanser.sh
```

**Or source directly in `~/.bashrc`** (required if you invoke `./ps2_archive_cleanser.sh` from a cloned repository rather than via `PATH`):

```bash
source /path/to/ps2-archive-cleanser/completions/ps2_archive_cleanser.sh
```

## 🛡️ Safety and what gets changed

**What the script does to your files**

- Each input archive is **replaced** by its cleaned version, which is then **moved into `PS2-Games/`**. Keep a backup until you have verified the results.
- **`.txt` files inside archives are deleted** (a fresh `Verification.txt` is generated instead).
- With `--skip-existing` (or choosing `s` interactively), input archives whose names already exist in `PS2-Games/` are **moved to `Skipped-PS2-Game-Archives/`** once the run launches; a same-named file already in that folder is overwritten.

**What protects your data**

- **Deferred side effects:** Both creating `PS2-Games/` and moving skipped duplicates happen **only after** launch is confirmed. Declining any prompt, failing Stage 1 or `--input-archives-test`, or running `--validate-only` leaves the target directory completely untouched.
- **Strict Stage 1 pre-flight:** Bad layouts, renamed non-`.7z` files, encrypted archives, internal symbolic links, `.7z`/`.7Z` case collisions, zero-byte extras, size/count cap violations, and Redump CRC32 mismatches abort before any archive is modified.
- **Verified replacement:** A new archive only replaces the original after its **CRC32s match the original's**, and (unless disabled) after `7z t` passes.
- **Failure preservation:** If Step 9 CRC verification or `7z t` fails, the original stays untouched and both the extracted files and the suspect archive are **kept for inspection** in the staging folders (the message prints the exact paths and warns if they reside on a ramdisk).
- **Clean interrupt & exit cleanup:** On **Ctrl-C** (or `SIGTERM`/`SIGHUP`), the script terminates background processes, removes partial archives, incomplete extraction folders, its private temp log directory, and any empty staging roots or empty `PS2-Games/` directory created by this run (a pre-existing `PS2-Games/` is never removed), exiting with code `130`.
- **Collision & memory guards:** Refuses to start if leftover staging folders exist, skips symlinked `.7z` files, isolates progress logs in `${TMPDIR:-/tmp}`, and aborts extraction/compression/testing if system memory usage reaches 99%.

> [!TIP]
> Stop a run with **Ctrl-C**. A plain `kill <pid>` (`SIGTERM` sent only to the script) waits for the file currently being hashed in Step 3 to finish before exiting.

### Exit codes

| Code | Meaning |
| :-: | :--- |
| `0` | Success, nothing to do, `--validate-only` passed, or you declined a prompt. |
| `1` | Error: invalid options, missing/outdated dependencies, failed validation/verification/guard, unreadable `TMPDIR`, or EOF at a prompt. |
| `130` | Interrupted (Ctrl-C, `SIGTERM`, or `SIGHUP`); cleanup was performed. |

All script output goes to **stdout**, so progress lines and messages stay in order.

## 🧪 Testing

This repository includes an automated black-box regression suite in [`test-suite/`](test-suite/README.md) (23 suites covering static checks, CLI contracts, dependencies/versions, Bash completion, Creator's Note, RAM calculations, Step 8 compression layout, signals, memory guard, prompts, duplicates, `--validate-only`, discovery/rounding, `--input-archives-test`, diagnostics, size/count caps, and `v2.7.x` hardening). It generates small synthetic PS2 disc images on the fly and runs the real `ps2_archive_cleanser.sh` with real `7z`, `rhash`, and `bchunk` (no game data is included; keep `completions/ps2_archive_cleanser.sh` in its repository path so the completion suite runs).

**Additional dependencies for `test-suite/`** (install from your distribution's repositories or `pip`):
- `python3` and `pycdlib` (`python3-pycdlib` / `pip install pycdlib`) — required to build synthetic PS2 ISOs.
- `shellcheck` *(optional)* — static lint check on both scripts (skipped if absent).
- `unshare` with mount-namespace permission *(optional)* — used to simulate `/proc/meminfo` for RAM-model and memory-guard tests (skipped if unavailable).

Run from the repository root:

```bash
# Quick suite
./test-suite/run-tests.sh

# Full suite (adds 120 MiB / 420 MiB / 8 GiB sparse cases, live memory-guard kills, and write-amplification check)
./test-suite/run-tests.sh --full

# Full suite with diagnostics tarball (recommended when reporting a failure)
bash test-suite/collect-diagnostics.sh --full --sha3 <SHA3-512-from-release-notes>
```

See [`test-suite/README.md`](test-suite/README.md) for full details, options (`--workdir`, `--tz`, `--keep`, running individual suites), and failure-reporting instructions. Inspect `environment.txt` inside any generated `diag-*.tar.gz` before sharing publicly, and never commit `diag-*` tarballs.

### Verified environments

For `v2.7.2`, the full regression suite (`1,406 passed, 0 failed, 0 skipped`) passed across **Alpine Linux 3.24**, **Debian 13**, **openSUSE Tumbleweed**, **Arch Linux**, **Ubuntu 26.04.1** (`uutils` `0.10.0`), and **Fedora 44** with `7zip` `25.01`–`26.06`; the quick-mode suite is also verified on Ubuntu 24.04 with `7zip` `23.01`:

| Distribution | Bash | `awk` | Coreutils | `7zip` | Time zone tested |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Alpine Linux 3.24** (`musl`) | 5.3.9 | BusyBox `awk` | GNU 9.11 | 26.01 | `America/Los_Angeles` |
| **Debian 13** (trixie) | 5.2.37 | `mawk` 1.3.4 | GNU 9.7 | 25.01 | `America/New_York` |
| **openSUSE Tumbleweed** | 5.3.20 | `gawk` 5.4.2 | GNU 9.12 | 26.04 | host default (`UTC+03:30`) |
| **Arch Linux** | 5.3.20 | `gawk` 5.4.1 | GNU 9.12 | 26.06 | host default (`UTC+03:30`) |
| **Ubuntu 26.04.1** | 5.3.9 | `mawk` 1.3.4 | `uutils` 0.10.0 | 26.00 | host default (`UTC+03:30`) |
| **Fedora 44** | 5.3.9 | `gawk` 5.3.2 | GNU 9.10 | 26.06 | `Asia/Tokyo` |

## 🧯 Troubleshooting

<details>
<summary><b>"Bash … detected; Bash 5.2 or newer is required" or "7z version … detected; 7zip 23.01 or newer is required"</b></summary>

The script requires Bash `5.2+` (older distros shipping Bash `5.1` such as Ubuntu 22.04 or RHEL 9 are refused) and modern `7zip` `23.01+` (legacy `p7zip` `16.02` is refused). Upgrade the package, or run the script inside an up-to-date Linux container (such as Fedora, Debian 13, Ubuntu 26.04, Arch, openSUSE Tumbleweed, or Alpine with `coreutils`).

</details>

<details>
<summary><b>"Found an existing file or directory at …/temporary-extracted-archives"</b></summary>

A previous run was interrupted, a Step 9 verification failed (staging folders are intentionally kept for inspection), or another instance is running right now. If no other instance is running, remove both `temporary-extracted-archives` and `temporary-processed-archives` (and the one inside `--ramdisk-dir`, if used) and run again. The message lists every colliding path at once.

</details>

<details>
<summary><b>"Output archive test failed" or "CRC mismatch detected"</b></summary>

Your original archive is untouched. The extracted files and the new archive are left in `temporary-extracted-archives/<Game>` and `temporary-processed-archives/<Game>.7z` so you can investigate, along with the concise error reason reported by `7zip`. When using `--ramdisk-dir` or a ramdisk-backed target directory, those files remain in RAM until you remove them.

</details>

<details>
<summary><b>"Found an archive named … that contains encrypted files" or "could not be read (corrupt, encrypted, or invalid .7z archive)"</b></summary>

Encrypted archives (both header-encrypted and data-encrypted, including archives with a single encrypted `.jxl`/`.pdf` extra) are not supported and fail fast in Stage 1 without prompting for a password. Non-`.7z` archives renamed to `.7z` also fail with the unreadable error. Decrypt or convert them into clean single-volume `.7z` archives (see [PeaZip Store-mode conversion steps](#peazip-store-mode-conversion-steps)) and run again.

</details>

<details>
<summary><b>"Notice: Ignored N non-.7z or split archive files …"</b></summary>

The target directory contains `.zip`, `.rar`, `.wim`, `.tar.*`, or split archive volumes (`.7z.001+`, etc.). Only single-volume `.7z` archives are processed; ignored files are never touched. Convert them first using the [PeaZip Store-mode conversion steps](#peazip-store-mode-conversion-steps).

</details>

<details>
<summary><b>"Found an archive named … that does not seem to be a game archive" (or subdirectory / name / cap error)</b></summary>

The archive failed Stage 1 validation: it needs a flat layout (no top-level folder), file names matching the archive name, valid CUE references for BIN images, only accepted extensions (`.iso`, `.bin`, `.cue`, `.txt`, `.jxl`, `.pdf`), and sizes/file counts within PS2 caps. Fix or remove the named archive and run again; no files have been modified.

</details>

<details>
<summary><b>The CPU / RAM / disk / ramdisk warning appears</b></summary>

LZMA2 with `-md=512m` uses substantial memory during compression (~11.51 GiB at 4 threads). Run `--ram-usage-guide` to see the exact thresholds for your thread count and storage mode, or adjust assumed OS RAM overhead with `--env-ram-usage`. Interactive mode lets you proceed anyway (default *No*); with `-y` you need `--force-with-risks`. Adding swap makes it possible on smaller machines at the cost of speed.

</details>

<details>
<summary><b>"Error: Temporary directory …" or "Failed to create temporary log directory"</b></summary>

The script creates a private `0700` temp directory under `${TMPDIR:-/tmp}` for `7zip` progress logs (relative `TMPDIR`, `-d`, `--target-dir`, and `--ramdisk-dir` paths are supported; a name that starts with `-` must be written as `--target-dir=-name`, `--ramdisk-dir=-name`, or `./-name`). Make sure `TMPDIR` (or `/tmp`) exists, is a writable directory, and has free space.

</details>

<details>
<summary><b>"Directory … is not backed by a ramdisk (tmpfs or ramfs) filesystem"</b></summary>

`--ramdisk-dir` only accepts an existing, writable directory backed by `tmpfs` or `ramfs` (for example `/dev/shm`). On `ramfs` mounts where `df` reports `0` blocks, free-space checks use available system RAM (`MemAvailable`).

</details>

## 🤝 Contributing

Bug reports and pull requests are welcome. Both scripts are ShellCheck-clean and covered by `test-suite/`, so please verify changes before opening a PR:

```bash
shellcheck ps2_archive_cleanser.sh completions/ps2_archive_cleanser.sh
bash -n ps2_archive_cleanser.sh completions/ps2_archive_cleanser.sh
./test-suite/run-tests.sh --full
```

When reporting a problem, include the output of `./ps2_archive_cleanser.sh --version`, your distribution, the versions of `7z`, `rhash`, and `bchunk`, and either the console output of the run or a sanitized diagnostics archive from `bash test-suite/collect-diagnostics.sh --full`.

## ⚖️ Legal note

This project does not download or distribute game content; it only processes archives you already have. You are responsible for complying with the laws that apply to you.

## 🎨 Artwork (`assets/`)

Project logo files live in [`assets/`](assets/): `assets/logo.png` (displayed in this README) and `assets/logo-4096.png` (high-resolution 4096×4096 master source).

## 📜 License

Copyright © 2026 zencatalyst.

`ps2_archive_cleanser.sh`, `completions/ps2_archive_cleanser.sh` (both tagged `# SPDX-License-Identifier: GPL-2.0-or-later`), and `test-suite/` are released under the **GNU General Public License, version 2 or later** (`GPL-2.0-or-later`). See [`LICENSE`](LICENSE) and `./ps2_archive_cleanser.sh --version` for the full notice.

## 🙏 Acknowledgements

Built on the shoulders of [7zip](https://www.7-zip.org/), [RHash](https://github.com/rhash/RHash), [bchunk](http://he.fi/bchunk/), [PeaZip](https://peazip.github.io/), and the preservation work of the [Redump](https://redump.info/) project.
