#!/usr/bin/env bash
set -euo pipefail

# Increase this version number whenever you update the script
VERSION="2027-01-01" # format YYYY-MM-DD

# Define colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
STOP_TIMEOUT=300
START_TIMEOUT=120
APT_COMMAND="dist-upgrade"
IS_CONTAINER=false
nodejs_update=false
IOB_WAS_STOPPED=false # Track if ioBroker was stopped to restart on error
AUTO_CONFIRM=false    # Flag for -y option to auto-confirm ioBroker adapter upgrades

# Prevent parallel execution
# (Exit codes: 130 = SIGINT (Ctrl+C), 143 = SIGTERM)
LOCK_FILE="/tmp/full_updater.lock"

# --- Help function ---
show_help() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

A comprehensive update script for ioBroker and the underlying system.
Version: $VERSION

OPTIONS:
  -y, --yes           Automatically confirm ioBroker adapter upgrades (equivalent to 'iob upgrade all -y')
  -h, --help          Show this help message and exit

DESCRIPTION:
  This script performs the following updates:
  1. Updates system package lists (apt-get update)
  2. Performs system upgrade (apt-get dist-upgrade)
  3. Updates Node.js capabilities if nodejs was updated
  4. Updates js-controller (iobroker upgrade self)
  5. Updates all ioBroker adapters (iobroker upgrade all)

  In Docker containers, OS package updates (apt-get) are skipped.

  Only Debian-based Linux systems are supported.

  For Multihost Secondary systems:
  - js-controller upgrade must be done manually on each Secondary after Primary is updated
  - This script will warn and provide instructions for Secondary hosts

EXAMPLES:
  $(basename "$0")              # Run with interactive confirmation for adapter upgrades
  $(basename "$0") -y           # Run with automatic confirmation for adapter upgrades
  $(basename "$0") --help       # Show this help message
EOF
}

# --- Platform and dependency checks (cf. node-update.sh) ---
check_debian() {
    if [[ ! -f /etc/debian_version ]]; then
        printf '%b\n' "${RED}Error: 'iob full-update' is only supported on Debian-based Linux systems (Debian, Ubuntu, Raspberry Pi OS, ...).${NC}"
        printf '%b\n' "${YELLOW}/etc/debian_version was not found - this does not seem to be a Debian-based system.${NC}"
        exit 1
    fi
}

check_dependencies() {
    local deps=("apt-get" "dpkg-query" "flock" "getent" "iobroker" "node" "pgrep" "sudo" "timeout")
    local missing=() dep
    for dep in "${deps[@]}"; do
        command -v "$dep" >/dev/null 2>&1 || missing+=("$dep")
    done
    if ((${#missing[@]} > 0)); then
        printf '%b\n' "${RED}Error: Required command(s) not found: ${missing[*]}${NC}"
        printf '%b\n' "${YELLOW}Please install the missing packages and try again (e.g. 'sudo apt-get install util-linux' provides 'flock').${NC}"
        exit 1
    fi
}

# --- Parse command line options ---
while [[ $# -gt 0 ]]; do
    case "$1" in
    -y | --yes)
        AUTO_CONFIRM=true
        shift
        ;;
    -h | --help)
        show_help
        exit 0
        ;;
    *)
        printf '%b\n' "${RED}Error: Unknown option: $1${NC}"
        printf '%b\n' "${YELLOW}Use --help for usage information.${NC}"
        exit 1
        ;;
    esac
done

# --- Platform and dependency checks ---
# (--help and invalid options were already handled above and work on every platform)
check_debian
check_dependencies

exec 200>"$LOCK_FILE"

if ! flock -n 200; then
    printf '%b\n' "${RED}Error: Another instance of full_updater is already running.${NC}"
    exit 1
fi

# Detect Docker containers only (where apt-get should not be used)
if [[ -f "/.dockerenv" ]] || [[ "$(systemd-detect-virt --container 2>/dev/null)" == "docker" ]]; then
    IS_CONTAINER=true
    printf '%b\n' "${YELLOW}Docker container detected.${NC}"
    printf '%b\n\n' "${YELLOW}OS package updates (apt-get) will be skipped.${NC}"
fi

# Cleanup temporary files and restart ioBroker if it was stopped
cleanup() {
    [[ -n "${UPDATE_LOG:-}" ]] && rm -f "${UPDATE_LOG:-}"
    if [[ "$IOB_WAS_STOPPED" == true ]]; then
        printf '%b\n' "${YELLOW}Restarting ioBroker after error...${NC}"
        iobroker start >/dev/null 2>&1 || true
    fi
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Clear screen only when running interactively
if [[ -t 1 ]]; then
    clear || true
fi

# --- Capabilities ---
set_node_capabilities() {
    local node_bin
    node_bin=$(readlink -f "$(command -v node)" 2>/dev/null || echo "")
    if [[ -z "$node_bin" ]]; then
        printf '%b\n' "${RED}Error: Node.js binary not found. Capabilities were not set, please run 'iob fix'.${NC}"
        return 1
    fi

    local capbnd caps=() name bit
    capbnd=$(awk '/^CapBnd:/ {print $2}' /proc/self/status 2>/dev/null || echo "")

    for name in cap_net_admin:12 cap_net_bind_service:10 cap_net_raw:13; do
        bit=${name#*:}
        if [[ -z "$capbnd" ]] || (((16#$capbnd >> bit) & 1)); then
            caps+=("${name%%:*}")
        else
            printf '%b\n' "${YELLOW}Warning: ${name%%:*} is not available on this system and was not granted to Node.js.${NC}"
        fi
    done

    if [[ ${#caps[@]} -eq 0 ]]; then
        printf '%b\n' "${RED}Error: No capabilities can be granted to Node.js. Adapters that need privileged ports or raw sockets will not work.${NC}"
        return 1
    fi

    local caps_arg
    caps_arg="$(
        IFS=,
        echo "${caps[*]}"
    )+eip"

    printf '%b\n' "${YELLOW}Granting $caps_arg to $node_bin...${NC}"

    if ! sudo setcap "$caps_arg" "$node_bin"; then
        printf '%b\n' "${RED}Error: Failed to set the capabilities. Adapters that need privileged ports or raw sockets will not work until you run 'iob fix'.${NC}"
        return 1
    fi

    printf '%b\n\n' "${GREEN}Done.${NC}"
    echo ""
    return 0
}

# Stop ioBroker and wait until js-controller has terminated
stop_iobroker() {
    local stop_result=0

    printf '%b\n\n' "${YELLOW}Stopping ioBroker...${NC}"

    # Mark ioBroker as stopped by us BEFORE calling 'iobroker stop', so that
    # cleanup restarts it even if we are interrupted (Ctrl+C, timeout) while
    # stopping. Only when the controller is actually running: if it was already
    # stopped, cleanup must not start it.
    if pgrep -f "iobroker.js-controller" >/dev/null; then
        IOB_WAS_STOPPED=true
    fi

    timeout --foreground --kill-after=10s \
        "${STOP_TIMEOUT}s" iobroker stop || stop_result=$?

    if ((stop_result != 0)); then
        printf '%bWarning: '\''iobroker stop'\'' returned status %d or exceeded the timeout. Checking whether js-controller has stopped nevertheless.%b\n' \
            "$YELLOW" "$stop_result" "$NC"
    fi

    if ! wait_for_js_controller_stop; then
        printf '%b\n' "${RED}Error: js-controller is still running.${NC}"
        return 1
    fi

    return 0
}

# Function to wait until js-controller is fully stopped
wait_for_js_controller_stop() {
    printf '%b' "${YELLOW}Waiting until js-controller is fully stopped...${NC}"
    local elapsed=0

    while pgrep -f "iobroker.js-controller" >/dev/null; do
        if [ "$elapsed" -ge "$STOP_TIMEOUT" ]; then
            printf '\n%b\n' "${RED}Timeout: js-controller did not stop within ${STOP_TIMEOUT} seconds.${NC}"
            return 1
        fi

        printf "."
        sleep 1
        elapsed=$((elapsed + 1))
    done

    printf '\n%b\n\n' "${GREEN}Done.${NC}"
    return 0
}

# Check whether a TCP connection to host:port can be established
port_accepts_connections() {
    local host="$1" port="$2"

    # "0.0.0.0"/"::" in iobroker.json mean "all interfaces" - connect via localhost
    case "$host" in
    "" | 0.0.0.0 | ::) host="127.0.0.1" ;;
    esac

    node -e '
        const net = require("net");
        const socket = net.connect({ host: process.argv[1], port: Number(process.argv[2]) });
        socket.once("connect", () => { socket.end(); process.exit(0); });
        socket.once("error", () => process.exit(1));
        setTimeout(() => process.exit(1), 2000);
    ' "$host" "$port" 2>/dev/null
}

# Function to wait until js-controller is fully started
wait_for_js_controller_start() {
    printf '%b' "${YELLOW}Waiting until js-controller is fully started...${NC}"

    # Read the configured DB connection points from iobroker.json and check whether
    # the installed DB packages provide a server (same check as objectsDbHasServer/
    # statesDbHasServer in js-controller).
    # Output: "<objects_host> <objects_port> <objects_has_server> <states_host> <states_port> <states_has_server>"
    local db_info
    db_info=$(cd /opt/iobroker && node -e '
        const c = require("/opt/iobroker/iobroker-data/iobroker.json");
        const pick = (db, defaultPort) => {
            db = db || {};
            let host = db.host || "127.0.0.1";
            if (Array.isArray(host)) host = host[0];
            let port = db.port || defaultPort;
            if (Array.isArray(port)) port = port[0];
            return { host: String(host), port: Number(port), type: db.type || "jsonl" };
        };
        (async () => {
            const o = pick(c.objects, 9001);
            const s = pick(c.states, 9000);
            let oServer = false;
            let sServer = false;
            try { oServer = !!(await import("@iobroker/db-objects-" + o.type)).Server; } catch { /* unknown DB type */ }
            try { sServer = !!(await import("@iobroker/db-states-" + s.type)).Server; } catch { /* unknown DB type */ }
            console.log([o.host, o.port, oServer, s.host, s.port, sServer].join(" "));
        })();
    ' 2>/dev/null) || db_info=""

    local objects_host="127.0.0.1" objects_port=9001 objects_has_server=false
    local states_host="127.0.0.1" states_port=9000 states_has_server=false
    if [[ -n "$db_info" ]]; then
        read -r objects_host objects_port objects_has_server states_host states_port states_has_server <<< "$db_info"
    fi

    # Get hostname from iobroker.json using node (handles nested JSON)
    local IOB_HOST
    IOB_HOST=$(node -e 'const c=require("/opt/iobroker/iobroker-data/iobroker.json");console.log((c.system&&c.system.hostname)||require("os").hostname())' 2>/dev/null || hostname)

    # SECONDS also counts the duration of the port and CLI checks, so the real
    # timeout stays close to START_TIMEOUT (the old "elapsed" only counted sleep).
    SECONDS=0
    while true; do
        if ((SECONDS >= START_TIMEOUT)); then
            printf '\n%b\n' "${RED}Timeout: js-controller did not become alive within ${START_TIMEOUT} seconds.${NC}"
            return 1
        fi

        local ports_ready=true

        # If the DB packages provide a server, the CLI connects to it via TCP.
        # Call the CLI only after the configured ports accept connections:
        # otherwise the CLI opens the DB itself as a server after ~10 s and can
        # lock the jsonl files while the controller is still starting
        # (see dbConnect in js-controller, packages/cli/src/lib/setup/dbConnection.ts).
        # Without a DB server (older js-controller) the CLI is polled directly,
        # as those CLIs do not have the open-as-server fallback.
        if [[ "$objects_has_server" == true ]] && ! port_accepts_connections "$objects_host" "$objects_port"; then
            ports_ready=false
        fi
        if [[ "$states_has_server" == true ]] && ! port_accepts_connections "$states_host" "$states_port"; then
            ports_ready=false
        fi

        if [[ "$ports_ready" == true ]]; then
            # Check if host is alive (timeout bounds the CLI call so that it
            # cannot block past the deadline)
            local alive_status
            alive_status=$(timeout 30 iobroker state getvalue "system.host.${IOB_HOST}.alive" 2>/dev/null || echo "false")

            if [[ "$alive_status" == "true" ]]; then
                # Additional wait time after upgrade
                sleep 5
                printf '\n%b\n\n' "${GREEN}Done.${NC}"
                return 0
            fi
        fi

        printf "."
        sleep 2
    done
}

# Check if this is a Multihost Secondary (using node to parse JSON)
is_multihost_secondary() {
    local db_host
    db_host=$(node -e 'const c=require("/opt/iobroker/iobroker-data/iobroker.json");const h=c.objects&&c.objects.host;console.log(Array.isArray(h)?h[0]:(h||""))' 2>/dev/null || echo "")

    local db_ip
    db_ip=$(getent ahosts "$db_host" 2>/dev/null | awk '{print $1; exit}')
    [[ -n "$db_ip" ]] && db_host="$db_ip"

    case "$db_host" in
    "" | 127.* | localhost | 0.0.0.0 | ::1) return 1 ;;
    esac

    # Check if db_host is the host's own IP
    # Process substitution instead of a pipe: with pipefail, "cmd | grep -q" can race
    # (grep exits on the first match, cmd dies with SIGPIPE), see ShellCheck SC2337
    grep -qxF "$db_host" < <(hostname -I 2>/dev/null | tr ' ' "\n") && return 1
    return 0
}

# Prüft, ob ein Debian-Paket wirklich installiert ist
pkg_installed() {
    grep -q 'ok installed' < <(dpkg-query -W -f='${Status}' "$1" 2>/dev/null)
}

reboot_check() {
    printf '%b\n' "${BLUE}=============================================================================${NC}"

    # --- Check: benötigte Pakete -------------------------------------------
    local missing=()
    pkg_installed reboot-notifier || missing+=(reboot-notifier)
    pkg_installed needrestart || missing+=(needrestart)

    if ((${#missing[@]} > 0)); then
        printf '%b\n' "${YELLOW}NOTE: Reboot detection is incomplete, the following package(s) are missing:${NC}"
        printf '%b  %s%b\n' "$YELLOW" "${missing[*]}" "$NC"
        printf '%b\n' "${YELLOW}Please install with:${NC}"
        printf '%b  sudo apt install %s%b\n' "$GREEN" "${missing[*]}" "$NC"
        echo ""
    fi

    # --- Check: Reboot-Marker ----------------------------------------------
    if [[ -f /var/run/reboot-required ]]; then
        printf '%b\n' "${RED}IMPORTANT: The system needs to be REBOOTED to complete the changes!${NC}"
        echo ""
        printf '%b\n' "${YELLOW}Please execute the following command:${NC}"
        printf '%b\n' "${GREEN}sudo reboot${NC}"
    else
        printf '%b\n' "${GREEN}All updates have been installed successfully. No reboot required.${NC}"
    fi
}

# Header
printf '%b\n' "${BLUE}=============================================================================${NC}"
printf '%b\n' "${BLUE}===                         System Update Script                          ===${NC}"
printf '%b\n' "${BLUE}=============================================================================${NC}"
echo ""

# 1. Update package lists
if [[ "$IS_CONTAINER" == false ]]; then

    printf '%b\n\n' "${YELLOW}1. Updating package lists...${NC}"

    if ! sudo apt-get update; then
        printf '%b\n' "${RED}Error: Failed to update package lists.${NC}"
        exit 1
    fi

    printf '%b\n' "${GREEN}Done.${NC}"
    echo ""

    # Check if nodejs will be updated
    if grep -qE "^Inst nodejs " < <(sudo apt-get --dry-run "$APT_COMMAND"); then
        nodejs_update=true
    fi

    # Stop ioBroker before upgrading nodejs
    if [[ "$nodejs_update" == true ]]; then
        if ! stop_iobroker; then
            printf '%b\n' "${RED}Error: Failed to stop ioBroker properly.${NC}"
            exit 1
        fi
    fi

    printf '%b\n\n' "${YELLOW}2. Performing system upgrade...${NC}"

    if ! sudo apt-get "$APT_COMMAND" -y; then
        printf '%b\n' "${RED}Error: System upgrade failed.${NC}"
        exit 1
    fi

    printf '%b\n' "${GREEN}Done.${NC}"
    echo ""

else
    printf '%b\n\n' "${YELLOW}Skipping OS package updates because a Docker container was detected.${NC}"
fi

# If nodejs was updated, restore capabilities and start ioBroker again
if [[ "$nodejs_update" == true && "$IS_CONTAINER" == false ]]; then

    printf '%b\n\n' "${YELLOW}nodejs has been updated. Restoring Node.js capabilities...${NC}"

    if ! set_node_capabilities; then
        printf '%b\n' "${YELLOW}Warning: Capabilities could not be set. ioBroker will still be started, but adapters that need privileged ports or raw sockets will not work until you run 'iob fix'.${NC}"
    fi

    printf '%b\n\n' "${YELLOW}Starting ioBroker...${NC}"

    if ! iobroker start; then
        printf '%b\n' "${RED}Error: Failed to start ioBroker.${NC}"
        exit 1
    fi

    if ! wait_for_js_controller_start; then
        printf '%b\n' "${RED}Error: ioBroker did not start properly.${NC}"
        exit 1
    fi

    IOB_WAS_STOPPED=false
fi

# 3. Check and install ioBroker updates
printf '%b\n\n' "${YELLOW}3. Checking for ioBroker updates...${NC}"

UPDATE_LOG=$(mktemp -t full_updater.XXXXXX.log) || {
    printf '%b\n' "${RED}Error: Failed to create temporary file.${NC}"
    exit 1
}

iobroker update >"$UPDATE_LOG" 2>&1 || true

# Check if js-controller needs to be updated
if grep -q "js-controller.*Updatable" "$UPDATE_LOG"; then

    # Skip upgrade self on Multihost Secondary
    if is_multihost_secondary; then
        printf '%b\n' "${YELLOW}Warning: This is a Multihost Secondary.${NC}"
        printf '%b\n' "${YELLOW}To update a Multihost Secondary, you must first update the Primary system.${NC}"
        printf '%b\n' "${YELLOW}After the Primary is updated, manually run the following command on each Secondary:${NC}"
        printf '%b\n\n' "${GREEN}iob upgrade self${NC}"

    elif [[ "$IS_CONTAINER" == true ]]; then
        printf '%b\n' "${YELLOW}Warning: In Docker, 'upgrade self' should be done via the image's maintenance mode. Skipping.${NC}"

    else
        printf '%b\n' "${YELLOW}js-controller needs to be updated. Stopping ioBroker...${NC}"

        if ! stop_iobroker; then
            printf '%b\n' "${RED}Error: Failed to stop ioBroker properly.${NC}"
            exit 1
        fi

        printf '%b\n' "${YELLOW}Updating js-controller...${NC}"

        if ! iobroker upgrade self; then
            printf '%b\n' "${RED}Error: Failed to update js-controller.${NC}"
            exit 1
        fi

        printf '%b\n' "${GREEN}Done.${NC}"
        echo ""

        printf '%bNote: If you have Secondary hosts, you must also run "iob upgrade self" on all Secondary hosts!%b\n' "${YELLOW}" "${NC}"
        echo ""

        printf '%b\n' "${YELLOW}Starting ioBroker...${NC}"

        if ! iobroker start; then
            printf '%b\n' "${RED}Error: Failed to start ioBroker.${NC}"
            exit 1
        fi

        if ! wait_for_js_controller_start; then
            printf '%b\n' "${RED}Error: ioBroker did not start properly.${NC}"
            exit 1
        fi

        IOB_WAS_STOPPED=false
    fi
fi

if is_multihost_secondary; then
    printf '%b\n' "${YELLOW}Warning: This is a Secondary host. Some adapters may require a newer js-controller.${NC}"
    printf '%b\n' "${YELLOW}Ensure the Primary is updated first, then run 'iob upgrade self' on this host.${NC}"
    echo ""
fi

# Install all other ioBroker updates
printf '%b\n' "${YELLOW}Installing ioBroker updates...${NC}"

# Build the upgrade command based on AUTO_CONFIRM flag
UPGRADE_CMD="iobroker upgrade all"
if [[ "$AUTO_CONFIRM" == true ]]; then
    UPGRADE_CMD="iobroker upgrade all -y"
fi

if ! $UPGRADE_CMD; then
    printf '%b\n' "${RED}Error: Failed to install ioBroker updates.${NC}"
    exit 1
fi

printf '%b\n' "${GREEN}Done.${NC}"
echo ""

# 4. Check if a reboot is required (skipped in Docker containers)
if [[ "$IS_CONTAINER" == false ]]; then
    printf '%b\n\n' "${YELLOW}4. Checking reboot requirements...${NC}"
    reboot_check
    echo ""
fi
