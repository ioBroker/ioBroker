# Changelog for Linux-Installer-Script

## 2027-01-02
* A first installation also installs the adapters `web` and `devices` with an instance each, in the versions of the stable repository. If one of them cannot be installed, the installation continues and names it at the end
* Fixed on macOS: after the installation no adapter could be installed before `iob fix` was run (`EACCES: permission denied, open '/usr/local/iobroker/package.json'`), because this file belonged to root
* The bash completion written by `enable_cli_completions` now also suggests the wrapper commands `fix`, `nodejs-update`, `docker`, `diag` and `full-update` when completing the command word: they are handled by the `iob` wrapper itself and unknown to the yargs CLI, so e.g. `iob full<TAB>` previously completed nothing. Existing installations receive the updated completion file with the next `iob fix`

## 2026-12-31
* The systemd variant of the `iob` wrapper now handles `iob diag` like the fixer and the other init system variants: output goes to stdout AND to `/home/$IOB_USER/iob_diag.log` via `tee` (previously only into the log via `&>`, which also hid interactive prompts like "Press any key"), and diag.sh runs as the invoking user instead of the iobroker user, so its internal sudo calls use the invoking user's rights instead of prompting for the nonexistent iobroker password; installer and fixer now generate the same diag line, see #809

## 2026-12-30
* Added the `iob full-update` command to the `iob` wrapper, which downloads full_updater.sh from iobroker.net and runs it, like `iob fix`, `iob diag`, `iob nodejs-update` and `iob docker`

## 2026-12-21
* Removed the `--allow-root` option of the `iob` wrapper. Under systemd `iob` refuses to run as root, except for `start`, `stop` and `restart`; use a normal user account with sudo rights instead, or run `fix.sh` directly if root is the only account you can reach
* `iob diag` returns the exit status of diag.sh where its output goes through `tee`, instead of always reporting success
* Fixed the installation with js-controller 8, which sometimes stopped with `Failed to lock DB file`: js-controller 8 no longer runs `iobroker setup first` during `npm i` but on its first start, so the service started by the installer and the `setup first` of the installer opened the databases at the same time. systemd and launchctl now start the service at the end, after the setup, as rc.d already did; with `--redis` the service is therefore no longer started with the file backend first

## 2026-11-09
* Fixed `--redis`: `configure_iobroker_redis` wrote `iobroker.json` in step 4, so the `iobroker setup first` at the end was skipped (it only runs when the file is missing) and the Redis databases were never initialized; the Redis `objects`/`states` are now merged into the existing config after the setup, `setup first` runs a second time so the Redis databases get the system objects and the initial instances, and the already started service is restarted to pick them up. `install_redis` now starts Redis on macOS and FreeBSD too and on Linux also when the installer does not run as root, and the installer stops with a clear message when Redis does not answer
* The start screen says what happens with Node.js: an installed version is reported as found and used (with the recommended major when it differs), the installer tries to install a supported one when ioBroker does not support it, or installs one when none is found. The bare "Node.js v26.13.0" was read as the version the installer would install. The classic output now also says when the installed Node.js is used

## 2026-10-29
* The start screen no longer offers hardened mode, it is for experts and only available via `--hardened`, which the start screen then shows as a note; a new line says that standard users should not change the defaults

## 2026-10-26
* Interactive display on a terminal: ioBroker logo, a start screen to choose `--redis`, `--no-autostart` and `--hardened`, a progress view of the steps with their output in `~/iobroker-install.log`, and a summary with the address of the admin. Without a terminal, with `--silent`, `--classic` (alias `--no-tui`), `IOB_NO_TUI=true` or `CI` the classic output stays; the start screen mentions `--classic`

## 2026-10-24
* Added the `iob docker` command to the `iob` wrapper, which runs docker.sh from iobroker.net

## 2026-10-01
* Updated the `iob` wrapper to forward all options to `fix`, `diag` and `nodejs-update`, and warn non-root users when `--allow-root` is ignored
* Hardened mode now fails loudly when the iobroker user cannot be removed from the docker group, instead of reporting success
* Added a shellcheck CI job and a shell directive to installer_library.sh

## 2026-09-30
* Added the `--hardened` option: the iobroker user gets no sudo rights and is not added to the docker group, and only members of the iobroker group may control the service via sudo

## 2026-09-25
* VERSIONS_URL can be overridden, so the CI can test a versions.json before it is merged

## 2026-09-24
* Dropped the --unsafe-perm flag, which npm 12 rejects, and abort when installing the ioBroker packages fails
* Run "iobroker setup first" during the installation, so the settings exist before the service is started
* The generated package.json now derives its engines range from nodeJsAccepted instead of pinning Node.js 18

## 2026-09-23
* Node.js 24 (LTS) is now the recommended version, and Node.js 26 was added to the accepted versions

## 2026-09-06
* Fixed the timezone check for 'Etc/UTC' which never triggered due to a typo
* Replace an installed Node.js version that is not listed in nodeJsAccepted instead of only checking that node exists
* Dropped Node.js 18 and 20 from the accepted versions, `iobroker.admin` requires Node.js 22 or newer
* Moved the update subcommand into INSTALL_CMD_UPD_ARGS and removed the duplicated package manager branches
* FreeBSD: ioBroker now actually starts after the installation, plus fixes to the rc.d pid file path, the IP detection and three sed calls that used the GNU form

## 2026-04-11
* Muted some confusing error messages.
* Readded hint to run `iob fix` to finalize setup. 

## 2026-03-02
* Use deb822 format for `nodesource.sources` in accordance with `nodesource` installer script
* Replace hardcoded Node.js version with dynamic lookup from `versions.json`
* Detect `dnf` on modern Fedora/RPM-based distros and use `makecache` instead of `update` to refresh package metadata without upgrading all packages
* Fixed IP detection to prevent multiple IP addresses in final installation message when both ethernet and Wi-Fi interfaces are active
* Added `--no-autostart` flag to prevent ioBroker from starting automatically after installation
* Removed some quotations to make installer work again on some systems
* Added `--redis` flag to install and configure Redis server for ioBroker states and objects storage
* Added iobroker user to docker group if it exists to enable unix socket access to docker API
* Adjusted Node.js installation to `nodesource` defaults
* Restrict installations to 64bit (amd64 and arm64) architecture
* Extend docker detection by adding `.containerenv` for Podman or CRI-O

## 2025-08-09
* Install Node.js 22 by default for installer
* Added lsb-release package because some lxc systems miss it 
* Allowed passwordless sudo for `docker` commands
* Allowed 'iobroker' group to access /home/iobroker
* Also consider `redis-states` and `redis-objects` services in systemd

## 2025-02-02
* Updated iob logic
* Make Node.js 18 the minimum version as required by js-controller 7

## 2024-10-22
* Allow iob start/stop/restart also as root but log information
* Also install passwd and `polkitd` packages because some lxc systems might miss it

### 2024-10-19
* Added `distro-info` package to prerequisite list

### 2024-10-04
* Enhance root check and messaging
* root/sudo locked out for systemd based installations
* `--allow-root` Option enabled (Just for a transition time)
* adds `nmcli` to allowed sudo commands

### 2024-06-20
* Install `nodesource` rpm package via yum

### 2024-05-24
* Install Node.js 20 by default for installer

### 2024-01-04
* Fix package installation issues on Debian

### 2023-12-30
* Fix Nodejs Update script call
* Fixes in Node.js installation
* Fixes IP display after installation

### 2023-12-29
* Make sure installation also proceeds on new Ubuntu versions when package installations require service restarts

### 2023-10-13
* Allow defining Node.js version as parameter for "iob nodejs-update" command
* fix package installation error for gcc 

## 2023-10-12
* Fix how the Node.js update script is called

## 2023-10-10
* IMPORTANT: Node.js v16+ is required at least for installation
* Update Node.js installation after `nodesource` repo changes and update Node.js 18
* Add command "iob nodejs-update" to update Node.js to the latest recommended version (or any when major given as parameter)

## 2023-09-13
* Adjust the minimum Node.js version to 16.13 for new installations which match to the minimum version of js-controller 5.0.x

## 2023-04-16
* Install Node.js 18.x by default if no Node.js is installed
* Replace which commands with type

## 2022-12-22
* Adjustments to run diagnostic script differently

## 2022-12-09
* Adjust minimum Node.js version to 12.13 for new installations which match to the minimum version of js-controller 4.0.x
* Add condition for checking if installer runs in Docker environment
* Adjust Docker detection
* Add Diag script and "iob diag" command

## 2022-06-03
* Remove python-dev from installed debian packages again to prevent installing python2 on some distributions

## 2022-02-13
* Delay restarting js-controller after a crash to avoid locked DB files

## 2022-02-10
* Prevent npm from showing npm update information

## 2021-12-27
* Install `cmake` on linux

## 2021-11-18
* Install Node.js 14.x by default

## 2021-08-05
* Expand Docker detection in setup to make it work during Docker build process in GitHub Actions 

## 2021-06-18
* Remove info adapter from new installations by default

## 2021-04-07
* Install `backitup` Adapter on new installations by default

## 2021-01-23
* (Linux) fix CLI completions
* (Linux) revert "ignore which aliases"

## 2021-01-20
* (Linux) enable auto-completion for iobroker commands
* (Linux) ignore which aliases
* (Linux) updated native packages so canvas can be built by default
* (macOS) disabled file permission check on OSX
* fixed cirrus tests
* added support of npm7

## 2020-12-07
* (FreeBSD) Fixed installation for FreeBSD by using `/usr/bin/env` to detect path for `bash` automatically and do not enforce usage of python 2.7 which is EOL
* (Linux) Use `-y` argument for `yum`

## 2020-06-19 
* (Linux) Updated Recommended Node.js and NPM Version to 12.x LTS and improved CheckVersions Output for the user

## 2020-06-12
* (Linux) Added net-tools to fix error #277 `ifconfig: command not found` 
* (Linux) correctly parse string arguments inside quotes

## 2020-04-12
* (Linux) Avoid entering the sudo password for iobroker CLI

## 2020-01-30
* (Linux) Add iobroker user to the `video` group

## 2020-01-25
* The installer lib file is now deleted after sourcing it
* Configure `npm` to enforce engine versions in `package.json`

## 2020-01-13
* The `shutdown` command is no longer limited to `-h now`
* The following services are now started before ioBroker if possible:
    * Influx DB
    * MySQL Server
    * Maria DB

## 2019-11-29
* Add user to `video` group (Linux)

## 2019-11-26
* (ADOE) Extracted many shared Installer/Fixer functions into a common library script

## 2019-11-03
* FreeBSD should now finally be supported correctly

## 2019-10-21
* (ADOE) Large refactoring:
    * refactored 3 repeated execution blocks into function `add2sudoers()`
    * introduced var $SUDOX as shortcut for "if $IS_ROOT... then ... else ... fi"
    * refactored detection of HOST_PLATFORM into function `get_platform_params()`
    * extended function `get_platform_params()`: now delivers vars: HOST_PLATFORM, INSTALL_CMD, IOB_DIR, IOB_USER
    * changed "brew" and "pkg" to "$INSTALL_CMD"
    * refactored "Enable colored output" into function `enable_colored_output()`
    * "Install Node.js" and "Check if npm is installed" were existing twice. Deleted one.
    * refactored "Determine the platform..." to function  "install_necessary_packages()"
    * calling "install_package()" instead of "install_package_*"
    * refactored "Detect IP address" tu function "detect_ip_address()"
* Added option to choose another npm registry.  
Use `MIRROR=taobao curl -sL https://iobroker.net/install.sh | bash -` to install ioBroker using the `taobao` registry

## 2019-10-19
* Install `python-dev` to fix npm error: `ImportError: No module named compiler.ast`

## 2019-10-18
* Emergency fix to last change: escape `$` in `$(pwd)`

## 2019-10-13
* Always run `npm` as iobroker when inside installation dir

## 2019-09-30
* Allow passwordless sudo for `mysqldump`
* Allow passwordless sudo for `ldconfig`

## 2019-09-25
* Disable any warnings related to `npm audit fix`

## 2019-09-16
* Install Node.js if it is not installed
* Support of CentOS and AWS AMI

## 2019-07-21
* suppress warnings during npm install

## 2019-07-17
* Fix for Debian 10: Add `/sbin` and similar directories to `PATH` at the start of the script

## 2019-07-03
* Include `PATH` environment variable in OSX startup script

## 2019-06-29
* Add install fixer as iobroker shortcut via "iobroker fix"
* Autodetect `bash` path to fix `command not found` on FreeBSD

## 2019-05-14
* (Linux) Add iobroker user to the `audio` group

## 2019-04-04
* Docker: Auto-detect if the container has `CAP_NET_ADMIN` and give it to `node` if possible

## 2019-03-15
* Add `-H` flag to `sudo -u iobroker` to fix EACCES errors when using the `iobroker` commands to install stuff.

## 2019-03-10
* Don't set CAP_NET_ADMIN in Docker
* Fixed the group add command in FreeBSD

## 2019-03-06
* Fixed the `setcap` command so it works in Docker
* Fixed another typo in FreeBSD installation routine

## 2019-03-05
* Fixed typo in FreeBSD installation routine

## 2019-03-04
* Also set the correct ACLs when running the script as root

## 2019-03-03
* Allow the commands needed by RPI2

## 2019-03-01
* Add redis as a dependency to the `systemd` unit and `init.d` script to avoid deadlocks on shutdown
* Removed limitation for number of arguments for iobroker

## 2019-02-25
* fix `setcap` and include all in one command

## 2019-02-23
* Give Node.js access to raw devices like `ble`

## 2019-02-15
* (Linux) Add iobroker user to the redis group

## 2019-02-03
* (Linux) Add iobroker user to the i2c group

## 2019-01-30
* (Linux) Give Node.js access to privileged ports (<1024 and Bluetooth)
* (macOS) Add package installing support (brew) and autostart support for 

## 2019-01-25
* (FreeBSD) Added a procedure to handle the freebsd package installation (there is no apt on BSD). `install_package_freebsd()`
* (FreeBSD) Added a rough list of packages for iobroker to run on FreeBSD (subject to further improvement).
* (FreeBSD) Added config patches for the zero conf daemon processes, add them to rc startup and start them.

## 2019-01-23
* Revert the `KillMode` change
* Redirect `iobroker {start,stop,restart} adaptername` to `node` when using `systemd`.  
**Note:** If you cannot start/stop adapters using the command line, you have to edit the iobroker binary:
  ```
  sudo nano $(which iob)
  ```
  and change
  ```
  if [ "$1" = "start" ] || [ "$1" = "stop" ] || [ "$1" = "restart" ]; then
  ```
  to
  ```
  if (( $# == 1 )) && ([ "$1" = "start" ] || [ "$1" = "stop" ] || [ "$1" = "restart" ]); then
  ```
  Then exit and save.


## 2019-01-22
* Use `KillMode=process` in `systemd` to prevent detached processes from being killed as well

## 2019-01-21 (fixes #106, #107)
* Move temp_sudo_file instead of copying
* Add current user to iobroker group

## 2019-01-20 (see #99)
* User creation and specifying which commands may be executed as sudo without password
* Creation of the startup files for `/etc/init.d`, systemd (Linux/macOS) and rc.d (FreeBSD), including detection of the node executable on startup
* Creation of the executables `iob` and `iobroker`
* Automated installation of commonly used packages
* More logs into `INSTALLER_INFO.txt`
* Automatic IP address detection for the final message
* Detection if the installer script is being run as a result of npm install or some other command. _This should fix failures during execution of npm rebuild._
* Run all iobroker commands as the iobroker user if possible
* Fix iobroker start/stop/restart/status when systemd is used

**Note:** Since so much is now being done in the installer script, manual installations on Linux/OSX/FreeBSD using `npm` are forbidden since `v2.0.0`, which was released on 2019-01-21.


## 2019-01-02 (and earlier)
* this version introduced writing INSTALLER_INFO.txt into the ioBroker directory with installation details used later on for support reasons
* initial versions of the script and added some stuff, too much to describe here. This is used as baseline for the shellscript

