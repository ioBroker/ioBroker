# Changelog for Full Updater Script

## 2026-12-30
* The script is now deployed to `https://iobroker.net/full_updater.sh` and available as `iob full-update`: the `iob` wrapper downloads it at invocation time like `fix`, `diag`, `nodejs-update` and `docker` and forwards all options, e.g. `iob full-update -y`; added the `VERSION` variable per repo convention
* Fixed three `cmd | grep -q` pipes (ShellCheck SC2337): with `pipefail` the pipeline can fail on SIGPIPE even when grep matched, so the Node.js update detection, the own-IP check and the package check could return wrong results; they now use process substitution (`grep -q ... < <(cmd)`). The help text now shows the script version and correctly says `apt-get dist-upgrade` instead of `apt-get upgrade`
