#!/usr/bin/env bash

# Increase this version number whenever you update the installer
INSTALLER_VERSION="2027-01-02" # format YYYY-MM-DD

# Check if this is a pure 64bit architecture

if [[ $(getconf LONG_BIT) -eq 32 ]]; then
	echo "ioBroker can only be installed on 64Bit-Systems. Please reinstall your OS or upgrade your hardware."
	exit
fi

# Test if this script is being run as root or not
if [[ $EUID -eq 0 ]]; then
    IS_ROOT=true
    SUDOX=""
else
    IS_ROOT=false
    SUDOX="sudo "
fi
ROOT_GROUP="root"
USER_GROUP="$USER"

# get and load the LIB => START
LIB_NAME="installer_library.sh"
LIB_URL="https://raw.githubusercontent.com/ioBroker/ioBroker/master/$LIB_NAME"

curl -sL $LIB_URL >~/$LIB_NAME
if test -f ~/$LIB_NAME; then source ~/$LIB_NAME; else
    echo "Installer/Fixer: library not found"
    exit 1
fi
# Delete the lib again. We have sourced it so we don't need it anymore
rm ~/$LIB_NAME
# get and load the LIB => END

# test one function of the library
RET=$(get_lib_version)
if [ $? -ne 0 ]; then
    echo "Installer/Fixer: library $LIB_NAME could not be loaded!"
    exit 1
fi
if [ "$RET" == "" ]; then
    echo "Installer/Fixer: library $LIB_NAME does not work."
    exit 1
fi
echo "Library version=$RET"

# Interactive display on a terminal, the classic output everywhere else (see tui_init).
# Loaded this early so that the checks below can put their hints on its start screen.
tui_init "$HOME/iobroker-install.log" "$@"

# Check for Redis installation flag
INSTALL_REDIS="false"
if [[ "$*" == *--redis* ]]; then
    INSTALL_REDIS="true"
    echo "Redis installation requested"
fi

# Check for --hardened flag: the iobroker user gets no sudo rights and is not added to the docker group.
# Adapters that need root rights (OS packages, reboot, mount, docker, ...) will not work then.
IOB_HARDENED="false"
if [[ "$*" == *--hardened* ]]; then
    IOB_HARDENED="true"
    echo "Hardened installation requested"
fi

RECOMMEND_FIXER_AFTER_INSTALL="false"
# Check for --no-autostart flag to skip starting ioBroker after installation
SKIP_IOBROKER_START="false"
if [[ "$*" == *--no-autostart* ]]; then
    SKIP_IOBROKER_START="true"
fi
# use --automated-run to skip all user prompts
if [[ "$*" != *--silent* ]] || [[ $(ps -p 1 -o comm=) == "systemd" ]]; then
    if [[ "$(whoami)" = "root" || "$(whoami)" = "iobroker" ]]; then
        # Prompt for username
        tui_note "You started the installer as root or the iobroker user. This is not recommended.\nFor security reasons a default user should be created. Please run 'iob fix' after the installation."
        RECOMMEND_FIXER_AFTER_INSTALL="true"
    fi

    # Check and fix boot.target on systemd

    if [[ $(systemctl get-default) == "graphical.target" ]]; then
        tui_note "\nYour system is booting into 'graphical.target', which means that a user interface or desktop is available. Usually a server is running without a desktop for security reasons and to save RAM. Please run 'iob fix' after the installation to change this."
        RECOMMEND_FIXER_AFTER_INSTALL="true"
    fi

    # Check and fix timezone
    TIMEZONE=$(timedatectl show --property=Timezone --value)
    if [[ $(command -v apt-get) ]] && [[ $TIMEZONE == *Etc/UTC* ]] || [[ $TIMEZONE == *Europe/London* ]]; then
        tui_note "\nYour timezone '$TIMEZONE' is probably wrong. Please run 'iob fix' after the installation to change this."
        RECOMMEND_FIXER_AFTER_INSTALL="true"
    fi
fi

# Test which platform this script is being run on
get_platform_params
set_some_common_params

# Start screen of the interactive display: the options of the flags, then install or quit
tui_install_menu() {
    # Say what happens with Node.js, not only which version there is: a bare "Node.js v26.13.0"
    # under "Installs ioBroker into ..." was read as the version the installer is going to install.
    # Mirrors the decision in step 1 below. No color codes inside node_info: the line may wrap,
    # and fold counts them as characters.
    # An unsupported version is only "tried": install_nodejs leaves an already installed nodejs
    # package alone, and pkg installs the version it provides, so a replacement is not guaranteed.
    # The Node.js notes go in front of the others, because a small terminal cuts the end of the box.
    local node_info node_version node_major
    if [[ $(type -P "node" 2>/dev/null) == *"/node" ]]; then
        node_version=$(node -v 2>/dev/null)
        node_major="${node_version#v}"
        node_major="${node_major%%.*}"
        if [[ " $NODE_ACCEPTED " == *" $node_major "* ]]; then
            if [ "$node_major" = "$NODE_MAJOR" ]; then
                node_info="Node.js $node_version found, it will be used."
            else
                node_info="Node.js $node_version found, it will be used (recommended: $NODE_MAJOR)."
            fi
        elif [ "$INSTALL_CMD" = "brew" ]; then
            node_info="Node.js $node_version found, but ioBroker supports only $NODE_ACCEPTED."
            TUI_NOTES=("Please install Node.js $NODE_MAJOR from $NODE_JS_BREW_URL. The installation continues, but this Node.js version is not supported." "${TUI_NOTES[@]}")
        elif [ "$INSTALL_CMD" = "pkg" ]; then
            node_info="Node.js $node_version found, but ioBroker supports only $NODE_ACCEPTED: the installer will try to install the version from pkg."
        else
            node_info="Node.js $node_version found, but ioBroker supports only $NODE_ACCEPTED: the installer will try to install Node.js $NODE_MAJOR."
        fi
    elif [ "$INSTALL_CMD" = "brew" ]; then
        node_info="Node.js not found."
        TUI_NOTES=("Node.js cannot be installed via brew. Please install Node.js $NODE_MAJOR from $NODE_JS_BREW_URL first, otherwise the installation stops." "${TUI_NOTES[@]}")
    elif [ "$INSTALL_CMD" = "pkg" ]; then
        node_info="Node.js not found, it will be installed."
    else
        node_info="Node.js not found, Node.js $NODE_MAJOR will be installed."
    fi
    TUI_MENU_HEAD=(
        "Installs ioBroker into ${TUI_BOLD}$IOB_DIR${TUI_RESET}."
        "${TUI_DIM}System: $(tui_os_name) ($(uname -m))${TUI_RESET}"
        "$node_info"
        "${TUI_BOLD}Standard users should not change the defaults, just press Enter.${TUI_RESET}"
    )
    # Hardened mode is for experts only and therefore not offered here, only via --hardened
    TUI_MENU_LABELS=("Install ioBroker" "Start ioBroker after the installation" "Install Redis for objects and states" "Quit")
    TUI_MENU_TYPES=(action toggle toggle quit)
    TUI_MENU_VALUES=("" true "$INSTALL_REDIS" "")
    if [ "$SKIP_IOBROKER_START" = "true" ]; then
        TUI_MENU_VALUES[1]=false
    fi
    TUI_MENU_HELP=(
        "Installs Node.js if needed, the ioBroker packages and the service that starts ioBroker at boot."
        "Off: run 'iob start' yourself after the installation (--no-autostart)."
        "Only worth it for large installations, Redis needs additional RAM (--redis)."
        "Ends the installer without changing anything."
    )
    if [ "$IOB_HARDENED" = "true" ]; then
        TUI_NOTES+=("Hardened mode (--hardened): the iobroker user gets no root rights, adapters that need them (OS packages, reboot, mount, docker, ...) will not work.")
    fi
    TUI_MENU_FOOT="Classic output with every detail instead of this display: start the installer with --classic."
    tui_menu "ioBroker Installer $INSTALLER_VERSION"
    if [ "${TUI_MENU_TYPES[TUI_MENU_CHOICE]}" = quit ]; then
        tui_leave
        echo "The installation was cancelled, nothing was changed."
        exit 1
    fi
    if [ "${TUI_MENU_VALUES[1]}" = true ]; then
        SKIP_IOBROKER_START="false"
    else
        SKIP_IOBROKER_START="true"
    fi
    INSTALL_REDIS=${TUI_MENU_VALUES[2]}
}

if [ "$TUI" = true ]; then
    tui_install_menu
elif [ "$IS_ROOT" = "true" ]; then
    print_bold "Welcome to the ioBroker installer!" "Installer version: $INSTALLER_VERSION"
else
    print_bold "Welcome to the ioBroker installer!" "Installer version: $INSTALLER_VERSION" "" "You might need to enter your password a couple of times."
fi

# Which npm package should be installed (default "iobroker")
INSTALL_TARGET=${INSTALL_TARGET-"iobroker"}

export AUTOMATED_INSTALLER="true"
export DEBIAN_FRONTEND=noninteractive

# Adjust number of steps based on Redis installation
if [ "$INSTALL_REDIS" = "true" ]; then
    NUM_STEPS=5
else
    NUM_STEPS=4
fi

# The progress display lists all steps from the beginning
TUI_STEPS=("Installing prerequisites" "Creating ioBroker user and directory" "Installing ioBroker")
if [ "$INSTALL_REDIS" = "true" ]; then
    TUI_STEPS+=("Installing and configuring Redis")
fi
TUI_STEPS+=("Finalizing installation")
if [ "$TUI" = true ]; then
    tui_start_steps "Installing ioBroker"
fi

# ########################################################
print_step "Installing prerequisites" 1 "$NUM_STEPS"

# update repos
$SUDOX $INSTALL_CMD $INSTALL_CMD_UPD_ARGS

# Install Node.js if it is not installed, or if the installed version is not supported.
# Checking only whether "node" exists let ioBroker be installed on any version,
# including ones that were dropped from nodeJsAccepted.
NODE_INSTALL_REQUIRED="false"
if [[ $(type -P "node" 2>/dev/null) != *"/node" ]]; then
    echo "Node.js not found."
    NODE_INSTALL_REQUIRED="true"
else
    CURRENT_NODE_MAJOR=$(node -v 2>/dev/null)
    CURRENT_NODE_MAJOR="${CURRENT_NODE_MAJOR#v}"
    CURRENT_NODE_MAJOR="${CURRENT_NODE_MAJOR%%.*}"
    if [[ " $NODE_ACCEPTED " != *" $CURRENT_NODE_MAJOR "* ]]; then
        echo "Node.js $CURRENT_NODE_MAJOR is installed, but ioBroker supports: $NODE_ACCEPTED"
        if [ "$INSTALL_CMD" = "brew" ]; then
            # install_nodejs cannot install via brew and would abort the whole installation,
            # so warn instead of stopping a setup that would otherwise work.
            echo "Please install a supported Node.js version from $NODE_JS_BREW_URL, then run the installer again."
            echo "The installation continues, but this Node.js version is not supported."
        else
            NODE_INSTALL_REQUIRED="true"
        fi
    else
        echo "Using the already installed Node.js $(node -v 2>/dev/null)."
    fi
fi
if [ "$NODE_INSTALL_REQUIRED" = "true" ]; then
    install_nodejs
fi

# Check if npm is installed
if [[ $(type -P "npm" 2>/dev/null) != *"/npm" ]]; then
    # If not, try to install it
    install_package npm
    if [[ $(type -P "npm" 2>/dev/null) != *"/npm" ]]; then
        echo "${red}Cannot continue because \"npm\" is not installed and could not be installed automatically!${normal}"
        exit 1
    fi
fi

# Select an npm mirror, by default use npmjs.org
REGISTRY_URL="https://registry.npmjs.org"
case "$MIRROR" in
[Tt]aobao)
    REGISTRY_URL="https://registry.npm.taobao.org"
    ;;
esac
if [ "$(npm config get registry)" != "$REGISTRY_URL" ]; then
    echo "Changing npm registry to $REGISTRY_URL"
    npm config set registry $REGISTRY_URL
fi

# Determine the platform we operate on and select the installation routine/packages accordingly
install_necessary_packages

# ########################################################
print_step "Creating ioBroker user and directory" 2 "$NUM_STEPS"

# Ensure the user "iobroker" exists and is in the correct groups
if [ "$HOST_PLATFORM" = "linux" ]; then
    create_user_linux "$IOB_USER"
elif [ "$HOST_PLATFORM" = "freebsd" ]; then
    create_user_freebsd "$IOB_USER"
fi

# Ensure the installation directory exists and take control of it
$SUDOX mkdir -p "$IOB_DIR"
if [ "$IS_ROOT" != true ]; then
    # During the installation we need to give the current user access to the install dir
    # On Linux, we'll fix this at the end. On OSX this is okay
    if [ "$HOST_PLATFORM" = "osx" ]; then
        sudo chown -R "$USER" "$IOB_DIR"
    else
        sudo chown -R "$USER":"$USER_GROUP" "$IOB_DIR"
    fi
fi
cd "$IOB_DIR" || exit
echo "Directory $IOB_DIR created"

# Log some information about the installer
touch "$INSTALLER_INFO_FILE"
chmod 664 "$INSTALLER_INFO_FILE"
echo "Installer version: $INSTALLER_VERSION" >>"$INSTALLER_INFO_FILE"
echo "Installation date $(date +%F)" >>"$INSTALLER_INFO_FILE"
echo "Platform: $HOST_PLATFORM" >>"$INSTALLER_INFO_FILE"
echo "Hardened: $IOB_HARDENED" >>"$INSTALLER_INFO_FILE"

# ########################################################
print_step "Installing ioBroker" 3 "$NUM_STEPS"

# Disable any warnings related to "npm audit fix"
disable_npm_audit

# Disable any information related to npm updates
disable_npm_updatenotifier

# Enforce strict version checks before installing new packages
force_strict_npm_version_checks

# Create ioBroker's package.json and install dependencies:
# The generated package.json pinned "node": ">=18.0.0", three majors behind
# nodeJsAccepted. Derive it from the accepted list instead of hardcoding it again:
# the lowest accepted major is the floor of what still works, which is what an
# engines range expresses. lib-npx/installCopyFiles.js does the same for the NPX
# package. Falls back to 22 if the list is unavailable or unparseable.
NODE_ENGINE_MAJOR=$(echo "$NODE_ACCEPTED" | tr ' ' '\n' | grep -E '^[0-9]+$' | sort -n | head -1)
if [ -z "$NODE_ENGINE_MAJOR" ]; then
    NODE_ENGINE_MAJOR=22
fi
PACKAGE_JSON_FILE=$(
    cat <<-EOF
	{
		"name": "iobroker.inst",
		"version": "3.0.0",
		"private": true,
		"description": "Automate your Life",
		"engines": {
			"node": ">=${NODE_ENGINE_MAJOR}.0.0"
		},
		"dependencies": {
			"iobroker.js-controller": "stable",
			"iobroker.admin": "stable",
			"iobroker.discovery": "stable",
			"iobroker.backitup": "stable"
		}
	}
	EOF
)

# Create package.json and install all dependencies
PACKAGE_JSON_FILENAME="$IOB_DIR/package.json"
write_to_file "$PACKAGE_JSON_FILE" "$PACKAGE_JSON_FILENAME"
# write_to_file uses sudo, so the file belongs to root. fix_dir_permissions corrects that later, but
# not on OSX, where ioBroker runs as the current user: npm could not save any adapter in it (EACCES)
if [ "$HOST_PLATFORM" = "osx" ]; then
    $SUDOX chown "$USER" "$PACKAGE_JSON_FILENAME"
fi
# --unsafe-perm was removed in npm 12 and has been a no-op since npm 7, where npm
# stopped dropping privileges for lifecycle scripts. Passing it now aborts the whole
# installation with EUNKNOWNCONFIG on any system that ships npm 12, e.g. FreeBSD.
# The exit code was also ignored, so a failed install still reported success further
# down. Capture the output and show it when npm fails.
if ! NPM_OUTPUT=$(npm i --production --loglevel error 2>&1); then
    echo "Installing the ioBroker packages failed. Output of 'npm i':"
    printf '%s\n' "$NPM_OUTPUT" >&2
    exit 1
fi

# Install Redis if requested. The ioBroker configuration for it is written at the
# end of the script, after "setup first" has created the controller settings.
if [ "$INSTALL_REDIS" = "true" ]; then
    print_step "Installing and configuring Redis" 4 "$NUM_STEPS"
    if ! install_redis; then
        exit 1
    fi
fi

# ########################################################
print_step "Finalizing installation" "$NUM_STEPS" "$NUM_STEPS"

# Test which init system is used:
INITSYSTEM="unknown"
if [[ "$HOST_PLATFORM" = "freebsd" && -d "/usr/local/etc/rc.d" ]]; then
    INITSYSTEM="rc.d"
elif [[ $(ps -p 1 -o comm=) = "systemd" ]] &>/dev/null; then
    INITSYSTEM="systemd"
elif [[ -f /etc/init.d/cron && ! -L /etc/init.d/cron ]]; then
    INITSYSTEM="init.d"
elif [[ "$HOST_PLATFORM" = "osx" ]]; then
    INITSYSTEM="launchctl"
    PLIST_FILE_LABEL="org.ioBroker.LaunchAtLogin"
    SERVICE_FILENAME="/Users/${IOB_USER}/Library/LaunchAgents/${PLIST_FILE_LABEL}.plist"
fi
if [[ $IOB_FORCE_INITD && ${IOB_FORCE_INITD-x} ]]; then
    INITSYSTEM="init.d"
fi
echo "init system: $INITSYSTEM" >>"$INSTALLER_INFO_FILE"

# #############################
# Create "iob" and "iobroker" executables
# If possible, try to always execute the iobroker CLI as the correct user
IOB_NODE_CMDLINE="node"
if [ "$IOB_USER" != "$USER" ]; then
    IOB_NODE_CMDLINE="sudo -H -u $IOB_USER node"
fi
if [ "$INITSYSTEM" = "systemd" ]; then
    # systemd needs a special executable that reroutes iobroker start/stop to systemctl
    # Make sure to only use systemd when there is exactly 1 argument
    IOB_EXECUTABLE=$(
        cat <<-EOF
		#!$BASH_CMDLINE
		if (( \$# == 1 )) && ([ "\$1" = "start" ] || [ "\$1" = "stop" ] || [ "\$1" = "restart" ]); then
            if [ "\$(id -u)" = 0 ]; then
                echo -e "\n***For security reasons ioBroker should not be run or administrated as root.***\nBy default only a user that is member of "iobroker" group can execute ioBroker commands.\nPlease read the Documentation on how to set up such a user, if not done yet."
            fi
			sudo systemctl \$1 iobroker
			exit \$?
		fi
		if [ "\$(id -u)" = 0 ]; then
			echo -e "\n***For security reasons ioBroker should not be run or administrated as root.***\nBy default only a user that is member of "iobroker" group can execute ioBroker commands.\nPlease read the Documentation on how to set up such a user, if not done yet.\nUse a normal user account that has sudo rights - not root, and not the iobroker user,\nbecause the fixer skips the account and sudoers repair when it runs as that user.\nIf root is the only account you can reach, run the script directly instead:\n  f=\\\$(mktemp) && curl -sLf $FIXER_URL -o \\\$f && bash \\\$f; rm -f \\\$f" >&2
			exit 1;
		fi
		if [ "\$1" = "fix" ]; then
			shift
			sudo -u $IOB_USER curl -sLf $FIXER_URL --output /home/$IOB_USER/.fix.sh && bash /home/$IOB_USER/.fix.sh "\$@"
		elif [ "\$1" = "nodejs-update" ]; then
			shift
			sudo -u $IOB_USER curl -sLf $NODE_UPDATER_URL --output /home/$IOB_USER/.nodejs-update.sh && bash /home/$IOB_USER/.nodejs-update.sh "\$@"
		elif [ "\$1" = "docker" ]; then
			shift
			sudo -u $IOB_USER curl -sLf $DOCKER_URL --output /home/$IOB_USER/.docker.sh && bash /home/$IOB_USER/.docker.sh "\$@"
		elif [ "\$1" = "diag" ]; then
			shift
			# without pipefail the exit status would be that of tee, hiding a failed diag.sh
			set -o pipefail
			sudo -u $IOB_USER curl -sLf $DIAG_URL --output /home/$IOB_USER/.diag.sh && bash /home/$IOB_USER/.diag.sh "\$@" | sudo -u $IOB_USER tee /home/$IOB_USER/iob_diag.log
		elif [ "\$1" = "full-update" ]; then
			shift
			sudo -u $IOB_USER curl -sLf $FULL_UPDATER_URL --output /home/$IOB_USER/.full_updater.sh && bash /home/$IOB_USER/.full_updater.sh "\$@"

		else
			$IOB_NODE_CMDLINE $CONTROLLER_DIR/iobroker.js "\$@"
		fi
		EOF
    )
elif [ "$INITSYSTEM" = "launchctl" ]; then
    # launchctl needs unload service to stop iobroker
    IOB_EXECUTABLE=$(
        cat <<-EOF
		#!$BASH_CMDLINE
		if (( \$# == 1 )) && ([ "\$1" = "start" ]); then
			launchctl load -w $SERVICE_FILENAME
		elif (( \$# == 1 )) && ([ "\$1" = "stop" ]); then
			launchctl unload -w $SERVICE_FILENAME
			$IOB_NODE_CMDLINE $CONTROLLER_DIR/iobroker.js stop
		elif [ "\$1" = "fix" ]; then
			shift
			sudo -u $IOB_USER curl -sLf $FIXER_URL --output /Users/$IOB_USER/.fix.sh && bash /Users/$IOB_USER/.fix.sh "\$@"
		elif [ "\$1" = "nodejs-update" ]; then
			shift
			sudo -u $IOB_USER curl -sLf $NODE_UPDATER_URL --output /Users/$IOB_USER/.nodejs-update.sh && bash /Users/$IOB_USER/.nodejs-update.sh "\$@"
		elif [ "\$1" = "docker" ]; then
			shift
			sudo -u $IOB_USER curl -sLf $DOCKER_URL --output /Users/$IOB_USER/.docker.sh && bash /Users/$IOB_USER/.docker.sh "\$@"
		elif [ "\$1" = "diag" ]; then
			shift
			# without pipefail the exit status would be that of tee, hiding a failed diag.sh
			set -o pipefail
			sudo -u $IOB_USER curl -sLf $DIAG_URL --output /Users/$IOB_USER/.diag.sh && bash /Users/$IOB_USER/.diag.sh "\$@" | sudo -u $IOB_USER tee /Users/$IOB_USER/iob_diag.log
		elif [ "\$1" = "full-update" ]; then
			shift
			sudo -u $IOB_USER curl -sLf $FULL_UPDATER_URL --output /Users/$IOB_USER/.full_updater.sh && bash /Users/$IOB_USER/.full_updater.sh "\$@"
		else
			$IOB_NODE_CMDLINE $CONTROLLER_DIR/iobroker.js "\$@"
		fi
		EOF
    )
else
    IOB_EXECUTABLE=$(
        cat <<-EOF
		#!$BASH_CMDLINE
		if [ "\$1" = "fix" ]; then
			shift
			sudo -u $IOB_USER curl -sLf $FIXER_URL --output /home/$IOB_USER/.fix.sh && bash /home/$IOB_USER/.fix.sh "\$@"
		elif [ "\$1" = "nodejs-update" ]; then
			shift
			sudo -u $IOB_USER curl -sLf $NODE_UPDATER_URL --output /home/$IOB_USER/.nodejs-update.sh && bash /home/$IOB_USER/.nodejs-update.sh "\$@"
		elif [ "\$1" = "docker" ]; then
			shift
			sudo -u $IOB_USER curl -sLf $DOCKER_URL --output /home/$IOB_USER/.docker.sh && bash /home/$IOB_USER/.docker.sh "\$@"
		elif [ "\$1" = "diag" ]; then
			shift
			# without pipefail the exit status would be that of tee, hiding a failed diag.sh
			set -o pipefail
			sudo -u $IOB_USER curl -sLf $DIAG_URL --output /home/$IOB_USER/.diag.sh && bash /home/$IOB_USER/.diag.sh "\$@" | sudo -u $IOB_USER tee /home/$IOB_USER/iob_diag.log
		elif [ "\$1" = "full-update" ]; then
			shift
			sudo -u $IOB_USER curl -sLf $FULL_UPDATER_URL --output /home/$IOB_USER/.full_updater.sh && bash /home/$IOB_USER/.full_updater.sh "\$@"
		else
			$IOB_NODE_CMDLINE $CONTROLLER_DIR/iobroker.js "\$@"
		fi
		EOF
    )
fi
if [ "$HOST_PLATFORM" = "linux" ]; then
    IOB_BIN_PATH=/usr/bin
elif [ "$HOST_PLATFORM" = "freebsd" ] || [ "$HOST_PLATFORM" = "osx" ]; then
    IOB_BIN_PATH=/usr/local/bin
fi

# Symlink the global binaries iob and iobroker
$SUDOX ln -sfn "$IOB_DIR"/iobroker "$IOB_BIN_PATH"/iobroker
$SUDOX ln -sfn "$IOB_DIR"/iobroker "$IOB_BIN_PATH"/iob
# Symlink the local binary iob
$SUDOX ln -sfn "$IOB_DIR"/iobroker "$IOB_DIR"/iob

# Create executables in the ioBroker directory
# TODO: check if this must be fixed like in in the FIXER for #216
write_to_file "$IOB_EXECUTABLE" "$IOB_DIR"/iobroker
make_executable "$IOB_DIR/iobroker"

# TODO: check if this is necessary, like in the FIXER
## and give them the correct ownership
#change_owner $IOB_USER "$IOB_DIR/iobroker"
#change_owner $IOB_USER "$IOB_DIR/iob"

# #############################
# Enable autostart
# From https://unix.stackexchange.com/questions/18209/detect-init-system-using-the-shell/326213
# if [[ `/sbin/init --version` =~ upstart ]]; then echo using upstart;
# elif [[ `systemctl` =~ -\.mount ]]; then echo using systemd;
# elif [[ -f /etc/init.d/cron && ! -h /etc/init.d/cron ]]; then echo using sysv-init;
# else echo cannot tell; fi

# Enable autostart
if [[ "$INITSYSTEM" = "init.d" ]]; then
    echo "Enabling autostart..."

    # Write a script into init.d that automatically detects the correct node executable and runs ioBroker
    INITD_FILE=$(
        cat <<-EOF
		#!$BASH_CMDLINE
		### BEGIN INIT INFO
		# Provides:          iobroker.sh
		# Required-Start:    \$network \$local_fs \$remote_fs
		# Required-Stop:     \$network \$local_fs \$remote_fs
		# Should-Start:      redis-server
		# Should-Stop:       redis-server
		# Default-Start:     2 3 4 5
		# Default-Stop:      0 1 6
		# Short-Description: starts ioBroker
		# Description:       starts ioBroker
		### END INIT INFO
		PIDF=$CONTROLLER_DIR/lib/iobroker.pid
		NODECMD=\$(which node)
		RETVAL=0

		start() {
			echo -n "Starting ioBroker"
			su - $IOB_USER -s "$BASH_CMDLINE" -c "\$NODECMD $CONTROLLER_DIR/iobroker.js start"
			RETVAL=\$?
		}

		stop() {
			echo -n "Stopping ioBroker"
			su - $IOB_USER -s "$BASH_CMDLINE" -c "\$NODECMD $CONTROLLER_DIR/iobroker.js stop"
			RETVAL=\$?
		}
		if [ "\$1" = "start" ]; then
			start
		elif [ "\$1" = "stop" ]; then
			stop
		elif [ "\$1" = "restart" ]; then
			stop
			start
		else
			echo "Usage: iobroker \{start\|stop\|restart\}"
			exit 1
		fi
		exit \$RETVAL
		EOF
    )

    # Create the startup file, give it the correct permissions and start ioBroker
    SERVICE_FILENAME="/etc/init.d/iobroker.sh"
    write_to_file "$INITD_FILE" $SERVICE_FILENAME
    set_root_permissions $SERVICE_FILENAME
    $SUDOX bash $SERVICE_FILENAME

    echo "Autostart enabled!"
    # Remember what we did
    if [[ $IOB_FORCE_INITD && ${IOB_FORCE_INITD-x} ]]; then
        echo "Autostart: init.d (forced)" >>"$INSTALLER_INFO_FILE"
    else
        echo "Autostart: init.d" >>"$INSTALLER_INFO_FILE"
    fi
elif [ "$INITSYSTEM" = "systemd" ]; then
    echo "Enabling autostart..."

    # Write an systemd service that automatically detects the correct node executable and runs ioBroker
    SYSTEMD_FILE=$(
        cat <<-EOF
		[Unit]
		Description=ioBroker Server
		Documentation=http://iobroker.net
		After=network.target redis.service redis-objects.service redis-states.service influxdb.service mysql-server.service mariadb-server.service
		Wants=redis.service redis-objects.service redis-states.service influxdb.service mysql-server.service mariadb-server.service

		[Service]
		Type=simple
		User=$IOB_USER
		Environment="NODE=\$(which node)"
		ExecStart=$BASH_CMDLINE -c '\${NODE} $CONTROLLER_DIR/controller.js'
		Restart=on-failure
		RestartSec=3s

		[Install]
		WantedBy=multi-user.target
		EOF
    )

    # Create the startup file and give it the correct permissions
    SERVICE_FILENAME="/lib/systemd/system/iobroker.service"
    write_to_file "$SYSTEMD_FILE" $SERVICE_FILENAME
    if [ "$IS_ROOT" != true ]; then
        sudo chown root:$ROOT_GROUP $SERVICE_FILENAME
    fi
    $SUDOX chmod 644 $SERVICE_FILENAME
    $SUDOX systemctl daemon-reload
    # Enable autostart only, the service is started at the end, see there
    $SUDOX systemctl enable iobroker.service
    echo "Autostart enabled!"
    echo "Autostart: systemd" >>"$INSTALLER_INFO_FILE"

elif [ "$INITSYSTEM" = "rc.d" ]; then
    echo "Enabling autostart..."

    # Was $CONTROLLER_DIR/lib/iobroker.pid, but js-controller has no lib directory any
    # more, so touch and chown both failed. /var/run is where FreeBSD keeps pid files,
    # and unlike node_modules it survives an npm install.
    PIDFILE="/var/run/iobroker.pid"

    # Write an rc.d service that automatically detects the correct node executable and runs ioBroker
    RCD_FILE=$(
        cat <<-EOF
		#!$BASH_CMDLINE
		#
		# PROVIDE: iobroker
		# REQUIRE: DAEMON
		# KEYWORD: shutdown

		. /etc/rc.subr

		name="iobroker"
		rcvar="iobroker_enable"

		load_rc_config \$name

		iobroker_enable=\${iobroker_enable-"NO"}
		iobroker_pidfile=\${iobroker_pidfile-"$PIDFILE"}

		iobroker_start()
		{
			iobroker start
		}

		iobroker_stop()
		{
			iobroker stop
		}

		iobroker_status()
		{
			iobroker status
		}

		PATH="\${PATH}:/usr/local/bin"
		pidfile="\${iobroker_pidfile}"

		start_cmd=iobroker_start
		stop_cmd=iobroker_stop
		status_cmd=iobroker_status

		run_rc_command "\$1"
		EOF
    )

    # Create the startup file, give it the correct permissions and start ioBroker
    SERVICE_FILENAME="/usr/local/etc/rc.d/iobroker"
    write_to_file "$RCD_FILE" $SERVICE_FILENAME
    set_root_permissions $SERVICE_FILENAME

    # Make sure that $IOB_USER may access the pidfile
    $SUDOX touch "$PIDFILE"
    $SUDOX chown "$IOB_USER":"$IOB_USER" "$PIDFILE"

    # Enable autostart only, the service is started at the end, see there. Unlike the
    # systemd unit, which carries Restart=on-failure, rc.d has no supervision, so a
    # controller started before the ownership of the installation is changed under it
    # dies and never comes back.
    sysrc iobroker_enable=YES

    echo "Autostart enabled!"
    echo "Autostart: rc.d" >>"$INSTALLER_INFO_FILE"

elif [ "$INITSYSTEM" = "launchctl" ]; then
    echo "Enabling autostart..."

    NODECMD=$(which node)
    # osx use launchd.plist init system.
    PLIST_FILE=$(
        cat <<-EOF
		<?xml version="1.0" encoding="UTF-8"?>
		<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
		<plist version="1.0">
		<dict>
			<key>Label</key>
			<string>${PLIST_FILE_LABEL}</string>
			<key>ProgramArguments</key>
			<array>
				<string>${NODECMD}</string>
				<string>${CONTROLLER_DIR}/iobroker.js</string>
				<string>start</string>
			</array>
			<key>KeepAlive</key>
			<true/>
			<key>RunAtLoad</key>
			<true/>
			<key>EnvironmentVariables</key>
			<dict>
				<key>PATH</key>
				<string>/usr/local/bin:/usr/local/sbin:/usr/bin:/bin:/usr/sbin:/sbin</string>
			</dict>
		</dict>
		</plist>
		EOF
    )

    # Create the startup file, give it the correct permissions and start ioBroker
    echo "$PLIST_FILE" >"$SERVICE_FILENAME"

    # Unload a service of a previous installation. The new one is loaded at the end, see there
    launchctl list ${PLIST_FILE_LABEL} &>/dev/null
    if [ $? -eq 0 ]; then
        echo "Reloading service ${PLIST_FILE_LABEL}"
        launchctl unload -w $SERVICE_FILENAME
    fi

    echo "Autostart enabled!"
    echo "Autostart: launchctl" >>"$INSTALLER_INFO_FILE"

else
    echo "${yellow}Unsupported init system, cannot enable autostart!${normal}"
    echo "Autostart: false" >>"$INSTALLER_INFO_FILE"
fi

# Raspberry image has as last line in /etc/rc.local the ioBroker installer. It must be removed
if [ -f /etc/rc.local ]; then
    if [ -w /etc/rc.local ]; then
        if [ "$IS_ROOT" != true ]; then
            sudo sed -i 's/curl -sLf https:\/\/iobroker.net\/install\.sh | bash -//g' /etc/rc.local
        else
            # FreeBSD sed needs an explicit backup extension after -i
            if [ "$HOST_PLATFORM" = "freebsd" ]; then
                sed -i '' 's/curl -sLf https:\/\/iobroker.net\/install\.sh | bash -//g' /etc/rc.local
            else
                sed -i 's/curl -sLf https:\/\/iobroker.net\/install\.sh | bash -//g' /etc/rc.local
            fi
        fi
    fi
fi

# Enable auto-completion for ioBroker commands
enable_cli_completions

# Test again which platform this script is being run on
# This is necessary because FreeBSD does crazy stuff
get_platform_params

# Make sure that the app dir belongs to the correct user
# Don't do it on OSX, because we'll install as the current user anyways
if [ "$HOST_PLATFORM" != "osx" ]; then
    fix_dir_permissions
fi

# Create the controller settings before anything starts the service.
# Up to js-controller 7 its install script ran "setup first" during "npm i". Version 8 has
# no install script (npm 12 does not run those of dependencies any more), the controller
# runs "setup first" on its first start instead. So the service must not run yet: if both
# open the databases at the same moment, one fails with "Failed to lock DB file".
# The rc.d script and launchctl run "iobroker start", i.e. the CLI, which needs
# iobroker-data/iobroker.json before it does anything. Run it after fix_dir_permissions,
# so the file is owned by $IOB_USER and the controller can still write to it.
FIRST_INSTALLATION="false"
if [ ! -f "$IOB_DIR/iobroker-data/iobroker.json" ]; then
    FIRST_INSTALLATION="true"
    echo "Initializing the ioBroker settings..."
    # unquoted on purpose: IOB_NODE_CMDLINE may carry a sudo prefix
    # shellcheck disable=SC2086
    if ! SETUP_OUTPUT=$($IOB_NODE_CMDLINE "$CONTROLLER_DIR/iobroker.js" setup first 2>&1); then
        echo "Initializing the ioBroker settings failed. Output of 'iobroker setup first':"
        printf '%s\n' "$SETUP_OUTPUT" >&2
        exit 1
    fi
fi

# Switch ioBroker to Redis only now that the controller settings exist: "setup
# first" above runs only when iobroker.json is missing, so writing the Redis
# configuration earlier would leave a config with only objects/states, skip the
# setup and leave the Redis databases uninitialized.
if [ "$INSTALL_REDIS" = "true" ]; then
    if ! configure_iobroker_redis; then
        exit 1
    fi
    set_valid_redis_locale
    # set_valid_redis_locale may have restarted Redis
    if ! wait_for_redis; then
        exit 1
    fi
    # The "setup first" above initialized the file backend, not Redis: it
    # creates the system objects and the admin, discovery and backitup
    # instances in the database that iobroker.json configured at that time.
    # Run it again now that the config points to Redis, so the Redis
    # databases get the same content.
    echo "Initializing the Redis databases..."
    # unquoted on purpose: IOB_NODE_CMDLINE may carry a sudo prefix
    # shellcheck disable=SC2086
    if ! SETUP_OUTPUT=$($IOB_NODE_CMDLINE "$CONTROLLER_DIR/iobroker.js" setup first 2>&1); then
        echo "Initializing the Redis databases failed. Output of 'iobroker setup first':"
        printf '%s\n' "$SETUP_OUTPUT" >&2
        exit 1
    fi
fi

# A first installation also gets the adapters web and devices. They are not in the package.json
# above: on npm they have no "stable" tag, and "setup first" creates only the instances of admin,
# discovery and backitup. "iobroker add" installs the version of the stable repository and creates
# the instance. web comes first, because devices depends on it. The instance number keeps it from
# creating a second instance if there is one already. The databases must be final and the service
# must not run yet, as for "setup first". ioBroker works without these adapters, so a failure does
# not stop the installation.
FAILED_ADAPTERS=""
if [ "$FIRST_INSTALLATION" = "true" ]; then
    for ADAPTER in web devices; do
        echo "Installing the adapter $ADAPTER..."
        # unquoted on purpose: IOB_NODE_CMDLINE may carry a sudo prefix
        # shellcheck disable=SC2086
        if ! ADD_OUTPUT=$($IOB_NODE_CMDLINE "$CONTROLLER_DIR/iobroker.js" add "$ADAPTER" 0 2>&1); then
            echo "${yellow}Installing the adapter $ADAPTER failed. Output of 'iobroker add $ADAPTER':${normal}"
            printf '%s\n' "$ADD_OUTPUT" >&2
            FAILED_ADAPTERS="$FAILED_ADAPTERS $ADAPTER"
        fi
    done
fi
FAILED_ADAPTERS_HINT="These adapters could not be installed, please add them in the admin:$FAILED_ADAPTERS"

# Start the service only here, on every init system: the settings and the databases are
# initialized, the ownership of the installation is final, and with --redis the
# configuration points to Redis already.
if [ "$SKIP_IOBROKER_START" != "true" ]; then
    if [ "$INITSYSTEM" = "systemd" ]; then
        # restart also starts a stopped service, and picks up the new files and settings
        # if the installer runs over an installation whose service is running
        $SUDOX systemctl restart iobroker.service
    elif [ "$INITSYSTEM" = "launchctl" ]; then
        launchctl load -w "$SERVICE_FILENAME"
    elif [ "$INITSYSTEM" = "rc.d" ]; then
        service iobroker start
    fi
fi

# Force npm to run as iobroker when inside IOB_DIR
if [[ "$IS_ROOT" != true && "$USER" != "$IOB_USER" ]]; then
    change_npm_command_user
fi
change_npm_command_root

unset AUTOMATED_INSTALLER

# Detect IP address
IP=$(detect_ip_address)
if [ "$TUI" = true ]; then
    tui_finish
    TUI_CONTENT=()
    tui_steps_done
    TUI_CONTENT+=("" "${TUI_GREEN}${TUI_BOLD}ioBroker was installed successfully${TUI_RESET}" "")
    if [ "$SKIP_IOBROKER_START" = "true" ]; then
        TUI_CONTENT+=("Run ${TUI_BOLD}iobroker start${TUI_RESET} to start ioBroker, then open in a browser:")
    else
        TUI_CONTENT+=("Open in a browser and start configuring:")
    fi
    TUI_CONTENT+=("  ${TUI_LIGHT}${TUI_BOLD}http://$IP:8081${TUI_RESET}" "")
    tui_wrap "You need to re-login before doing anything else on the console! Please run 'iob fix' first after the required re-login to finalize the setup." "$TUI_YELLOW"
    if [ "$RECOMMEND_FIXER_AFTER_INSTALL" = "true" ]; then
        TUI_CONTENT+=("")
        tui_wrap "Please run 'iob fix' after the required re-login to fix some common issues." "$TUI_YELLOW"
    fi
    if [ -n "$FAILED_ADAPTERS" ]; then
        TUI_CONTENT+=("")
        tui_wrap "$FAILED_ADAPTERS_HINT" "$TUI_YELLOW"
    fi
    tui_log_hint
    tui_summary "ioBroker Installer $INSTALLER_VERSION"
    exit 0
fi

if [ "$SKIP_IOBROKER_START" = "true" ]; then
    print_bold "${green}ioBroker was installed successfully${normal}" "Run ${green}iobroker start${normal} to start ioBroker, then open http://$IP:8081 in a browser and start configuring!"
else
    print_bold "${green}ioBroker was installed successfully${normal}" "Open http://$IP:8081 in a browser and start configuring!"
fi

print_msg "${yellow}You need to re-login before doing anything else on the console!${normal}"
print_bold "${red}Please run 'iob fix' first after the required re-login to finalize the setup.${normal}"

if [ "$RECOMMEND_FIXER_AFTER_INSTALL" = "true" ]; then
    print_bold "${red}Please run 'iob fix' after the required re-login to fix some common issues.${normal}"
fi
if [ -n "$FAILED_ADAPTERS" ]; then
    print_msg "${yellow}${FAILED_ADAPTERS_HINT}${normal}"
fi
exit 0
