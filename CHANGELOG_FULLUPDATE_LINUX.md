# Changelog for Full Updater Script

## 2027-01-02
* The help text now shows the canonical invocation `iob full-update` in the usage line and the examples instead of the downloaded file name (`.full_updater.sh`)

## 2027-01-01
* Addressed review feedback: added platform and dependency checks at script start (`check_debian`/`check_dependencies`, cf. `node-update.sh`). On non-Debian systems or when required commands are missing (e.g. `flock` on macOS), the script now exits with a clear error message instead of the misleading "Another instance of full_updater is already running". `--help` still works on every platform
* `wait_for_js_controller_start` now waits until the configured objects/states DB ports accept TCP connections before calling the CLI - otherwise the CLI opens the DB itself as a server after ~10 s and can lock the jsonl files while the controller is still starting (see `dbConnect` in js-controller, `packages/cli/src/lib/setup/dbConnection.ts`). The port wait is only applied when the installed DB packages actually provide a server (same check as `objectsDbHasServer`/`statesDbHasServer`); older installations without DB servers keep the direct CLI polling. The timeout now uses `SECONDS`, so it also covers the duration of the port and CLI checks instead of only counting the `sleep` time, and the CLI call is bounded by `timeout 30`
* `stop_iobroker` sets `IOB_WAS_STOPPED=true` before calling `iobroker stop` (only when the controller is actually running), so `cleanup` restarts ioBroker even after Ctrl+C or a timeout during the stop

## 2026-12-30
* The script is now deployed to `https://iobroker.net/full_updater.sh` and available as `iob full-update`: the `iob` wrapper downloads it at invocation time like `fix`, `diag`, `nodejs-update` and `docker` and forwards all options, e.g. `iob full-update -y`; added the `VERSION` variable per repo convention
* Fixed three `cmd | grep -q` pipes (ShellCheck SC2337): with `pipefail` the pipeline can fail on SIGPIPE even when grep matched, so the Node.js update detection, the own-IP check and the package check could return wrong results; they now use process substitution (`grep -q ... < <(cmd)`). The help text now shows the script version and correctly says `apt-get dist-upgrade` instead of `apt-get upgrade`
