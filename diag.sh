#!/bin/bash
# iobroker diagnostics

# License: MIT
#
# Copyright (c) 2026 Thomas Braun

# Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the “Software”), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED “AS IS”, WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

SKRIPTV="2026-12-21" #version of this script

# written to help getting information about the environment the ioBroker installation is running in

## --help
# Function to display the help text
show_help() {
    cat <<EOF
ioBroker Diagnose-Skript - Hilfe

Verwendung: $0 [OPTIONEN]

Optionen:
  --help            Zeigt diese Hilfe an.
  --de              Ausgabe auf Deutsch (teilweise).
  --unmask          Zeigt maskierte Ausgaben im Klartext an.
  --summary / -s    Zeigt eine kurze Zusammenfassung der wichtigsten Informationen.
  --short / -s      Alias für --summary.
  --kurz / -k       Alias für --summary.
  --zusammenfassung Alias für --summary (deutsch).

Beispiele:
  $0 --de              # Deutsche Ausgabe
  $0 --unmask          # Unmaskierte Ausgabe
  $0 --summary         # Kurze Zusammenfassung
  $0 --help            # Diese Hilfe anzeigen

Hinweis: Für eine vollständige Diagnose sollten keine Optionen außer --de oder --unmask verwendet werden.
EOF
}

# Check whether --help was passed
if [[ "$*" == *"--help"* ]]; then
    show_help
    exit 0
fi

DOCKER=/opt/scripts/.docker_config/.thisisdocker
#if [[ -f "/opt/scripts/.docker_config/.thisisdocker" ]]
if [[ $(id -u) -eq 0 ]] && [[ ! -f "$DOCKER" ]]; then
    # Hard stop, not a warning: every iob call below goes through the wrapper, which
    # refuses to run as root. The queries would return nothing and the report would look
    # complete while missing versions, instances and counts.
    printf "This script cannot run as root.\n\n"
    printf "It queries ioBroker through the iob command, which refuses to run as root,\n"
    printf "so the report would silently come out empty.\n\n"
    printf "Run it as a normal user that is a member of the iobroker group:\n"
    printf "  iob diag\n"
    exit 1
fi
clear
if [[ "$*" =~ --de ]]; then SKRPTLANG="--de"; fi
if [[ "$SKRPTLANG" == "--de" ]]; then
    echo "*** iob diag startet, bitte etwas warten ***"
else
    echo "*** iob diag is starting up, please wait ***"
fi

if ! command -v distro-info >/dev/null; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        if command -v apt-get >/dev/null; then
            echo "iob diag muss aktualisiert werden. Bitte dazu zunächst 'iobroker fix' ausführen."
        else
            echo "iob diag muss aktualisiert werden. Bitte das Paket 'distro-info' nachinstallieren."
        fi
    else
        if command -v apt-get >/dev/null; then
            echo "iob diag needs to be updated. Please execute 'iobroker fix' first."
        else
            echo "iob diag needs to be updated. Please manually install package 'distro-info'"
        fi
    fi
fi

# Color definitions
GREEN=$(printf '\033[0;32m')
RED=$(printf '\033[0;31m')
YELLOW=$(printf '\033[1;33m')
NC=$(printf '\033[0m') # No Color
HEADLINE='\033[34;107m'

# VARIABLES
export LC_ALL=C
#NODE_MAJOR=22           this is the recommended major nodejs version for ioBroker, please adjust accordingly if the recommendation changes
MASKED=""
if [[ "$*" =~ --unmask ]]; then MASKED="unmasked"; fi
SUMMARY=""
if [[ "$*" =~ (--summary|--short|--zusammenfassung|--kurz|-s|-k) ]]; then SUMMARY="summary"; fi
ARCH=$(getconf LONG_BIT)
HOST=$(uname -n)
ID_LIKE=$(awk -F= '$1=="ID_LIKE" { print $2 ;}' /usr/lib/os-release | xargs)
NODERECOM=$(iobroker state getValue system.host."$HOST".versions.nodeNewestNext) #recommended node version
NPMRECOM=$(iobroker state getValue system.host."$HOST".versions.npmNewestNext)   #recommended npm version
#NODEUSED=$(iobroker state getValue system.host."$HOST".versions.nodeCurrent);      #current node version in use
#NPMUSED=$(iobroker state getValue system.host."$HOST".versions.npmCurrent);        #current npm version in use
APT=0
INSTENV=0
INSTENV2=0
SYSTDDVIRT=""
NODENOTCORR=0
IOBLISTINST=$(iobroker list instances)
NPMLS=$(cd /opt/iobroker && npm ls -a)

# Determine the installation date: fallback chain with annotation of the method used
get_install_info() {
    # 1) Birth time of the root inode (epoch seconds; "-", "0" or empty = not available)
    local btime
    btime=$(stat -c %W / 2>/dev/null)
    [[ "$btime" =~ ^[0-9]+$ && "$btime" -gt 0 ]] && {
        echo "$btime birthtime"
        return
    }

    # 2) Arch-based systems: first pacman.log entry ≈ installation date
    local first_log ts
    first_log=$(head -n1 /var/log/pacman.log 2>/dev/null)
    if [[ "$first_log" =~ ^\[([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:+-]+)\] ]]; then
        ts=$(date -d "${BASH_REMATCH[1]}" +%s 2>/dev/null)
        [[ -n "$ts" ]] && {
            echo "$ts pacmanlog"
            return
        }
    fi

    # 2b) Debian-based systems: first entry of the oldest dpkg.log ≈ installation date
    local dpkg_oldest first_line
    dpkg_oldest=$(find /var/log -maxdepth 1 -name 'dpkg.log*' | sort -V | tail -n1)
    if [[ -n "$dpkg_oldest" ]]; then
        first_line=$(zcat -f "$dpkg_oldest" 2>/dev/null | head -n1)
        if [[ "$first_line" =~ ^([0-9]{4}-[0-9]{2}-[0-9]{2}[[:space:]][0-9]{2}:[0-9]{2}:[0-9]{2}) ]]; then
            ts=$(date -d "${BASH_REMATCH[1]}" +%s 2>/dev/null)
            [[ -n "$ts" ]] && {
                echo "$ts dpkglog"
                return
            }
        fi
    fi

    # 3) Oldest file in /etc (birth time), also works on copied systems
    local oldest
    oldest=$(stat -c '%W %n' /etc/* 2>/dev/null | awk '$1>0' | sort -n | head -n1 | cut -d' ' -f1)
    [[ -n "$oldest" ]] && {
        echo "$oldest etc-birthtime"
        return
    }

    # 4) Last resort: mtime of / - unreliable, therefore only the final fallback
    local mtime_root
    mtime_root=$(stat -c %Y / 2>/dev/null)
    [[ "$mtime_root" =~ ^[0-9]+$ && "$mtime_root" -gt 0 ]] && echo "$mtime_root root-mtime"
}

IFS=' ' read -r install_timestamp install_method < <(get_install_info)

if [[ -n "${install_timestamp:-}" ]]; then
    current_timestamp=$(date +%s)
    days_since_install=$(((current_timestamp - install_timestamp) / 86400))
else
    install_timestamp=""
    install_method=""
    days_since_install=-1
fi

CODENAME=$(grep -oP 'VERSION_CODENAME=\K.*' /usr/lib/os-release && echo "$VERSION_CODENAME")

# Check whether distro-info is available (contains ubuntu-distro-info and debian-distro-info)
DISTRO_INFO_AVAILABLE=false
if command -v ubuntu-distro-info >/dev/null 2>&1 || command -v debian-distro-info >/dev/null 2>&1; then
    DISTRO_INFO_AVAILABLE=true
    # Ubuntu
    mapfile -t UBUSUP < <(ubuntu-distro-info --supported 2>/dev/null)
    mapfile -t UBULTS < <(ubuntu-distro-info --lts 2>/dev/null)
    mapfile -t EOLUBU < <(ubuntu-distro-info --unsupported 2>/dev/null)
    # Debian
    mapfile -t EOLDEB < <(debian-distro-info --unsupported 2>/dev/null)
    mapfile -t DEBSTABLE < <(debian-distro-info --stable 2>/dev/null)
    mapfile -t OLDSTABLE < <(debian-distro-info --oldstable 2>/dev/null)
    mapfile -t TESTING < <(debian-distro-info --testing 2>/dev/null)
    # All
    mapfile -t ALLRELEASES < <(
        debian-distro-info --all 2>/dev/null
        ubuntu-distro-info --all 2>/dev/null
    )
    # Check whether CODENAME is set and contained in ALLRELEASES, write the message to RELEASESTATUS
    if [[ "$SKRPTLANG" == "--de" ]]; then
        if [ -z "${CODENAME:-}" ]; then
            RELEASESTATUS+="Unbenannte Veröffentlichung - Bitte den Status selber prüfen"
        else
            if ! printf '%s\n' "${ALLRELEASES[@]}" | grep -Fxq -- "$CODENAME"; then
                RELEASESTATUS+="Veröffentlichung '$CODENAME' ist nicht bekannt - Bitte den Status selber prüfen"
            fi
        fi
    else
        if [ -z "${CODENAME:-}" ]; then
            RELEASESTATUS+="Unnamed Release - Please check support status yourself"
        else
            if ! printf '%s\n' "${ALLRELEASES[@]}" | grep -Fxq -- "$CODENAME"; then
                RELEASESTATUS+="Release  '$CODENAME' is unknown - Please check support status yourself"
            fi
        fi
    fi

fi

# Warning if distro-info is missing
if [[ "$DISTRO_INFO_AVAILABLE" == false ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        echo -e "\n${YELLOW}WARNUNG: Das Paket 'distro-info' ist nicht installiert.${NC}"
        echo "Die Lebenszyklus-Prüfung des Betriebssystems wird übersprungen."
        echo "Installiere es manuell mit:"
        echo "  sudo apt-get update && sudo apt-get install distro-info"
    else
        echo -e "\n${YELLOW}WARNING: The 'distro-info' package is not installed.${NC}"
        echo "OS lifecycle checks will be skipped."
        echo "Install it manually with:"
        echo "  sudo apt-get update && sudo apt-get install distro-info"
    fi
    UNKNOWNRELEASE=1 # skip the check
fi

clear
if [[ "$SKRPTLANG" == "--de" ]]; then
    echo ""
    printf "\033[34;107m*** ioBroker Diagnose ***\033[0m"
    echo ""
    echo "Das Fenster des Terminalprogramms (puTTY) bitte so groß wie möglich ziehen oder den Vollbildmodus verwenden."
    echo ""
    echo "Die nachfolgenden Prüfungen liefern Hinweise zu etwaigen Fehlern, bitte im Forum hochladen:"
    echo ""
    echo "https://forum.iobroker.net"
    echo ""
    echo "Bitte die vollständige Ausgabe, einschließlich der \`\`\` Zeichen am Anfang und am Ende markieren und kopieren."
    echo "Es hilft beim helfen!"
    if [[ "$MASKED" != "unmasked" ]]; then
        echo ""
        echo "******************************************************************************************************"
        echo "* Einige Testergebnisse sind maskiert. Um alle Ausgaben zu sehen bitte 'iob diag --unmask' aufrufen. *"
        echo "******************************************************************************************************"
        echo ""
    fi
    # read -p "Press <Enter> to continue";
    printf "\nBitte eine Taste drücken"
    read -r -n 1 -s
    clear
    echo ""
else
    echo ""
    printf "\033[34;107m*** ioBroker Diagnosis ***\033[0m"
    echo ""
    echo "Please stretch the window of your terminal programm (puTTY) as wide as possible or switch to full screen"
    echo ""
    echo "The following checks may give hints to potential malconfigurations or errors, please post them in our forum:"
    echo ""
    echo "https://forum.iobroker.net"
    echo ""
    echo "Just copy and paste the Summary Page, including the \`\`\` characters at start and end."
    echo "It helps us to help you!"
    if [[ "$MASKED" != "unmasked" ]]; then
        echo ""
        echo "**************************************************************************"
        echo "* Some output is masked. For full results please use 'iob diag --unmask' *"
        echo "**************************************************************************"
    fi
    printf "\nPress any key to continue"
    read -r -n 1 -s
    clear
    echo ""
fi

if [[ "$SKRPTLANG" == "--de" ]]; then
    printf "%b%s%b" "$YELLOW" "========== Langfassung ab hier markieren und kopieren ===========" "$NC"
    printf "\n\n%s" '```bash'
    printf "\n%s%s" "Script v." "$SKRIPTV"
    printf "\n\n%b%s%b" "$HEADLINE" "*** GRUNDSYSTEM ***" "$NC"
else
    printf "%b%s%b" "$YELLOW" "========== Start marking the full check here ===========" "$NC"
    printf "\n\n%s" '```bash'
    printf "\n%s%s" "Script v." "$SKRIPTV"
    printf "\n\n%b%s%b" "$HEADLINE" "*** BASE SYSTEM ***" "$NC"
fi

if [ -f "$DOCKER" ]; then
    printf "\n%s%s" "Hardware Vendor : " "$(cat /sys/devices/virtual/dmi/id/sys_vendor)"
    printf "\n%s%s" "Kernel          : " "$(uname -m)"
    printf "\n%s%d%s\n" "Userland        : " "$(getconf LONG_BIT)" "bit"
    printf "\n%s%s\n" "Docker          : " "$(cat /opt/scripts/.docker_config/.thisisdocker)"
else
    PRETTY_NAME=$(grep -oP 'PRETTY_NAME="\K[^\"]*' /usr/lib/os-release)
    printf "\n%s%s\n" "Operating System: " "$PRETTY_NAME"
    hostnamectl | grep -v 'Machine\|Boot\|Operating'
    ID_LIKE=$(grep -oP 'ID_LIKE=\K.*' /usr/lib/os-release)
    printf "%s%s\n\n" "OS is similar to: " "$ID_LIKE"
    grep -i model /proc/cpuinfo | tail -1
    printf "\n%s\n" "Docker          : false"
fi

if [[ -f "$DOCKER" ]]; then
    SYSTDDVIRT="Docker"
else
    SYSTDDVIRT=$(systemd-detect-virt 2>/dev/null || echo "Unknown")
fi
printf "%s%s\n" "Virtualization  : " "$SYSTDDVIRT"
printf "\n%s%s" "Kernel          : " "$(uname -m)"
printf "\n%s%s%s\n" "Userland        : " "$(getconf LONG_BIT)" "bit"

if [[ -n "$install_timestamp" ]] && ((days_since_install >= 0 && days_since_install < 36525)); then # 100 Jahre als Obergrenze
    if [[ "$SKRPTLANG" == "--de" ]]; then
        case "$install_method" in
        pacmanlog) note=" (ermittelt über pacman.log)" ;;
        dpkglog) note=" (ermittelt über dpkg-Log)" ;;
        etc-birthtime) note=" (geschätzt: älteste Datei in /etc)" ;;
        root-mtime) note=" (grobe Schätzung: mtime von /)" ;;
        *) note="" ;;
        esac
        if [[ "$install_method" == "dpkglog" ]]; then
            INSTALL_STATUS="Das System wurde vor mindestens $days_since_install Tagen installiert (am oder vor dem $(date -d "@$install_timestamp" +%d.%m.%Y))$note."
        else
            INSTALL_STATUS="Das System wurde vor $days_since_install Tagen installiert (am $(date -d "@$install_timestamp" +%d.%m.%Y))$note."
        fi
    else
        case "$install_method" in
        pacmanlog) note=" (determined via pacman.log)" ;;
        dpkglog) note=" (determined via dpkg log)" ;;
        etc-birthtime) note=" (estimated: oldest file in /etc)" ;;
        root-mtime) note=" (rough estimate: mtime of /)" ;;
        *) note="" ;;
        esac
        if [[ "$install_method" == "dpkglog" ]]; then
            INSTALL_STATUS="System was installed at least $days_since_install days ago (on or before $(date -d "@$install_timestamp" +%Y-%m-%d))$note."
        else
            INSTALL_STATUS="System was installed $days_since_install days ago (on $(date -d "@$install_timestamp" +%Y-%m-%d))$note."
        fi
    fi
elif [[ -z "$install_timestamp" ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        INSTALL_STATUS="Installationsdatum konnte nicht ermittelt werden."
    else
        INSTALL_STATUS="Installation date could not be determined."
    fi
else
    if [[ "$SKRPTLANG" == "--de" ]]; then
        INSTALL_STATUS="Installationsdatum unklar: Methode '$install_method' lieferte einen unplausiblen Wert ($days_since_install Tage)."
    else
        INSTALL_STATUS="Installation date unclear: method '$install_method' returned an implausible value ($days_since_install days)."
    fi
fi

printf "\n%s\n" "$INSTALL_STATUS"

check_architecture() {
    if ((ARCH == 32)); then
        printf "\n\e[1;33mOutdated 32Bit architecture detected. Only a pure 64Bit-System will be supported in the future. You will have to reinstall your operating system with full 64Bit support or upgrade to more modern hardware soon.\e[0m"
    fi
}

# Check whether the hostname is a valid RFC 952 / RFC 1123 hostname.
# LDH rule: letters, digits and hyphens only; a label must not start or end
# with a hyphen and must not be longer than 63 characters. An '_' (frequently
# found in Docker installations or manually set names) is NOT allowed and can
# break e.g. TLS certificate generation (ERR_SSL_SERVER_CERT_BAD_FORMAT).
check_hostname() {
    local hn="${HOST%.}" label valid=1
    if [[ -z "$hn" ]]; then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "\n%b%s%b\n" "$YELLOW" "Der Hostname ist leer und sollte auf einen gültigen Namen gesetzt werden (RFC 952 / RFC 1123)." "$NC"
        else
            printf "\n%b%s%b\n" "$YELLOW" "Hostname is empty and should be set to a valid name (RFC 952 / RFC 1123)." "$NC"
        fi
        return
    fi
    local IFS=.
    for label in $hn; do
        [[ "$label" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]] || valid=0
    done
    if ((valid == 1)); then
        return # silently OK
    fi
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%b%s%b\n" "$RED" "Der Hostname '$HOST' ist nicht RFC 952 / RFC 1123 konform (erlaubt: Buchstaben, Ziffern und '-', kein '-' am Label-Anfang/-Ende, max. 63 Zeichen je Label)." "$NC"
        printf "%s\n" "Nicht standardkonforme Hostnamen (häufig mit '_' in Docker-Installationen) verursachen z. B. Probleme mit TLS-Zertifikaten (ERR_SSL_SERVER_CERT_BAD_FORMAT)."
        printf "%s\n" "Bitte den Hostnamen anpassen (native: 'sudo hostnamectl set-hostname <name>' / Docker: 'hostname:' in der Compose bzw. '--hostname' beim 'docker run'; Container danach neu erstellen)."
    else
        printf "\n%b%s%b\n" "$RED" "The hostname '$HOST' is not RFC 952 / RFC 1123 compliant (allowed: letters, digits and '-', no leading/trailing '-', max. 63 characters per label)." "$NC"
        printf "%s\n" "Non-compliant hostnames (frequently containing '_' in Docker installations) cause e.g. TLS certificate issues (ERR_SSL_SERVER_CERT_BAD_FORMAT)."
        printf "%s\n" "Please change the hostname (native: 'sudo hostnamectl set-hostname <name>' / Docker: 'hostname:' in compose or '--hostname' with 'docker run'; recreate the container afterwards)."
    fi
}

# Check whether the hostname can be resolved locally. An unresolvable hostname
# breaks e.g. 'sudo' ("unable to resolve host ...") and several TLS checks.
check_hosts() {
    [[ -z "$HOST" ]] && return
    local resolved
    if command -v getent >/dev/null 2>&1; then
        resolved=$(getent hosts "$HOST")
    else
        resolved=$(grep -w -- "$HOST" /etc/hosts 2>/dev/null)
    fi
    [[ -n "$resolved" ]] && return
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%b%s%b\n" "$RED" "Der Hostname '$HOST' ist lokal nicht auflösbar. Das führt z. B. zu 'sudo: unable to resolve host'." "$NC"
        printf "%s\n" "Bitte den Hostnamen in /etc/hosts eintragen (Debian-Konvention: '127.0.1.1 $HOST', alternativ '127.0.0.1 $HOST')."
    else
        printf "\n%b%s%b\n" "$RED" "The hostname '$HOST' cannot be resolved locally. This leads to e.g. 'sudo: unable to resolve host'." "$NC"
        printf "%s\n" "Please add the hostname to /etc/hosts (Debian convention: '127.0.1.1 $HOST', alternatively '127.0.0.1 $HOST')."
    fi
}

# Warn when no FQDN can be determined at all, because sudo, TLS and mail rely
# on it. (A total-length check is unnecessary here: 'uname -n' is limited to
# 64 bytes by the kernel, so the RFC 1123 limit of 253 characters cannot be
# exceeded anyway.)
check_fqdn() {
    local hn="${HOST%.}"
    [[ -z "$hn" ]] && return
    if ! hostname -f >/dev/null 2>&1; then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "\n%b%s%b\n" "$YELLOW" "Der Hostname kann nicht zu einem vollqualifizierten Domänennamen (FQDN) aufgelöst werden. Bitte /etc/hosts prüfen." "$NC"
        else
            printf "\n%b%s%b\n" "$YELLOW" "The hostname cannot be resolved to a fully qualified domain name (FQDN). Please check /etc/hosts." "$NC"
        fi
    fi
}

# Check whether the locale referenced in /etc/default/locale is generated.
# A missing locale causes e.g. 'perl: warning: Setting locale failed' and npm
# installation errors.
check_locale() {
    [[ -f /etc/default/locale ]] || return
    local lang short
    lang=$(grep -oP '^LANG="?\K[^"]*' /etc/default/locale)
    [[ -z "$lang" || "$lang" == "C" || "$lang" == "C.UTF-8" ]] && return
    short="${lang%%.*}"
    short="${short,,}"
    if ! locale -a 2>/dev/null | awk -F. '{ print tolower($1) }' | grep -qxF -- "$short"; then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "\n%b%s%b\n" "$RED" "Die Locale '$lang' ist in /etc/default/locale gesetzt, aber nicht generiert ('perl: warning: Setting locale failed')." "$NC"
            printf "%s\n" "Bitte die Locale generieren ('sudo dpkg-reconfigure locales' bzw. 'sudo locale-gen') oder per 'iobroker fix' setzen lassen."
        else
            printf "\n%b%s%b\n" "$RED" "The locale '$lang' is set in /etc/default/locale but not generated ('perl: warning: Setting locale failed')." "$NC"
            printf "%s\n" "Please generate the locale ('sudo dpkg-reconfigure locales' or 'sudo locale-gen') or set it via 'iobroker fix'."
        fi
    fi
}

# Check the ioBroker installation path for special characters (umlauts,
# spaces, ...). They break adapter installations and npm. The path is
# resolved from the iobroker command: the installer links it into the bin
# path as a symlink to $IOB_DIR/iobroker (installer.sh: ln -sfn), so
# readlink -f resolves to the real installation directory. This also works
# when the js-controller is not running, and the process working directory
# cannot be used instead: the systemd unit has no WorkingDirectory, so the
# controller would run with cwd=/.
check_path() {
    local iob iobdir
    iob=$(command -v iobroker 2>/dev/null || command -v iob 2>/dev/null)
    [[ -z "$iob" ]] && return
    iobdir=$(dirname "$(readlink -f "$iob")")
    if [[ ! "$iobdir" =~ ^[A-Za-z0-9/._-]+$ ]]; then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "\n%b%s%b\n" "$RED" "Der ioBroker-Installationspfad '$iobdir' enthält Sonderzeichen (Umlaute, Leerzeichen o. ä.). Das kann Adapter-Installationen und npm stören." "$NC"
        else
            printf "\n%b%s%b\n" "$RED" "The ioBroker installation path '$iobdir' contains special characters (umlauts, spaces etc.). This can break adapter installations and npm." "$NC"
        fi
    elif [[ "$iobdir" != /opt/iobroker* ]]; then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "\n%b%s%b\n" "$YELLOW" "ioBroker ist nicht unter /opt/iobroker installiert (gefunden: '$iobdir'). Abweichende Pfade sind nicht die getestete Standardkonfiguration." "$NC"
        else
            printf "\n%b%s%b\n" "$YELLOW" "ioBroker is not installed under /opt/iobroker (found: '$iobdir'). Non-standard paths are not the tested default configuration." "$NC"
        fi
    fi
}

# Check whether the system clock is synchronized (NTP). A drifting clock
# breaks TLS handshakes, token validations and schedules.
check_ntp() {
    [[ -f "$DOCKER" ]] && return # a container shares the host clock
    command -v timedatectl >/dev/null 2>&1 || return
    [[ $(ps -p 1 -o comm=) == "systemd" ]] || return
    if [[ $(timedatectl show -p NTPSynchronized --value 2>/dev/null) == "no" ]]; then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "\n%b%s%b\n" "$YELLOW" "Die Systemzeit ist nicht synchronisiert (kein NTP). Das kann TLS-Verbindungen, Token-Prüfungen und Zeitpläne stören. Kurz nach einem Neustart ist das temporär normal." "$NC"
            printf "%s\n" "Bitte Zeitsynchronisierung aktivieren, z. B. mit 'sudo timedatectl set-ntp true'."
        else
            printf "\n%b%s%b\n" "$YELLOW" "The system clock is not synchronized (no NTP). This can break TLS connections, token validations and schedules. Right after a reboot this is temporarily normal." "$NC"
            printf "%s\n" "Please enable time synchronization, e.g. with 'sudo timedatectl set-ntp true'."
        fi
    fi
}

# Check whether the usernames follow the Debian/POSIX conventions (useradd(8)):
# lowercase letters, digits, hyphens and underscores, must start with a
# lowercase letter or underscore, max. 32 characters. Unlike in hostnames an
# '_' is allowed here; capital letters and umlauts however regularly break
# scripts and 'sudo -u' handling.
check_username() {
    local users=("$(whoami)") u
    [[ -n "${IOUSER:-}" ]] && users+=("$IOUSER")
    for u in "${users[@]}"; do
        if [[ ! "$u" =~ ^[a-z_][a-z0-9_-]{0,31}[$]?$ ]]; then
            if [[ "$SKRPTLANG" == "--de" ]]; then
                printf "\n%b%s%b\n" "$YELLOW" "Der Benutzername '$u' entspricht nicht den üblichen Konventionen (Kleinbuchstaben, Ziffern, '-' und '_', kein Großbuchstabe am Anfang, max. 32 Zeichen). Großbuchstaben und Umlaute im Benutzernamen verursachen regelmäßig Probleme in Skripten und bei 'sudo -u'." "$NC"
            else
                printf "\n%b%s%b\n" "$YELLOW" "The username '$u' does not follow the usual conventions (lowercase letters, digits, '-' and '_', no leading capital letter, max. 32 characters). Capital letters and umlauts in usernames regularly cause issues in scripts and with 'sudo -u'." "$NC"
            fi
        fi
    done
}

check_architecture

check_hostname

check_hosts

check_fqdn

check_locale

check_path

check_ntp

printf "\n%s\n" "Systemuptime and Load:"
uptime
printf "%s%s\n" "CPU threads     : " "$(grep -c processor /proc/cpuinfo)"

# Get the CPU temperature (vcgencmd on Raspberry Pi, otherwise thermal_zone)
CPU_TEMP=""
if command -v vcgencmd >/dev/null 2>&1; then
    CPU_TEMP=$(vcgencmd measure_temp 2>/dev/null | sed "s/temp=//;s/'C//")
elif [[ -r /sys/class/thermal/thermal_zone0/temp ]]; then
    CPUTMPRAW=$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null)
    if [[ "$CPUTMPRAW" =~ ^[0-9]+$ ]]; then
        CPU_TEMP=$((CPUTMPRAW / 1000))
    fi
fi
if [[ "$CPU_TEMP" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    TEMPCAT=$(awk -v t="$CPU_TEMP" 'BEGIN{print (t>=80)?"crit":(t>=70)?"warn":"ok"}')
    case "$TEMPCAT" in
    crit)
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "%b%s%s%s°C%s\n" "$RED" "CPU-Temperatur   : " "$CPU_TEMP" " - KRITISCH, Kühlung/Lüftung prüfen!" "$NC"
        else
            printf "%b%s%s%s°C%s\n" "$RED" "CPU temperature  : " "$CPU_TEMP" " - CRITICAL, cooling/airflow check required!" "$NC"
        fi
        ;;
    warn)
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "%b%s%s%s°C%s\n" "$YELLOW" "CPU-Temperatur   : " "$CPU_TEMP" " - erhöht, bitte im Auge behalten" "$NC"
        else
            printf "%b%s%s%s°C%s\n" "$YELLOW" "CPU temperature  : " "$CPU_TEMP" " - elevated, keep an eye on it" "$NC"
        fi
        ;;
    *)
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "%s%s°C\n" "CPU-Temperatur   : " "$CPU_TEMP"
        else
            printf "%s%s°C\n" "CPU temperature  : " "$CPU_TEMP"
        fi
        ;;
    esac
fi

# Root filesystem: SD card? Plus a brief SMART summary if smartctl is available
ROOTONSD=0
if [ ! -f "$DOCKER" ]; then
    ROOTSRC=$(findmnt -no SOURCE / 2>/dev/null)
    ROOTPK=$(lsblk -no PKNAME "$ROOTSRC" 2>/dev/null | tail -n1)
    if [[ -n "$ROOTPK" ]]; then
        if [[ "$ROOTPK" == mmcblk* ]]; then
            ROOTONSD=1
            if [[ "$SKRPTLANG" == "--de" ]]; then
                printf "%b%s%s%s%b\n" "$RED" "Das Root-Dateisystem (" "$ROOTSRC" ") liegt auf einer SD-KARTE. SD-Karten nutzen sich ab und sind die häufigste Fehlerursache auf Raspberry Pi. Eine Migration auf eine SSD wird empfohlen." "$NC"
            else
                printf "%b%s%s%s%b\n" "$RED" "The root filesystem (" "$ROOTSRC" ") is on an SD CARD. SD cards wear out and are the most common cause of failure on Raspberry Pi. Consider migrating to an SSD." "$NC"
            fi
        else
            if [[ "$SKRPTLANG" == "--de" ]]; then
                printf "%b%s%s%s%b\n" "$GREEN" "Das Root-Dateisystem liegt nicht auf einer SD-Karte (Gerät: " "$ROOTPK" ")." "$NC"
            else
                printf "%b%s%s%s%b\n" "$GREEN" "The root filesystem is not on an SD card (device: " "$ROOTPK" ")." "$NC"
            fi
        fi
        if command -v smartctl >/dev/null 2>&1; then
            if command -v timeout >/dev/null 2>&1; then
                SMARTRUN=$(timeout 10 sudo -n smartctl -H -A "/dev/$ROOTPK" 2>/dev/null)
            else
                SMARTRUN=$(sudo -n smartctl -H -A "/dev/$ROOTPK" 2>/dev/null)
            fi
            if [[ -n "$SMARTRUN" ]]; then
                SMARTHEALTH=$(grep -m1 -Ei 'overall-health|health status' <<<"$SMARTRUN" | sed 's/^ *//')
                if [[ -n "$SMARTHEALTH" ]]; then
                    if grep -qi 'FAILED' <<<"$SMARTHEALTH"; then
                        printf "%b%s%s%b\n" "$RED" "SMART: " "$SMARTHEALTH" "$NC"
                    else
                        printf "%s%s\n" "SMART: " "$SMARTHEALTH"
                    fi
                fi
                printf "%s\n" "$(grep -Ei 'Reallocated_Sector_Ct|Wear_Leveling_Count|Percentage_Used|Temperature_Cel|Composite Temperature|Media_Wearout' <<<"$SMARTRUN" | sed 's/^ *//' | head -n 4)"
            else
                if [[ "$SKRPTLANG" == "--de" ]]; then
                    printf "%s\n" "SMART-Daten konnten nicht gelesen werden (z. B. kein sudo oder USB-Bridge ohne SMART-Passthrough)."
                else
                    printf "%s\n" "SMART data could not be read (e.g. no sudo rights or USB bridge without SMART passthrough)."
                fi
            fi
        else
            if [[ "$SKRPTLANG" == "--de" ]]; then
                printf "%s\n" "smartctl ist nicht installiert, SMART-Gesundheitsdaten wurden nicht geprüft (Paket 'smartmontools')."
            else
                printf "%s\n" "smartctl is not installed, SMART health data was not checked (package 'smartmontools')."
            fi
        fi
    fi
fi

if [[ "$SKRPTLANG" == "--de" ]]; then
    printf "\n%b%s%b\n" "$HEADLINE" "*** LEBENSZYKLUS STATUS ***" "$NC"

    if ! command -v distro-info >/dev/null; then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            echo "FEHLER: Das Paket 'distro-info' ist nicht installiert. Bitte nachinstallieren:"
            echo "sudo apt update && sudo apt install distro-info"
            echo "Alternativ den 'iob fix' ausführen."
            exit 1
        fi
    fi

    for RELEASE in "${EOLDEB[@]}"; do
        if [[ -n "$RELEASE" && -n "$CODENAME" && "$RELEASE" == "$CODENAME" ]]; then
            RELEASESTATUS="\e[31mDas Debian Release '$CODENAME' hat sein Lebensende erreicht und muss JETZT auf die aktuelle stabile Veröffentlichung '${DEBSTABLE[0]}' gebracht werden!\e[0m"
            UNKNOWNRELEASE=0
            break
        fi
    done

    for RELEASE in "${DEBSTABLE[@]}"; do
        if [[ -n "$RELEASE" && -n "$CODENAME" && "$RELEASE" == "$CODENAME" ]]; then
            RELEASESTATUS="\e[32mDas Betriebssystem ist das aktuelle, stabile Debian '${DEBSTABLE[0]}'!\e[0m"
            UNKNOWNRELEASE=0
            break
        fi
    done

    # --- UBUSUP loop include (German output) ---
    for RELEASE in "${UBUSUP[@]}"; do
        if [[ -n "$RELEASE" && -n "$CODENAME" && "$RELEASE" == "$CODENAME" ]]; then
            IS_LTS=0
            for LTS in "${UBULTS[@]}"; do
                if [[ "$RELEASE" == "$LTS" ]]; then
                    RELEASESTATUS="\e[32mDas Betriebssystem ist die aktuelle Ubuntu LTS Version '${UBULTS[0]}'!\e[0m"
                    IS_LTS=1
                    break
                fi
            done
            if ((IS_LTS == 0)); then
                RELEASESTATUS="\e[1;33mDie Unterstützung für das Betriebssystem mit dem Codenamen '$CODENAME' läuft aus. Es sollte in nächster Zeit auf die aktuelle Version '${UBULTS[0]}' mit Langzeitunterstützung gebracht werden.\e[0m"
                UNKNOWNRELEASE=0
                break
            fi
        fi
    done

    for RELEASE in "${EOLUBU[@]}"; do
        if [[ -n "$RELEASE" && -n "$CODENAME" && "$RELEASE" == "$CODENAME" ]]; then
            RELEASESTATUS="\e[31mDas Ubuntu Release '$CODENAME' wird nicht mehr unterstützt und muss JETZT auf das aktuelle LTS release '${UBULTS[0]}' aktualisiert werden!\e[0m"
            UNKNOWNRELEASE=0
            break
        fi
    done

    for RELEASE in "${TESTING[@]}"; do
        if [[ -n "$RELEASE" && -n "$CODENAME" && "$RELEASE" == "$CODENAME" ]]; then
            RELEASESTATUS="\e[1;33mDas Betriebssystem mit dem Codenamen '$CODENAME' ist eine Testversion! Es sollte nur zu Testzwecken eingesetzt werden!\e[0m"
            UNKNOWNRELEASE=0
            break
        fi
    done

    for RELEASE in "${OLDSTABLE[@]}"; do
        if [[ -n "$RELEASE" && -n "$CODENAME" && "$RELEASE" == "$CODENAME" ]]; then
            RELEASESTATUS="\e[1;33mDebian '${OLDSTABLE[0]}' ist eine veraltete Version. Es sollte in nächster Zeit auf die aktuelle stabile Version '${DEBSTABLE[0]}' gebracht werden!\e[0m"
            UNKNOWNRELEASE=0
            break
        fi
    done

    if ((UNKNOWNRELEASE == 1)); then
        if [[ -z "$CODENAME" ]]; then
            RELEASESTATUS="Die Version ist unbekannt. Bitte selber prüfen ob das Release aktiv unterstützt wird."
        else
            # Check whether CODENAME appears in ALLRELEASES
            if ! printf '%s\n' "${ALLRELEASES[@]}" | grep -qxF "$CODENAME"; then
                RELEASESTATUS="Die Version $CODENAME ist unbekannt. Bitte selber prüfen ob das Release aktiv unterstützt wird."
            fi
        fi
    fi

    echo -e "$RELEASESTATUS"
    #printf "%s\n\n" "$RELEASESTATUS"

else
    printf "\n%b%s%b\n" "$HEADLINE" "*** LIFE CYCLE STATUS ***" "$NC"

    if ! command -v distro-info >/dev/null; then
        echo "ERROR: Package 'distro-info' is not installed. Please do:"
        echo "sudo apt update && sudo apt install distro-info"
        echo "Alternatively execute the 'iob fix'"
        exit 1
    fi

    for RELEASE in "${EOLDEB[@]}"; do
        if [[ -n "$RELEASE" && -n "$CODENAME" && "$RELEASE" == "$CODENAME" ]]; then
            RELEASESTATUS="\e[31mDebian Release codenamed '$CODENAME' reached its END OF LIFE and needs to be updated to the latest stable release '${DEBSTABLE[0]}' NOW!\e[0m"
            UNKNOWNRELEASE=0
            break
        fi
    done

    for RELEASE in "${DEBSTABLE[@]}"; do
        if [[ -n "$RELEASE" && -n "$CODENAME" && "$RELEASE" == "$CODENAME" ]]; then
            RELEASESTATUS="\e[32mOperating System is the current Debian stable version codenamed '${DEBSTABLE[0]}'!\e[0m"
            UNKNOWNRELEASE=0
            break
        fi
    done

    # --- Ubuntu checks (English) ---
    for RELEASE in "${EOLUBU[@]}"; do
        if [[ -n "$RELEASE" && -n "$CODENAME" && "$RELEASE" == "$CODENAME" ]]; then
            RELEASESTATUS="\e[31mUbuntu Release codenamed '$CODENAME' reached its END OF LIFE and needs to be updated to the latest LTS release '${UBULTS[0]}' NOW!\e[0m"
            UNKNOWNRELEASE=0
            break
        fi
    done

    for RELEASE in "${UBULTS[@]}"; do
        if [[ -n "$RELEASE" && -n "$CODENAME" && "$RELEASE" == "$CODENAME" ]]; then
            RELEASESTATUS="\e[32mOperating System is the current Ubuntu LTS release codenamed '${UBULTS[0]}'!\e[0m"
            UNKNOWNRELEASE=0
            break
        fi
    done

    # --- NEW: include UBUSUP as a loop ---
    for RELEASE in "${UBUSUP[@]}"; do
        if [[ -n "$RELEASE" && -n "$CODENAME" && "$RELEASE" == "$CODENAME" ]]; then
            # Check whether RELEASE is contained in UBULTS
            IS_LTS=0
            for LTS in "${UBULTS[@]}"; do
                if [[ "$RELEASE" == "$LTS" ]]; then
                    IS_LTS=1
                    break
                fi
            done
            # Only print if it is NOT an LTS version
            if ((IS_LTS == 0)); then
                RELEASESTATUS="\e[1;33mOperating System codenamed '$CODENAME' is an aging Ubuntu release! Please upgrade to the latest LTS release '${UBULTS[0]}' in due time!\e[0m"
                UNKNOWNRELEASE=0
                break
            fi
        fi
    done

    # --- Further checks (TESTING, etc.) ---
    for RELEASE in "${TESTING[@]}"; do
        if [[ -n "$RELEASE" && -n "$CODENAME" && "$RELEASE" == "$CODENAME" ]]; then
            RELEASESTATUS="\e[1;33mOperating System codenamed '$CODENAME' is a testing release! Please use it only for testing purposes!\e[0m"
            UNKNOWNRELEASE=0
            break
        fi
    done

    # --- Fallback: Unknown Release ---
    if ((UNKNOWNRELEASE == 1)); then
        if [[ -z "$CODENAME" ]]; then
            RELEASESTATUS="The version is unknown. Please check yourself if the release is actively supported."
        else
            RELEASESTATUS="The version $CODENAME is unknown. Please check yourself if the release is actively supported."
        fi
    fi

    for RELEASE in "${OLDSTABLE[@]}"; do
        if [[ -n "$RELEASE" && -n "$CODENAME" && "$RELEASE" == "$CODENAME" ]]; then
            RELEASESTATUS="\e[1;33mDebian '${OLDSTABLE[0]}' is the current oldstable version. Please upgrade to the latest stable release '${DEBSTABLE[0]}' in due time!\e[0m"
            UNKNOWNRELEASE=0
            break
        fi
    done

    if ((UNKNOWNRELEASE == 1)); then
        if [[ -z "$CODENAME" ]]; then
            RELEASESTATUS="The version is unknown. Please check yourself if the release is actively supported."
        else
            # Check whether CODENAME appears in ALLRELEASES
            if ! printf '%s\n' "${ALLRELEASES[@]}" | grep -qxF "$CODENAME"; then
                RELEASESTATUS="The version $CODENAME is unknown. Please check yourself if the release is actively supported."
            fi
        fi
    fi

    echo -e "$RELEASESTATUS"
fi

# RASPBERRY only
if [[ $(type -P "vcgencmd" 2>/dev/null) = *"/vcgencmd" ]]; then
    echo ""
    printf "\033[34;107m*** RASPBERRY THROTTLING ***\033[0m\n"

    ISSUES_MAP=(
        [0]="Under-voltage detected"
        [1]="Arm frequency capped"
        [2]="Currently throttled"
        [3]="Soft temperature limit active"
        [16]="Under-voltage has occurred"
        [17]="Arm frequency capping has occurred"
        [18]="Throttling has occurred"
        [19]="Soft temperature limit has occurred"
    )

    THROTTLED_OUTPUT=$(vcgencmd get_throttled 2>/dev/null)
    # 'vcgencmd' may print an error message instead of 'throttled=0x...', e.g. inside a
    # container or without permission to access /dev/vcio. Only a well-formed value is
    # decoded; otherwise the status is unknown and must not be reported as "no issues".
    if [[ $THROTTLED_OUTPUT =~ ^throttled=0x([0-9a-fA-F]+)$ ]]; then
        VAL=$((16#${BASH_REMATCH[1]}))

        echo "Current issues:"
        CURRENT=$((VAL & 0xF))
        if [ "$CURRENT" -eq 0 ]; then
            printf "\e[32mNo throttling issues detected.\e[0m\n"
        else
            for ((b = 0; b < 4; b++)); do
                ((CURRENT & (1 << b))) && echo "~ ${ISSUES_MAP[$b]}"
            done
        fi

        echo ""
        printf "Previously detected issues:\n"
        PAST=$(((VAL >> 16) & 0xF))
        if [ "$PAST" -eq 0 ]; then
            printf "\e[32mNo throttling issues detected.\e[0m\n"
        else
            for ((b = 0; b < 4; b++)); do
                ((PAST & (1 << b))) && echo "~ ${ISSUES_MAP[$((16 + b))]}"
            done
        fi
    else
        printf "%sThrottling status could not be read ('vcgencmd get_throttled' failed).%s\n" "$YELLOW" "$NC"
    fi
    true
fi

if [[ "$SKRPTLANG" == "--de" ]]; then
    if [[ -f "/var/run/reboot-required" ]]; then
        printf "\n%b%s%b" "$RED" "Dieses System benötigt einen NEUSTART" "$NC"
    fi
else
    if [[ -f "/var/run/reboot-required" ]]; then
        printf "\n%b%s%b" "$RED" "This system needs to be REBOOTED!" "$NC"
    fi
fi

if [[ "$SKRPTLANG" == "--de" ]]; then
    printf "\n%b%s%b\n" "$HEADLINE" "*** ZEIT UND ZEITZONEN ***" "$NC"

    if [[ -f "$DOCKER" ]]; then
        date -u
        date
        date +"%Z %z"
        cat /etc/timezone
    else
        timedatectl
    fi

    if [[ $(ps -p 1 -o comm=) == "systemd" ]] && [[ $(timedatectl show) == *Etc/UTC* ]] || [[ $(timedatectl show) == *Europe/London* ]]; then
        printf "\n%s\n" "Die gesetzte Zeitzone ist vermutlich falsch. Bitte die Zeitzone mit den Mitteln des Betriebssystems ändern oder per 'iobroker fix' setzen."
    fi
else

    printf "\n%b%s%b\n" "$HEADLINE" "*** TIME AND TIMEZONES ***" "$NC"

    if [[ -f "$DOCKER" ]]; then
        date -u
        date
        date +"%Z %z"
        cat /etc/timezone
    else
        timedatectl
    fi

    if [[ $(ps -p 1 -o comm=) == "systemd" ]]; then
        if [[ $(timedatectl show) == *Etc/UTC* ]] || [[ $(timedatectl show) == *Europe/London* ]]; then
            printf "\n%s\n" "Timezone is probably wrong. Please configure it with system admin tools or by running 'iobroker fix'"
        fi
    fi
fi

echo ""
if [[ "$SKRPTLANG" == "--de" ]]; then
    printf "\n%b%s%b" "$HEADLINE" "*** User und Gruppen ***" "$NC"
    printf "\n%s\n" "User der 'iob diag' aufgerufen hat:"
    whoami
    env | grep HOME
    #echo "GROUPS=\"$(groups)\""
    printf "GROUPS=%s\n\n" "$(groups)"
    echo "User der den 'js-controller' ausführt:"
    if pgrep -f iobroker.js-controller >/dev/null; then
        IOUSER=$(ps -o user= -p "$(pgrep -f iobroker.js-controller | head -1)")
        printf "\n%s\n" "$IOUSER"
        printf "%s%s\n" "HOME=" "$(sudo -H -u "$IOUSER" bash -c 'echo $HOME')"
        printf "%s%s" "GROUPS=" "$(sudo -u "$IOUSER" groups)"
    else
        printf "\n%b%s%b" "$RED" "js-controller läuft nicht" "$NC"
    fi

    if [[ ! -f "$DOCKER" ]] && [[ "$(whoami)" = "root" || "$(whoami)" = "iobroker" ]]; then
        # Prompt for username
        printf "\n%s\n" "Es sollte ein Standarduser angelegt werden! Dieser user kann auch mittels 'sudo' temporär root-Rechte erlangen."
        printf "%s\n" "Ein permanentes Login als root ist nicht vorgesehen."
        printf "%s" "Bitte den 'iobroker fix' ausführen oder manuell einen entsprechenden User anlegen."
    fi
else
    printf "%b%s%b" "$HEADLINE" "*** Users and Groups ***" "$NC"
    printf "\n%s\n" "User that called 'iob diag':"
    printf "%s\n" "$(whoami)"
    printf "%s%s\n" "HOME=" "$(bash -c 'echo $HOME')"
    printf "%s%s" "GROUPS=" "$(groups)"
    printf "\n\n%s" "User that is running 'js-controller':"
    if pgrep -f iobroker.js-controller >/dev/null; then
        IOUSER=$(ps -o user= -p "$(pgrep -f iobroker.js-controller | head -1)")
        printf "\n%s\n" "$IOUSER"
        printf "%s%s\n" "HOME=" "$(sudo -H -u "$IOUSER" bash -c 'echo $HOME')"
        printf "%s%s" "GROUPS=" "$(sudo -u "$IOUSER" groups)"
    else
        printf "\n%b%s%b" "$RED" "js-controller is not running" "$NC"
    fi

    if [[ $(ps -p 1 -o comm=) == "systemd" ]] && [[ "$(whoami)" = "root" || "$(whoami)" = "iobroker" ]]; then

        # Prompt for username
        printf "\n%s" "A default user should be created! This user will be enabled to temporarily switch to root via 'sudo'!"
        printf "\n%s" "A root login is not required in most Linux Distributions."
        printf "\n%s" "Run 'iobroker fix' or use the system tools to create a user."
    fi
fi

check_username

printf "\n\n%b%s%b" "$HEADLINE" "*** DISPLAY-SERVER SETUP ***" "$NC"

if [ -n "$WAYLAND_DISPLAY" ]; then
    printf "\n%s\t\t%s" "Display-Server:" "Wayland"
elif [ -n "$DISPLAY" ]; then
    printf "\n%s\t\t%s" "Display-Server:" "X11"
else
    printf "\n%s\t\t%s" "Display-Server:" "Unknown"
fi
printf "\n%s\t%s" "Display-Manager: " "$(systemctl status display-manager --no-pager 2>&1 | head -n 1 | sed 's/Unit.*could not be found\./Not found/')"
printf "\n%s\t\t%s" "Desktop:" "$DESKTOP_SESSION"
printf "\n%s\t\t%s" "Session:" "$XDG_SESSION_TYPE"

if [[ ! -f "$DOCKER" ]]; then
    printf "\nBoot Target: \t\t%s" "$(systemctl get-default)"
fi

if [[ $(ps -p 1 -o comm=) == "systemd" ]]; then
    if [[ $(systemctl get-default) == "graphical.target" ]]; then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "\n\n%b%s%b" "$YELLOW" "Das System bootet in eine graphische Oberfläche. Im Serverbetrieb wird kein GUI verwendet." "$NC"
            printf "\n%s%b" "Bitte das BootTarget auf 'multi-user.target' setzen oder 'iobroker fix' ausführen." "$NC"
        else
            printf "\n\n%b%s" "$YELLOW" "System is booting into 'graphical.target'. Usually a server is running in 'multi-user.target'."
            printf "\n%s%b" "Please set BootTarget to 'multi-user.target' or run 'iobroker fix'" "$NC"
        fi
    fi
fi

printf "\n\n%b%s%b\n" "$HEADLINE" "*** MEMORY ***" "$NC"
free -th --mega
printf "\n%s\t%d\n\n" "Active iob-Instances: " "$(grep -c '^+' <<<"$IOBLISTINST")"
vmstat -S M -s | head -n 10

# Evaluate the swap type: zram, device or no swap at all
if [[ -r /proc/swaps ]]; then
    if grep -q '^/dev/zram' /proc/swaps; then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "%b%s%b\n" "$GREEN" "Swap wird per zram bereitgestellt (komprimierter RAM-Swap)." "$NC"
        else
            printf "%b%s%b\n" "$GREEN" "Swap is provided by zram (compressed RAM swap)." "$NC"
        fi
    elif [[ $(awk 'NR>1' /proc/swaps | wc -l) -gt 0 ]]; then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "%s\n" "Swap wird über ein Laufwerk/Gerät bereitgestellt."
        else
            printf "%s\n" "Swap is provided by a disk/device."
        fi
    else
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "%b%s%b\n" "$YELLOW" "Es ist kein Swap konfiguriert. Auf speicherschwachen Systemen kann das zu Out-of-Memory-Situationen führen." "$NC"
        else
            printf "%b%s%b\n" "$YELLOW" "No swap is configured. On low-memory systems this can lead to out-of-memory situations." "$NC"
        fi
    fi
fi

# Memory usage of the ioBroker processes (RSS, top 10)
if pgrep -f iobroker.js-controller >/dev/null; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%s\n" "Speicherverbrauch der ioBroker-Prozesse (RSS, Top 10):"
    else
        printf "\n%s\n" "Memory usage of ioBroker processes (RSS, top 10):"
    fi
    ps -eo rss=,args= 2>/dev/null | awk '$2 ~ /^(io\.|iobroker)/ {sum[$2]+=$1} END {for (c in sum) printf "%10.1f MB  %s\n", sum[c]/1024, c}' | sort -rn | head -n 10
    ps -eo rss=,args= 2>/dev/null | awk '$2 ~ /^(io\.|iobroker)/ {total+=$1} END {printf "%s%.1f MB\n", "Total RSS of ioBroker processes: ", total/1024}'
fi

printf "\n%b%s%b\n" "$HEADLINE" "*** top - Table Of Processes  ***" "\033[0m"
top -b -n 1 | head -n 5

# Name the zombie processes
printf "\n%b%s%b\n" "$HEADLINE" "*** ZOMBIE PROCESSES ***" "$NC"
ZOMBIES=$(ps -eo pid=,ppid=,stat=,comm= 2>/dev/null | awk '$3 ~ /^Z/')
if [[ -n "$ZOMBIES" ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "%b%s%b\n" "$YELLOW" "Zombie-Prozesse erkannt (meist harmlos, wenn vorübergehend; ggf. den Elternprozess prüfen):" "$NC"
    else
        printf "%b%s%b\n" "$YELLOW" "Zombie processes detected (usually harmless if transient; consider checking the parent process):" "$NC"
    fi
    printf "%s\n" "$ZOMBIES"
else
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "%b%s%b\n" "$GREEN" "Keine Zombie-Prozesse erkannt." "$NC"
    else
        printf "%b%s%b\n" "$GREEN" "No zombie processes detected." "$NC"
    fi
fi

if [ ! -f "$DOCKER" ]; then
    printf "\n%b%s%b\n" "$HEADLINE" "*** FAILED SERVICES ***" "$NC"
    systemctl list-units --failed --no-pager
fi

printf "\n%b%s%b\n" "$HEADLINE" "*** DMESG CRITICAL ERRORS ***" "$NC"

if [[ $(id -u) -eq 0 ]]; then
    CRITERROR=$(dmesg --level=emerg,alert,crit -T | wc -l)
elif command -v sudo >/dev/null; then
    CRITERROR=$(sudo dmesg --level=emerg,alert,crit -T | wc -l)
else
    CRITERROR=0
    echo "WARNING: Cannot check dmesg (no sudo rights)."
fi

if ((CRITERROR > 0)); then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "%b%s%s%s\n%b%s" "$RED" "Es wurden " "$CRITERROR" " KRITISCHE FEHLER gefunden." "$NC" "Siehe 'sudo dmesg --level=emerg,alert,crit -T' für Details"
    else
        printf "%b%s%s%b\n%s" "$RED" "$CRITERROR" " CRITICAL ERRORS DETECTED!" "$NC" "Check 'sudo dmesg --level=emerg,alert,crit -T' for details"
    fi
else
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "%b%s%b" "$GREEN" "Es wurden keine kritischen Fehler gefunden" "$NC"
    else
        printf "%b%s%b" "$GREEN" "No critical errors detected" "$NC"
    fi
fi

printf "\n\n%b%s%b\n" "$HEADLINE" "*** FILESYSTEM ***" "$NC"
df -PTh
printf "\n%b%s%b\n" "$GREEN" "Messages concerning filesystems in dmesg (Last 15 lines only):" "$NC"
sudo dmesg -T | grep -Ei 'ext4|btrfs|ext2|ext3|vfat|xfs|f2fs|gfs2' | grep -Ev 'Modules linked in:|Kernel command line:|info' | tail -n 15
printf "\n%b%s%b\n" "$GREEN" "Show mounted filesystems:" "$NC"
findmnt --real

if [[ -L "/opt/iobroker/backups" ]]; then
    printf "\nbackups directory is linked to a different directory\n"
fi
printf "\n%b%s%b" "$GREEN" "Files in neuralgic directories:" "$NC"
printf "\n%b%s%b\n" "$GREEN" "/var:" "$NC"
sudo du -h /var/ | sort -rh | head -5

if [[ ! -f "$DOCKER" ]]; then
    journalctl --disk-usage
fi
printf "\n%b%s%b\n" "$GREEN" "/opt/iobroker/backups:" "$NC"
du -h /opt/iobroker/backups/ | sort -rh | head -5

# Check the freshness of the last local backup
printf "\n%b%s%b\n" "$GREEN" "Last local backup:" "$NC"
NEWESTBACKUPFILE=$(find /opt/iobroker/backups/ -type f -exec stat -c '%Y %n' {} + 2>/dev/null | sort -rn | head -n1)
if [[ -n "$NEWESTBACKUPFILE" ]]; then
    BACKUPTS=${NEWESTBACKUPFILE%% *}
    BACKUPFILE=${NEWESTBACKUPFILE#* }
    BACKUPAGE=$((($(date +%s) - BACKUPTS) / 86400))
    if ((BACKUPAGE > 7)); then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "%b%s%d%s%b\n" "$YELLOW" "Das letzte lokale Backup ist " "$BACKUPAGE" " Tage alt: $BACKUPFILE - bitte die Backup-Konfiguration prüfen!" "$NC"
        else
            printf "%b%s%d%s%b\n" "$YELLOW" "The last local backup is " "$BACKUPAGE" " days old: $BACKUPFILE - please check your backup configuration!" "$NC"
        fi
    else
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "%b%s%d%s%b\n" "$GREEN" "Das letzte lokale Backup ist " "$BACKUPAGE" " Tage alt: $BACKUPFILE" "$NC"
        else
            printf "%b%s%d%s%b\n" "$GREEN" "The last local backup is " "$BACKUPAGE" " days old: $BACKUPFILE" "$NC"
        fi
    fi
else
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "%b%s%b\n" "$YELLOW" "In /opt/iobroker/backups/ wurden keine Backup-Dateien gefunden. Falls die Backups extern (NAS, Cloud) liegen, dort verifizieren, sonst jetzt ein Backup einrichten (backitup-Adapter oder 'iobroker backup')." "$NC"
    else
        printf "%b%s%b\n" "$YELLOW" "No backup files found in /opt/iobroker/backups/. If your backups are stored externally (NAS, cloud), verify them there; otherwise set up a backup now (backitup adapter or 'iobroker backup')." "$NC"
    fi
fi

printf "\n%b%s%b\n" "$GREEN" "/opt/iobroker/iobroker-data:" "$NC"
du -h /opt/iobroker/iobroker-data/ | sort -rh | head -5
printf "\n%b%s%b\n" "$GREEN" "The five largest files in iobroker-data are:" "$NC"
find /opt/iobroker/iobroker-data -maxdepth 15 -type f -exec du -sh {} + | sort -rh | head -n 5

# history adapter: aggregate the storage usage per data point
if [[ -d /opt/iobroker/iobroker-data/history ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%b%s%b\n" "$GREEN" "History-Speicherbedarf pro Datenpunkt (Top 10, Standardpfad):" "$NC"
    else
        printf "\n%b%s%b\n" "$GREEN" "History data storage per data point (top 10, default path):" "$NC"
    fi
    HISTORYSTATS=$(find /opt/iobroker/iobroker-data/history -mindepth 2 -maxdepth 2 -type f -name 'history.*.json' -exec du -b {} + 2>/dev/null | awk '{ n=$2; sub(/^.*\//, "", n); s[n]+=$1 } END { for (f in s) printf "%10.1f MB\t%s\n", s[f]/1048576, f }' | sort -rn | head -n 10)
    if [[ -n "$HISTORYSTATS" ]]; then
        printf "%s\n" "$HISTORYSTATS" | awk -F'\t' '{printf "%-12s %s\n", $1, $2}'
    else
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "%s\n" "Keine History-Daten im Standardpfad gefunden (oder ein individueller Speicherpfad konfiguriert)."
        else
            printf "%s\n" "No history data found at the default path (or an individual storage directory is configured)."
        fi
    fi
fi

# USB devices by-id
printf "\n%b%s%b\n" "$GREEN" "USB-Devices by-id:" "$NC"
if [[ "$SKRPTLANG" == "--de" ]]; then
    printf "USB-Sticks - Vermeide direkte Links zu /dev/tty* in deinen Adapter-Einstellungen,\n"
    printf "bevorzuge immer die Links 'by-id':\n\n"
else
    printf "USB-Sticks - Avoid direct links to /dev/tty* in your adapter setups,\n"
    printf "please always prefer the links 'by-id':\n\n"
fi

# Find all USB devices by-id
SYSZIGBEEPORT=$(find /dev/serial/by-id/ -maxdepth 1 -mindepth 1 2>/dev/null)

if [[ -n "$SYSZIGBEEPORT" ]]; then
    echo "$SYSZIGBEEPORT"
else
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "Keine Geräte gefunden 'by-id'"
    else
        printf "No Devices found 'by-id'"
    fi
fi

# Check whether any ZigBee data exists at all
for d in /opt/iobroker/iobroker-data/zigbee_*; do
    if [[ -d "$d" ]]; then
        printf "\n%b%s%b" "$HEADLINE" "*** ZigBee Settings ***" "$NC"
        break
    fi
done

# masked output

if ls /opt/iobroker/iobroker-data/zigbee_*/nvbackup.json 1>/dev/null 2>&1; then
    for d in /opt/iobroker/iobroker-data/zigbee_*/nvbackup.json; do
        if [[ "$MASKED" != "unmasked" ]]; then
            printf "\n\n%s\n" "Zigbee Network Settings on your coordinator / in nvbackup are:"
            printf "\n%s" "zigbee.X"
            printf "\n%s" "Extended Pan ID:"
            printf "\n%s" "*** MASKED ***"
            printf "\n%s" "Pan ID:"
            printf "\n%s" "*** MASKED ***"
            printf "\n%s" "Channel:"
            printf "\n%s" "*** MASKED ***"
            printf "\n%s" "Network Key:"
            printf "\n%s" "*** MASKED ***"
            printf "\n\n%s\n" "To unmask the settings run 'iob diag --unmask'"
            break
        fi
    done

    for d in /opt/iobroker/iobroker-data/zigbee_*/nvbackup.json; do
        if [[ "$MASKED" = "unmasked" ]]; then

            printf "\n%s\n" "Zigbee Network Settings on your coordinator / in nvbackup are:"
            printf "\n%s%s" "zigbee." "$(printf '%s\n' "$d" | cut -c36)"
            printf "\n%s\n" "Extended Pan ID:"
            grep extended_pan_id "$d" | cut -c 23-38
            printf "%s\n" "Pan ID:"
            printf "%d" 0x"$(grep \"pan_id\" "$d" | cut -c 14-17)"
            printf "\n%s\n" "Channel:"
            grep \"channel\" "$d" | cut -c 14-15
            printf "%s\n" "Network Key:"
            grep \"key\" "$d" | cut -c 13-44
        fi
    done
else
    printf "\n%s\n" "No nvbackup.json found."
fi

########### TESTCODE ######################

# Function to shorten port paths (show last 25 characters)
shorten_port() {
    local port="$1"
    if [[ "$port" == tcp://* ]]; then
        printf "%s" "$port" # TCP connections are not shortened
    elif [[ ${#port} -gt 25 ]]; then
        printf "%s" "...${port: -25}"
    else
        printf "%s" "$port"
    fi
}

# Get actual by-id ports from the system using mapfile
SYSZIGBEEPORTS=()
while IFS= read -r -d '' port; do
    SYSZIGBEEPORTS+=("$port")
done < <(find /dev/serial/by-id/ -maxdepth 1 -mindepth 1 -print0 2>/dev/null)

# Get actual ioBroker instances
IOBLISTINST=$(iobroker list instances 2>/dev/null)

# Extract ZigBee instances with numbers (e.g., zigbee.0, zigbee.1)
instances=()
while IFS= read -r line; do
    if [[ $line =~ system\.adapter\.zigbee\.[0-9]+ ]]; then
        instances+=("$line")
    fi
done < <(echo "$IOBLISTINST" | grep -E 'system\.adapter\.zigbee\.[0-9]+')

# Function to extract configured port for a ZigBee instance
get_zigbee_port() {
    local instance="$1"
    echo "$IOBLISTINST" | grep -A1 "$instance" | grep -m1 -oP 'port: \K[^\s]+'
}

# Function to print ZigBee port status in a table format
print_zigbee_port_table() {
    local lang="$1"
    shift
    local sys_zigbee_ports=("$@")

    # Table header (language-dependent)
    if [[ "$lang" == "--de" ]]; then
        printf "\n%b%s%b\n" "$GREEN" "=== ZigBee-Port-Übersicht ===" "$NC"
        printf "%-15s %-35s %-35s %-20s\n" "Instanz" "Konfigurierter Port" "Verfügbarer by-id-Port" "Status"
        printf "%-15s %-35s %-35s %-20s\n" "-------" "-------------------" "--------------------------" "------"
    else
        printf "\n%b%s%b\n" "$GREEN" "=== ZigBee Port Overview ===" "$NC"
        printf "%-15s %-35s %-35s %-20s\n" "Instance" "Configured Port" "Available by-id Port" "Status"
        printf "%-15s %-35s %-35s %-20s\n" "--------" "----------------" "----------------------------" "------"
    fi

    for instance_line in "${instances[@]}"; do
        # Extract instance number (e.g., "0" from "system.adapter.zigbee.0")
        local instance_number
        instance_number=$(echo "$instance_line" | grep -oP 'zigbee\.\K[0-9]+')

        local configured_port
        configured_port=$(get_zigbee_port "$instance_line")

        # Skip if no port is configured
        if [[ -z "$configured_port" ]]; then
            continue
        fi

        # Shorten the configured port path
        local short_configured_port
        short_configured_port=$(shorten_port "$configured_port")

        # Check if the configured port is a TCP connection
        if [[ "$configured_port" == tcp://* ]]; then
            printf "%-15s %-35s %-35s %-20s\n" \
                "zigbee.$instance_number" \
                "$short_configured_port" \
                "-" \
                "${YELLOW}tcp${NC}"
        else
            # For serial ports, check each by-id port
            for i in "${!sys_zigbee_ports[@]}"; do
                local short_port
                short_port=$(shorten_port "${sys_zigbee_ports[$i]}")

                local status
                if [[ "$configured_port" == "${sys_zigbee_ports[$i]}" ]]; then
                    if [[ "$lang" == "--de" ]]; then
                        status="${GREEN}✓ Übereinstimmend${NC}"
                    else
                        status="${GREEN}✓ Matching${NC}"
                    fi
                else
                    if [[ "$lang" == "--de" ]]; then
                        status="${RED}✗ Nicht übereinstimmend${NC}"
                    else
                        status="${RED}✗ Not matching${NC}"
                    fi
                fi

                # Print table row for each by-id port
                if [[ $i -eq 0 ]]; then
                    printf "%-15s %-35s %-35s %-20s\n" \
                        "zigbee.$instance_number" \
                        "$short_configured_port" \
                        "$short_port" \
                        "$status"
                else
                    printf "%-15s %-35s %-35s %-20s\n" \
                        "" \
                        "" \
                        "$short_port" \
                        "$status"
                fi
            done
        fi
    done
}

# Print the table only if there are ZigBee instances
if [[ ${#instances[@]} -gt 0 ]]; then
    print_zigbee_port_table "$SKRPTLANG" "${SYSZIGBEEPORTS[@]}"
fi

############ TESTCODE END ####################

#### NODEJS-CHECK

PATHNODEJS=$(type -P nodejs)
PATHNODE=$(type -P node)
PATHNPM=$(type -P npm)
PATHNPX=$(type -P npx)
VERNODEJS=$(nodejs -v 2>/dev/null)
VERNODE=$(node -v 2>/dev/null)
VERNPM=$(npm -v 2>/dev/null)
VERNPX=$(npx -v 2>/dev/null)

check_nodejs_installation() {
    local show_messages="${1:-true}" # default: show messages

    # Collect all problems
    local problems=()

    [[ "$PATHNODEJS" != "/usr/bin/nodejs" ]] && problems+=(" nodejs path ")
    [[ "$PATHNODE" != "/usr/bin/node" ]] && problems+=(" node path ")
    [[ "$PATHNPM" != "/usr/bin/npm" ]] && problems+=(" npm path ")
    [[ "$PATHNPX" != "/usr/bin/npx" ]] && problems+=(" npx path ")
    [[ "$VERNODEJS" != "$VERNODE" ]] && problems+=(" nodejs/node version mismatch ")
    [[ "$VERNPM" != "$VERNPX" ]] && problems+=(" npm/npx version mismatch ")

    # If any problems were found
    if [[ ${#problems[@]} -gt 0 ]]; then
        if [[ "$show_messages" == "true" ]]; then
            NODENOTCORR=1
            if [[ "$SKRPTLANG" == "--de" ]]; then
                printf "\n%b%s%b" "$RED" "*** Node.js ist NICHT korrekt installiert ***" "$NC"
                printf "\n%s%s" "Probleme:" "${problems[*]}"
                printf "\n%s\n" "Führe 'iobroker nodejs-update' im Terminal aus."
            else
                printf "\n%b%s%b" "$RED" "*** Node.js is NOT correctly installed ***" "$NC"
                printf "\n%s%s" "Issues: " "${problems[*]}"
                printf "\n%s\n" "Execute 'iob nodejs-update' in your terminal."
            fi
        fi
        return 1
    else
        if [[ "$show_messages" == "true" ]]; then
            if [[ "$SKRPTLANG" == "--de" ]]; then
                printf "\n\n%b%s%b\n" "$GREEN" "✓ Node.js ist korrekt installiert" "$NC"
            else
                printf "\n\n%b%s%b\n" "$GREEN" "✓ Node.js installation is correct" "$NC"
            fi
        fi
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "\n%s%s%s%s\n\n" "Empfohlene Versionen sind zurzeit nodejs " "$NODERECOM" " und npm " "$NPMRECOM"
        else
            printf "\n%s%s%s%s\n\n" "Recommended versions are nodejs " "$NODERECOM" " and npm " "$NPMRECOM"
        fi
        return 0
    fi
}

printf "\n%b%s%b\n" "$HEADLINE" "*** NodeJS-Installation ***" "$NC"

printf "\n%s\t\t%s" "$PATHNODEJS" "$VERNODEJS"
printf "\n%s\t\t%s" "$PATHNODE" "$VERNODE"
printf "\n%s\t\t%s" "$PATHNPM" "$VERNPM"
printf "\n%s\t\t%s" "$PATHNPX" "$VERNPX"

check_nodejs_installation

# Node.js/npm: pre-release and major-version deviation detection
NODE_PRERELEASE=0
if [[ "$VERNODE" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+- ]]; then
    NODE_PRERELEASE=1
fi
NODEMAJOR=$(printf '%s' "$VERNODE" | sed 's/^v//;s/-.*//;s/\..*//')
NPMMAJOR=$(printf '%s' "$VERNPM" | sed 's/^v//;s/-.*//;s/\..*//')
RECNODEMAJOR=$(printf '%s' "$NODERECOM" | sed 's/^v//;s/-.*//;s/\..*//')
RECNPMMAJOR=$(printf '%s' "$NPMRECOM" | sed 's/^v//;s/-.*//;s/\..*//')

if ((NODE_PRERELEASE == 1)); then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "%b%s%s%s%b\n" "$RED" "*** ACHTUNG: Node.js '" "$VERNODE" "' ist eine Vorabversion (Pre-Release)! ***" "$NC"
        printf "%b%s%s%s%b\n" "$RED" "Vorabversionen erhalten keine Sicherheitsupdates und sind für den Produktivbetrieb nicht vorgesehen. Bitte die empfohlene stabile Version " "$NODERECOM" " verwenden." "$NC"
    else
        printf "%b%s%s%s%b\n" "$RED" "*** ATTENTION: Node.js '" "$VERNODE" "' is a pre-release version! ***" "$NC"
        printf "%b%s%s%s%b\n" "$RED" "Pre-release versions do not receive security updates and are not meant for production use. Please use the recommended stable version " "$NODERECOM" "." "$NC"
    fi
elif [[ -n "$RECNODEMAJOR" && -n "$NODEMAJOR" && "$NODEMAJOR" != "$RECNODEMAJOR" ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "%b%s (%s, %s)%b\n" "$YELLOW" "Die installierte Node.js-Hauptversion ($NODEMAJOR) weicht von der aktuell empfohlenen Hauptversion ab: " "$RECNODEMAJOR" "$NODERECOM" "$NC"
    else
        printf "%b%s (%s, %s)%b\n" "$YELLOW" "The installed Node.js major version ($NODEMAJOR) differs from the currently recommended major version: " "$RECNODEMAJOR" "$NODERECOM" "$NC"
    fi
fi
if [[ -n "$RECNPMMAJOR" && -n "$NPMMAJOR" && "$NPMMAJOR" != "$RECNPMMAJOR" ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "%b%s (%s, %s)%b\n" "$YELLOW" "Die installierte npm-Hauptversion ($NPMMAJOR) weicht von der aktuell empfohlenen Hauptversion ab: " "$RECNPMMAJOR" "$NPMRECOM" "$NC"
    else
        printf "%b%s (%s, %s)%b\n" "$YELLOW" "The installed npm major version ($NPMMAJOR) differs from the currently recommended major version: " "$RECNPMMAJOR" "$NPMRECOM" "$NC"
    fi
fi

# Check capabilities on the node binary (e.g. needed for BLE/raw-socket adapters)
if command -v getcap >/dev/null 2>&1 && [[ -n "$PATHNODE" ]]; then
    NODECAPS=$(getcap "$PATHNODE" 2>/dev/null)
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%s" "Capabilities auf dem Node-Binary: "
    else
        printf "\n%s" "Capabilities on node binary: "
    fi
    if [[ -n "$NODECAPS" ]]; then
        printf "%s\n" "$NODECAPS"
    else
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "%b%s%b\n" "$YELLOW" "keine gesetzt. Adapter mit Raw-Sockets (z. B. BLE) können dadurch gestört sein; 'iobroker fix' setzt sie wieder." "$NC"
        else
            printf "%b%s%b\n" "$YELLOW" "none set. Adapters using raw sockets (e.g. BLE) may be impaired by this; 'iobroker fix' restores them." "$NC"
        fi
    fi
fi

if [ -f /usr/bin/apt-cache ]; then
    apt-cache policy nodejs
fi

ANZNPMTMP=$(find /opt/iobroker/node_modules -type d -iname '.*-????????' ! -iname '.local-chromium' | wc -l)
printf "\n%b%s%b%s\n" "$GREEN" "Temp directories causing deletion problem: " "$NC" "$ANZNPMTMP"
if ((ANZNPMTMP > 0)); then
    printf "%b%s%b" "$RED" "Some problems detected, please run 'iob fix'" "$NC"
else
    printf "%b%s%b" "$GREEN" "No problems detected" "$NC"
fi

if grep -q ERR <<<"$NPMLS"; then
    printf "\n\n%b%s%b" "$GREEN" "Errors in npm tree:" "$NC"
    echo "$NPMLS" | grep ERR
    echo ""
else
    printf "\n\n%b%s%b%s" "$GREEN" "Errors in npm tree: " "$NC" "0"
    printf "\n%b%s%b" "$GREEN" "No problems detected" "$NC"
fi

### Is my nodejs vulnerable?

if [[ $NODENOTCORR -eq 0 ]]; then
    printf "\n\n%b%s%b\n" "$GREEN" "Checking for nodejs vulnerability:" "$NC"
    if ((NODE_PRERELEASE == 1)); then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "%b%s%s%s%b\n" "$YELLOW" "Vorabversion erkannt (" "$VERNODE" "). Der Vulnerability-Check unterstützt keine Vorabversionen; das Ergebnis ist damit weder positiv noch negativ aussagekräftig. Bitte eine stabile Node.js-Version einsetzen." "$NC"
        else
            printf "%b%s%s%s%b\n" "$YELLOW" "Pre-release version detected (" "$VERNODE" "). The vulnerability check does not support pre-releases; the result is neither an all-clear nor a warning. Please use a stable Node.js version." "$NC"
        fi
    else
        if [ -d "/home/iobroker" ]; then
            cd /home/iobroker || exit
            sudo -H -u iobroker npm i --silent is-my-node-vulnerable
            VULNOUT=$(sudo -H -u iobroker npx is-my-node-vulnerable 2>&1)
            EXIT_CODE=$?
        else
            cd ~ || exit
            sudo -H -u "$(whoami)" npm i --silent is-my-node-vulnerable
            VULNOUT=$(sudo -H -u "$(whoami)" npx is-my-node-vulnerable 2>&1)
            EXIT_CODE=$?
        fi

        if [[ "$VULNOUT" =~ Could\ not\ fetch\ version\ information ]]; then
            if [[ "$SKRPTLANG" == "--de" ]]; then
                printf "%b%s%b\n" "$YELLOW" "Der Vulnerability-Check konnte nicht ausgeführt werden (Versionsinformationen nicht abrufbar). Bitte später erneut prüfen." "$NC"
            else
                printf "%b%s%b\n" "$YELLOW" "The vulnerability check could not be executed (version information could not be fetched). Please check again later." "$NC"
            fi
        elif [ "$EXIT_CODE" -ne 0 ]; then
            if [[ "$SKRPTLANG" == "--de" ]]; then
                printf '%b%s%s\n' "$RED" "Sicherheitslücken in der Node.js-Version erkannt!" "$NC"
            else
                printf '%b%s%s\n' "$RED" "Vulnerabilities detected in the Node.js version!" "$NC"
            fi
            printf '%s\n' "$VULNOUT"
        else
            if [[ "$SKRPTLANG" == "--de" ]]; then
                printf '%b%s%s\n' "$GREEN" "Keine bekannten Sicherheitslücken in der Node.js-Version erkannt!" "$NC"
            else
                printf '%b%s%s\n' "$GREEN" "No known vulnerabilities detected!" "$NC"
            fi
        fi
        cd || exit
    fi
fi

check_architecture

check_hostname

check_hosts

check_fqdn

check_locale

check_path

check_ntp

printf "\n\n%b%s%b" "$HEADLINE" "*** ioBroker-Installation ***" "$NC"
printf "\n%b%s%b\n" "$GREEN" "ioBroker Status" "$NC"
iob status
printf "\n%b%s%b\n" "$GREEN" "Hosts:" "$NC"
IOBHOSTS=$(iob list hosts 2>/dev/null)
printf "%s\n" "$IOBHOSTS"

# Compare controller uptime with system uptime (restart after system boot?)
if [ ! -f "$DOCKER" ] && [[ -r /proc/uptime ]]; then
    CONTROLLERUPTIME=$(printf '%s\n' "$IOBHOSTS" | grep -o 'uptime: [0-9]*' | head -n1 | grep -o '[0-9]*')
    SYSUPTIME=$(cut -d. -f1 /proc/uptime 2>/dev/null)
    if [[ -n "${CONTROLLERUPTIME:-}" && -n "${SYSUPTIME:-}" ]] && ((SYSUPTIME - CONTROLLERUPTIME > 300)); then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "%b%s%b\n" "$YELLOW" "Die js-controller-Uptime ist deutlich kürzer als die System-Uptime: Der Controller wurde nach dem Systemboot neu gestartet (Grund prüfen, z. B. Absturz oder Update)." "$NC"
        else
            printf "%b%s%b\n" "$YELLOW" "The js-controller uptime is significantly shorter than the system uptime: the controller was restarted after the system booted (check why, e.g. crash or update)." "$NC"
        fi
    fi
fi

printf "\n%b%s%b" "$GREEN" "Core adapters versions" "$NC"
JSCONTROLLERVER=$(iob -v)
printf "\n%s\t%s" "js-controller: " "$JSCONTROLLERVER"
if [[ "$JSCONTROLLERVER" =~ ^[0-9]+\.[0-9]+\.[0-9]+- ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%b%s%s%s%b\n" "$YELLOW" "ACHTUNG: Der js-controller '" "$JSCONTROLLERVER" "' ist eine Vorab-/Nightly-Version! Solche Versionen sind nicht für den Produktivbetrieb vorgesehen." "$NC"
    else
        printf "\n%b%s%s%s%b\n" "$YELLOW" "ATTENTION: The js-controller '" "$JSCONTROLLERVER" "' is a pre-release/nightly build! Such versions are not meant for production use." "$NC"
    fi
fi
printf "\n%s\t\t%s" "admin: " "$(iob version admin)"
printf "\n%s\t%s" "javascript: " "$(iob version javascript)"

# Admin authentication status (native.auth of admin.0)
printf "\n"
ADMAUTHRESULT=$(iobroker object get system.adapter.admin.0 2>/dev/null | tr -d '[:space:]')
if grep -q '"auth":true' <<<"$ADMAUTHRESULT" 2>/dev/null; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "%b%s%b\n" "$GREEN" "Admin: Anmeldung ist erzwungen ('Login erzwingen' aktiv)." "$NC"
    else
        printf "%b%s%b\n" "$GREEN" "Admin: login is enforced ('force login' enabled)." "$NC"
    fi
elif grep -q '"auth":false' <<<"$ADMAUTHRESULT" 2>/dev/null; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "%b%s%b\n" "$YELLOW" "Admin: Anmeldung ist NICHT erzwungen - das Admin-Interface lässt sich ohne Authentifizierung öffnen. Sofern keine andere Schutzschicht (Firewall, VPN) wirkt, bitte 'Login erzwingen' aktivieren." "$NC"
    else
        printf "%b%s%b\n" "$YELLOW" "Admin: login is NOT enforced - the admin interface can be opened without authentication. Unless another security layer (firewall, VPN) is in place, please enable 'force login'." "$NC"
    fi
fi
printf '\n\n%b%s%b\t%d\n' "$GREEN" "nodejs modules from github: " "$NC" "$(grep -c 'github.com' <<<"$NPMLS")"
grep 'github.com' <<<"$(printf '\n\n%s\n' "$NPMLS")"
printf "\n\n%b%s%b\n" "$GREEN" "Adapter State" "$NC"
printf "%s\n\n" "$IOBLISTINST"
printf "%b%s%b\n" "$GREEN" "Enabled adapters with bindings" "$NC"
printf "%s" "$IOBLISTINST" | grep -E "enabled.*port"
echo ""
printf "\n%b%s%b\n" "$GREEN" "ioBroker-Repositories" "$NC"
iob repo list
printf "\n\n%b%s%b\n" "$GREEN" "Installed ioBroker-Adapters" "$NC"
iob list adapters
printf "\n\n%b%s%b\n" "$GREEN" "ioBroker-Adapter Versions and update status" "$NC"
iob update -i
printf "\n\n%b%s%b\n" "$GREEN" "Objects and States" "$NC"
echo "Please stand by - This may take a while"
IOBOBJECTS=$(iob list objects 2>/dev/null | wc -l)
printf "\n%s\t%d" "Objects: " "$IOBOBJECTS"
IOBSTATES=$(iob list states 2>/dev/null | wc -l)
printf "\n%s\t%d" "States: " "$IOBSTATES"

printf "\n\n%b%s%b\n\n" "$HEADLINE" "*** OS-Repositories and Updates ***" "$NC"
if [ -f /usr/bin/apt-get ]; then
    sudo apt-get update 1>/dev/null && sudo apt-get update
    APT=$(apt-get upgrade -s | grep -P '^\d+ upgraded' | cut -d" " -f1)

    if [[ "$SKRPTLANG" == "--de" ]]; then
        if ((APT == 0)); then
            printf "\n%b%s%d%b" "$GREEN" "Offene Systemupdates: " "$APT" "$NC"
        else
            printf "\n%b%s%d%b" "$RED" "Offene Systemupdates: " "$APT" "$NC"
        fi
    else
        if ((APT == 0)); then
            printf "\n%b%s%d%b" "$GREEN" "Pending systemupdates: " "$APT" "$NC"
        else
            printf "\n%b%s%d%b" "$RED" "Pending systemupdates: " "$APT" "$NC"
        fi
    fi
else
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%s" "Es wurde kein auf Debian basierendes System erkannt"
    else
        printf "\n%s" "No Debian-based Linux detected."
    fi
fi

printf "\n\n%b%s%b\n" "$HEADLINE" "*** Listening Ports ***" "$NC"
if command -v ss &>/dev/null; then
    sudo ss -tulp
else
    sudo netstat -tulpn
fi

# Check if malware process pawns-cli is running
if pgrep "pawns-cli" >/dev/null; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%b%s" "$RED" "WARNUNG: Der Prozess 'pawns-cli' läuft auf diesem System!"
        printf "\n%s" "Dies könnte ein Hinweis auf Malwarebefall sein."
        printf "\n%s" "Bitte überprüfen Sie das System und entfernen Sie den Prozess, falls er nicht legitim ist."
        printf "\n%s" "Schauen Sie im Ordner Global bei den Skripten nach verdächtigen Einträgen"
        printf "\n%s" "Oftmals ist ein offen im Internet stehender ioBroker die Ursache. Das System muss abgesichert neuinstalliert werden."
        printf "\n%s%b" "Ein Backup muss aus der Zeit vor dem Befall stammen." "$NC"

    else
        printf "\n%b%s" "$RED" "WARNING: The process 'pawns-cli' is running on this system!"
        printf "\n%s" "This could be an indication of malware infection."
        printf "\n%s" "Please check the system and remove the process if it is not legitimate."
        printf "\n%s" "Check the scripts in the Global folder for any suspicious entries."
        printf "\n%s" "Often, the cause is an ioBroker installation that is openly accessible on the internet. The system must be reinstalled securely."
        printf "\n%s%b" "A backup must be from before the infection." "$NC"
    fi
    count=0
    matches=()

    for file in /tmp/*; do
        if [[ -e "$file" && "$file" =~ pawns-cli ]]; then
            matches+=("$file")
            ((count++))
        fi
    done

    if [[ "$SKRPTLANG" == "--de" ]]; then
        echo "Gefundene Dateien:"
        printf '%s\n' "${matches[@]}"
        echo -e "\nAnzahl der Malware-Dateien: $count"
    else
        echo "Found files:"
        printf '%s\n' "${matches[@]}"
        echo -e "\nNumber of malware: $count"
    fi
fi

printf "\n\n%b%s%b\n" "$HEADLINE" "*** Log Analysis (available log files) ***" "$NC"

EXISTINGLOGS=()
for CURLOG in /opt/iobroker/log/iobroker.current.log /opt/iobroker/log/iobroker.????????.log /opt/iobroker/log/iobroker.????-??-??.log /opt/iobroker/log/iobroker.????-??-??.log.gz; do
    [[ -r "$CURLOG" ]] && EXISTINGLOGS+=("$CURLOG")
done
# iobroker.current.log is a symlink to the daily file -> remove the duplicates,
# otherwise every line would be counted twice
mapfile -t EXISTINGLOGS < <(printf '%s\n' "${EXISTINGLOGS[@]}" | xargs -r readlink -f -- | sort -u)

# ioBroker log files carry ANSI color codes around the severity level by default
# (js-controller enables winston-colorize by default) and additionally
# possibly binary garbage (NUL bytes) from individual adapters.
# - strip ANSI codes, otherwise the patterns (' - error: ') do not match
# - grep -a still processes lines containing NUL bytes as text
#
# The complete log data is read, decompressed and ANSI-filtered once into
# a temporary file; all analyses only access that file from now on. Previously
# the data (including the .gz archives) was read and decompressed again for every
# single analysis (performance hint from the review of #792).
#
# The snapshot only keeps the lines the analyses actually need (' - error: ',
# ' - warn: ', 'started with pid', 'restart loop detected' and lines containing
# NUL bytes). Info/debug lines make up the bulk of the data, so the snapshot
# shrinks to a fraction of the decompressed history and stays small enough
# even on Debian 13, where /tmp is a tmpfs by default. NOTE: a later analysis
# requiring other lines must extend the filter pattern. grep -P is required
# anyway for the NUL byte check of the snapshot.
# If the snapshot cannot be written completely (e.g. a full tmpfs), it is
# removed immediately and the analysis is skipped instead of silently reporting
# truncated counts: grep exits 1 when no line matches at all (not an error)
# and 2 when the write fails.
ESEQ=$(printf '\033')

TMPLOG=""
LOGWRITEOK=0
if ((${#EXISTINGLOGS[@]} > 0)); then
    TMPLOG=$(mktemp "${TMPDIR:-/tmp}/iobdiag.XXXXXXXX" 2>/dev/null)
    if [[ -n "$TMPLOG" ]]; then
        # Clean up when the script ends, also for the later exit calls
        trap 'rm -f -- "$TMPLOG"' EXIT
        # Filter while reading: the exit status of the group is the status of
        # grep, the last command of the pipeline (0 = lines kept,
        # 1 = no matching lines, 2 = write error).
        { for f in "${EXISTINGLOGS[@]}"; do
            case "$f" in
            *.gz) gzip -dc -- "$f" 2>/dev/null ;;
            *) cat -- "$f" 2>/dev/null ;;
            esac
        done | sed "s/${ESEQ}\[[0-9;]*m//g" |
            grep -aP -- ' - (?:error|warn): |started with pid|restart loop detected|\x00' >"$TMPLOG" 2>/dev/null; }
        if (($? <= 1)); then
            LOGWRITEOK=1
        fi
    fi
fi

if ((${#EXISTINGLOGS[@]} == 0)); then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "%s\n" "In /opt/iobroker/log/ wurden keine lesbaren Logdateien gefunden."
    else
        printf "%s\n" "No readable log files found in /opt/iobroker/log/."
    fi
elif [[ -z "$TMPLOG" ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "%b%s%b\n" "$RED" "FEHLER: Es konnte keine temporäre Datei für die Log-Analyse angelegt werden (mktemp). Die Log-Analyse wird übersprungen." "$NC"
    else
        printf "%b%s%b\n" "$RED" "ERROR: Could not create a temporary file for the log analysis (mktemp). The log analysis will be skipped." "$NC"
    fi
elif ((LOGWRITEOK == 0)); then
    # Remove the partially written snapshot right away, so the filesystem
    # does not stay (almost) full for the rest of the run.
    rm -f -- "$TMPLOG"
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "%b%s%b\n" "$RED" "FEHLER: Die temporäre Datei für die Log-Analyse konnte nicht vollständig geschrieben werden (kein Speicherplatz mehr?). Die Log-Analyse wird übersprungen." "$NC"
    else
        printf "%b%s%b\n" "$RED" "ERROR: The temporary file for the log analysis could not be written completely (out of space?). The log analysis will be skipped." "$NC"
    fi
else
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "%s\n" "Analyse von ${#EXISTINGLOGS[@]} verfügbaren Logdatei(en):"
        printf "%s\n" "${EXISTINGLOGS[@]}"
    else
        printf "%s\n" "Analyzing ${#EXISTINGLOGS[@]} available log file(s):"
        printf "%s\n" "${EXISTINGLOGS[@]}"
    fi

    LOGERRTOTAL=$(grep -ac -- ' - error: ' "$TMPLOG")
    LOGWARNTOTAL=$(grep -ac -- ' - warn: ' "$TMPLOG")
    printf "\n%s%d%s%d\n" "Errors: " "$LOGERRTOTAL" " / Warnings: " "$LOGWARNTOTAL"

    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%s\n" "Fehler und Warnungen pro Instanz (Top 10):"
    else
        printf "\n%s\n" "Errors and warnings per instance (top 10):"
    fi
    printf "%-10s %-10s %s\n" "Errors" "Warnings" "Instance"
    LOGSTATS=$(grep -aE -- ' - (error|warn): ' "$TMPLOG" | awk '
        match($0, /- (error|warn): /) {
            lvl = substr($0, RSTART+2, RLENGTH-4)
            rest = substr($0, RSTART+RLENGTH)
            split(rest, a, " ")
            inst = a[1]
            sub(/\(.*/, "", inst)
            if (inst !~ /^[a-z0-9_-]+\.[0-9]+$/) next
            if (lvl == "error") err[inst]++
            else wrn[inst]++
        }
        END {
            for (i in err) printf "%d\t%d\t%s\n", err[i], wrn[i]+0, i
            for (i in wrn) if (!(i in err)) printf "0\t%d\t%s\n", wrn[i], i
        }' | sort -rn | head -n 10)
    if [[ -n "$LOGSTATS" ]]; then
        printf "%s\n" "$LOGSTATS" | awk -F'\t' '{printf "%-10s %-10s %s\n", $1, $2, $3}'
    else
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "%b%s%b\n" "$GREEN" "In den verfügbaren Logdateien wurden keine Fehler oder Warnungen gefunden." "$NC"
        else
            printf "%b%s%b\n" "$GREEN" "No errors or warnings found in the available log files." "$NC"
        fi
    fi

    # An elevated global log level of the js-controller suppresses host messages
    # ('instance ... started with pid'), instance starts cannot be counted then
    IOLOGLEVEL=$(awk '/"log" *:/ {inlog=1} inlog && match($0, /"level" *: *"[a-z]+"/) {lvl=substr($0, RSTART, RLENGTH); sub(/^.*:/, "", lvl); gsub(/[" ]/, "", lvl); print lvl; exit}' /opt/iobroker/iobroker-data/iobroker.json 2>/dev/null)
    if [[ "$IOLOGLEVEL" == 'warn' || "$IOLOGLEVEL" == 'error' ]]; then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "\n%b%s%b\n" "$YELLOW" "HINWEIS: Das globale Loglevel des js-controllers ist auf '${IOLOGLEVEL}' gesetzt ('log'/'level' in /opt/iobroker/iobroker-data/iobroker.json). Host-Meldungen wie 'instance ... started with pid' werden nicht in die Logdateien geschrieben, deshalb können Instanz-Starts nicht gezählt werden." "$NC"
        else
            printf "\n%b%s%b\n" "$YELLOW" "NOTE: The js-controller global log level is set to '${IOLOGLEVEL}' ('log'/'level' in /opt/iobroker/iobroker-data/iobroker.json). Host messages like 'instance ... started with pid' are not written to the log files, therefore instance starts cannot be counted." "$NC"
        fi
    fi

    # Instance starts and restart loops from the available log files
    RESTARTCOUNTS=$(grep -aE -- 'instance system\.adapter\.[A-Za-z0-9_-]+\.[0-9]+( .*)? started with pid' "$TMPLOG" | grep -o 'system\.adapter\.[A-Za-z0-9_-]*\.[0-9]*' | sort | uniq -c | sort -rn)
    if [[ -n "$RESTARTCOUNTS" ]]; then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "\n%s\n" "Instanz-Starts innerhalb der verfügbaren Logdateien:"
        else
            printf "\n%s\n" "Instance starts within the available log files:"
        fi
        printf "%s\n" "$RESTARTCOUNTS"
    fi
    # Restart loops: the js-controller itself detects restart loops (several
    # crashes of an instance within ten minutes) and logs
    # 'Do not restart adapter system.adapter.X.N because restart loop detected'
    # for the affected instance (into the log file as a warning, so the lines
    # reach the snapshot through the ' - warn: ' pattern). The diag analysis
    # only evaluates these js-controller messages, no own filter logic:
    # scheduled adapters, which are woken up by their schedule and sleep again
    # in between, never produce such a message, no matter how often they start.
    LOOPCOUNT=$(grep -ac -- 'restart loop detected' "$TMPLOG")
    if ((LOOPCOUNT > 0)); then
        LOOPINSTANCES=$(grep -a -- 'restart loop detected' "$TMPLOG" | grep -o 'system\.adapter\.[A-Za-z0-9_-]*\.[0-9]*' | sort | uniq -c | sort -rn)
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "\n%b%s%d%s\n" "$RED" "ACHTUNG: Es wurde eine RESTART-SCHLEIFE erkannt (" "$LOOPCOUNT" " Vorkommnisse)! Betroffene Instanzen:"
            if [[ -n "$LOOPINSTANCES" ]]; then
                printf "%s\n" "$LOOPINSTANCES"
            fi
            printf "%s%b\n" "Details im Log bzw. unter 'iobroker logs' prüfen." "$NC"
        else
            printf "\n%b%s%d%s\n" "$RED" "ATTENTION: A RESTART LOOP was detected (" "$LOOPCOUNT" " occurrences)! Affected instances:"
            if [[ -n "$LOOPINSTANCES" ]]; then
                printf "%s\n" "$LOOPINSTANCES"
            fi
            printf "%s%b\n" "Check the log or 'iobroker logs' for details." "$NC"
        fi
    fi

    if grep -qaP -- '\x00' "$TMPLOG"; then
        if [[ "$SKRPTLANG" == "--de" ]]; then
            printf "%b%s%b\n" "$YELLOW" "WARNUNG: Mindestens ein Adapter loggt Binärmüll (NUL-Bytes) ins Log! Die Zählung bleibt davon unberührt, der Verursacher sollte aber geprüft werden." "$NC"
        else
            printf "%b%s%b\n" "$YELLOW" "WARNING: At least one adapter logs binary garbage (NUL bytes) into the log! Counts are not affected by this, but the originator should be checked." "$NC"
        fi
    fi
fi

printf "\n\n%b%s%b\n" "$HEADLINE" "*** Log File - Last 25 Lines ***" "$NC"
sed "s/${ESEQ}\[[0-9;]*m//g" /opt/iobroker/log/iobroker.current.log | tail -n 25
printf "%s\n\n" '```'
if [[ "$SKRPTLANG" == "--de" ]]; then
    printf "\n%b%s%b" "$YELLOW" "============ Langfassung bis hier markieren =============" "$NC"
    printf "\n\n%s\n\n" "iob diag hat das System inspiziert."
    if [[ $SUMMARY != "summary" ]]; then
        exit
    else
        printf "\n\n%s" "Beliebige Taste für eine Zusammenfassung drücken"
    fi
else
    printf "\n%b%s%b" "$YELLOW" "============= Mark until here for C&P =============" "$NC"
    printf "\n\n%s\n\n" "iob diag has finished."
    if [[ $SUMMARY != "summary" ]]; then
        exit
    else
        printf "\n\n%s" "Press any key for a summary"
    fi
    read -r -n 1 -s
fi
clear
if [[ "$SKRPTLANG" == "--de" ]]; then
    printf "\n%s" "Zusammenfassung ab hier markieren und kopieren:"
    printf "\n\n%s" '```bash'
    printf "\n%s" "====================== ZUSAMMENFASSUNG ======================"
    printf "\n\t\t\t%s%s\n\n" "v." "$SKRIPTV"
else
    printf "\n%s" "Copy text starting here:"
    printf "\n\n%s" '```bash'
    printf "\n%s" "========================== SUMMARY =========================="
    printf "\n\t\t\t%s%s\n\n" "v." "$SKRIPTV"
fi

if [ -f "$DOCKER" ]; then
    INSTENV=2
elif [ "$SYSTDDVIRT" != "none" ]; then
    INSTENV=1
else
    INSTENV=0
fi
INSTENV2=$(
    if ((INSTENV == 2)); then
        printf "%s" "Docker"
    elif ((INSTENV == 1)); then
        printf "%s" "$SYSTDDVIRT"
    else
        printf "%s" "native"
    fi
)
if [[ -f "$DOCKER" ]]; then
    grep -i model /proc/cpuinfo | tail -1
    printf "\n%s%s" "Kernel          : " "$(uname -m)"
    printf "\n%s%s" "Userland        : " "$(dpkg --print-architecture)"
    if [[ -f "$DOCKER" ]]; then
        printf "\n%s%s" "Docker          : " "$(cat /opt/scripts/.docker_config/.thisisdocker)"
    else
        printf "\n%s" "Docker          : false"
    fi

else
    hostnamectl | grep -v 'Machine\|Boot'
fi
printf "\n%s\t\t%s" "Installation: " "$INSTENV2"
printf "\n%s\t\t%s" "Kernel: " "$(uname -m)"
printf "\n%s\t\t%s%s" "Userland: " "$(getconf LONG_BIT)" "bit"
if [ -f "$DOCKER" ]; then
    printf "\n%s\t\t%s" "Timezone: " "$(date +"%Z %z")"
else
    printf "\n%s\t\t%s" "Timezone: " "$(timedatectl | grep zone | cut -c28-80)"
fi
printf "\n%s\t\t%s" "User-ID: " "$EUID"
printf "\n%s\t%s" "Display-Server: " "$(if [[ $DESKTOP_SESSION ]]; then echo "true"; else echo "false"; fi)"
if [ ! -f "$DOCKER" ]; then
    printf "\n%s\t\t%s" "Boot Target: " "$(systemctl get-default)"
fi

if [[ "$SKRPTLANG" == "--de" ]]; then
    printf "\n%s\t%s" "Offene OS-Updates: " "$APT"
    printf "\n%s\t%s" "Offene iob updates: " "$(iob update -u | grep -c 'Updatable\|Updateable')"
else
    printf "\n%s\t%s" "Pending OS-Updates: " "$APT"
    printf "\n%s\t%s" "Pending iob updates: " "$(iob update -u | grep -c 'Updatable\|Updateable')"
fi

# Additional short diagnostic info
if [[ "${NODE_PRERELEASE:-0}" == 1 ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%b%s%s (%s)%b\n" "$RED" "Node.js-VORABVERSION im Einsatz: " "$VERNODE" "$NODERECOM" "$NC"
    else
        printf "\n%b%s%s (%s)%b\n" "$RED" "Node.js PRE-RELEASE in use: " "$VERNODE" "$NODERECOM" "$NC"
    fi
fi
if [[ "${JSCONTROLLERVER:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+- ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%b%s%s%b\n" "$YELLOW" "js-controller-Vorabversion im Einsatz: " "$JSCONTROLLERVER" "$NC"
    else
        printf "\n%b%s%s%b\n" "$YELLOW" "js-controller pre-release in use: " "$JSCONTROLLERVER" "$NC"
    fi
fi
if [[ "${LOGERRTOTAL:-}" =~ ^[0-9]+$ ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%s%d%s%d" "Log-Fehler (verfügbare Dateien): " "$LOGERRTOTAL" " / Warnungen: " "${LOGWARNTOTAL:-0}"
    else
        printf "\n%s%d%s%d" "Log errors (available files): " "$LOGERRTOTAL" " / warnings: " "${LOGWARNTOTAL:-0}"
    fi
fi
if [[ "${BACKUPAGE:-}" =~ ^[0-9]+$ ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%s%d%s" "Letztes lokales Backup: vor " "$BACKUPAGE" " Tagen"
    else
        printf "\n%s%d%s" "Last local backup: " "$BACKUPAGE" " days ago"
    fi
elif [[ "${NEWESTBACKUPFILE:-}" == "" ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%s" "Letztes lokales Backup: keine lokalen Backup-Dateien gefunden"
    else
        printf "\n%s" "Last local backup: no local backup files found"
    fi
fi
if [[ "${ROOTONSD:-0}" == 1 ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%b%s%b\n" "$RED" "Das Root-Dateisystem liegt auf einer SD-KARTE!" "$NC"
    else
        printf "\n%b%s%b\n" "$RED" "The root filesystem is on an SD CARD!" "$NC"
    fi
fi
if [[ -f "/var/run/reboot-required" ]]; then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%b%s%b\n\n" "$RED" "Das System muss JETZT neugestartet werden!" "$NC"
    else
        printf "\n%b%s%b\n\n" "$RED" "This system needs to be REBOOTED NOW!" "$NC"
    fi
fi

printf "\n\n%s" "Nodejs-Installation:"
printf "\n%s\t\t%s" "$PATHNODEJS" "$VERNODEJS"
printf "\n%s\t\t%s" "$PATHNODE" "$VERNODE"
printf "\n%s\t\t%s" "$PATHNPM" "$VERNPM"
printf "\n%s\t\t%s" "$PATHNPX" "$VERNPX"
if [[ "$SKRPTLANG" == "--de" ]]; then
    printf "\n%s%s%s%s" "Empfohlene Versionen sind zurzeit nodejs " "$NODERECOM" " und npm " "$NPMRECOM"
else
    printf "\n\n%s%s%s%s" "Recommended versions are nodejs " "$NODERECOM" " and npm " "$NPMRECOM"
fi
# Use the already existing function
if check_nodejs_installation false; then
    # Return 0 = all good
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%b%s%b" "$GREEN" "✓ Node.js ist korrekt installiert" "$NC"
    else
        printf "\n%b%s%b" "$GREEN" "✓ Node.js installation is correct" "$NC"
    fi
else
    # Return 1 = error found
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n\n%b%s%b" "$RED" "⚠ Node.js ist nicht korrekt installiert!" "$NC"
        printf "\n%b%s%b" "$RED" "Bitte den Befehl 'iob nodejs-update' zur Korrektur ausführen." "$NC"
    else
        printf "\n\n%b%s%b" "$RED" "⚠ Node.js is NOT correctly installed!" "$NC"
        printf "\n%b%s%b" "$RED" "Please execute 'iob nodejs-update' to fix these errors." "$NC"
    fi
fi

printf "\n\n%s\n" "MEMORY: "
free -ht --mega
printf "\n%s%s\n" "Active iob-Instances: " "$(echo "$IOBLISTINST" | grep -c ^+)"

printf "\n%s\n%s\t\t%s\n" "ioBroker Core:" "js-controller" "$(iob -v)"
printf "%s\t\t\t%s\t\t\n" "admin " "$(iob version admin)"
printf "\n%s\n%s\n" "ioBroker Status: " "$(iobroker status)"
iob repo list | tail -n1

# iobroker status all | grep MULTIHOSTSERVICE/enabled;
printf "\n%s\n" "Status admin and web instance:"
printf "\n\n%s" "$IOBLISTINST" | grep -E 'admin\.|system\.adapter\.web\.'
printf "\n%s\t\t%s" "Objects: " "$IOBOBJECTS"
printf "\n%s\t\t%s" "States: " "$IOBSTATES"
printf "\n\n%s\n" "Size of iob-Database:"
find /opt/iobroker/iobroker-data -maxdepth 1 -type f -name \*objects\* -exec du -sh {} + | sort -rh | head -n 5
find /opt/iobroker/iobroker-data -maxdepth 1 -type f -name \*states\* -exec du -sh {} + | sort -rh | head -n 5

if ((ANZNPMTMP > 0)); then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n\n\n%s" "**********************************************************************"
        printf "\n%s" "Probleme wurden erkannt, bitte \e[031miob fix\e[0m ausführen"
        printf "\n%s\n\n" "**********************************************************************"
    else
        printf "\n\n\n%s" "**********************************************************************"
        printf "\n%s" "Some problems detected, please run \e[031miob fix\e[0m and try to have them fixed"
        printf "\n%s\n\n" "**********************************************************************"
    fi
fi
if ((CRITERROR > 0)); then
    if [[ "$SKRPTLANG" == "--de" ]]; then
        printf "\n%s%s%s\n%s\n" "Es wurden " "$CRITERROR" " KRITISCHE FEHLER gefunden. " "Siehe 'sudo dmesg --level=emerg,alert,crit -T' für Details"
    else
        printf "\n%s%s\n%s" "$CRITERROR" " CRITICAL ERRORS DETECTED! " "Check 'sudo dmesg --level=emerg,alert,crit -T' for details"
    fi
fi
echo -e "$RELEASESTATUS"

if [[ "$SKRPTLANG" == "--de" ]]; then
    printf "\n%s" "=================== ENDE DER ZUSAMMENFASSUNG ===================="
    printf "\n%s\n" '```'
    printf "\n%s" "=== Ausgabe bis hier markieren und kopieren ==="
else
    printf "\n%s" "=================== END OF SUMMARY ===================="
    printf "\n%s\n" '```'
    printf "\n%s\n\n" "=== Mark text until here for copying ==="
fi
exit
