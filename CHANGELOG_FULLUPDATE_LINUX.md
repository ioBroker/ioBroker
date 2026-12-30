# Changelog for Full Updater Script

## 2026-12-30
* The script is now deployed to `https://iobroker.net/full_updater.sh` and available as `iob full-update`: the `iob` wrapper downloads it at invocation time like `fix`, `diag`, `nodejs-update` and `docker` and forwards all options, e.g. `iob full-update -y`; added the `VERSION` variable per repo convention
