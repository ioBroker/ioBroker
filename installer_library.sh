# shellcheck shell=bash
# Sourced, not executed, so there is no shebang - the directive above tells the
# linter which dialect to assume.
# ------------------------------
# Increase this version number whenever you update the lib
# ------------------------------
LIBRARY_VERSION="2027-01-02" # format YYYY-MM-DD

# ------------------------------
# Supported and suggested node versions
# (default fallback values, overridden by versions.json if reachable)
# ------------------------------
# Overridable so CI can point at the versions.json of the branch under test. Without
# this the installer always reads master, and a pull request that edits the file is
# verified against values it does not contain. Not meant for end users.
VERSIONS_URL="${VERSIONS_URL:-https://raw.githubusercontent.com/ioBroker/ioBroker/master/versions.json}"
NODE_MAJOR=24
# Space separated list of the major versions ioBroker supports.
# Fallback only, overridden by nodeJsAccepted from versions.json below.
NODE_ACCEPTED="22 24 26"
VERSIONS_JSON=$(curl -sL "$VERSIONS_URL" 2>/dev/null)
if [ -n "$VERSIONS_JSON" ]; then
    NODE_MAJOR_FROM_JSON=$(echo "$VERSIONS_JSON" | grep '"nodeJsRecommended"' | sed 's/.*"nodeJsRecommended"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/')
    if [ -n "$NODE_MAJOR_FROM_JSON" ] && [[ "$NODE_MAJOR_FROM_JSON" =~ ^[0-9]+$ ]]; then
        NODE_MAJOR=$NODE_MAJOR_FROM_JSON
    fi
    # "nodeJsAccepted": [22, 24, 26] -> "22 24 26"
    # Portable on purpose: this library also runs on macOS and FreeBSD, where grep -P is absent.
    NODE_ACCEPTED_FROM_JSON=$(echo "$VERSIONS_JSON" | sed -n 's/.*"nodeJsAccepted"[[:space:]]*:[[:space:]]*\[\([0-9,[:space:]]*\)\].*/\1/p' | tr ',' ' ')
    if [ -n "$NODE_ACCEPTED_FROM_JSON" ]; then
        # unquoted on purpose: collapses the separators into a single spaced list
        # shellcheck disable=SC2086
        NODE_ACCEPTED=$(echo $NODE_ACCEPTED_FROM_JSON)
    fi
fi
NODE_JS_BREW_URL="https://nodejs.org/dist/latest-v${NODE_MAJOR}.x/"

# ------------------------------
# test function of the library
# ------------------------------
function get_lib_version() { echo "$LIBRARY_VERSION"; }

# ------------------------------
# functions for ioBroker Installer/Fixer
# ------------------------------

enable_colored_output() {
    # Enable colored output
    if test -t 1; then                                  # if terminal
        ncolors=$(which tput >/dev/null && tput colors) # supports color
        if test -n "$ncolors" && test "$ncolors" -ge 8; then
            termcols=$(tput cols)
            bold="$(tput bold)"
            underline="$(tput smul)"
            standout="$(tput smso)"
            normal="$(tput sgr0)"
            black="$(tput setaf 0)"
            red="$(tput setaf 1)"
            green="$(tput setaf 2)"
            yellow="$(tput setaf 3)"
            blue="$(tput setaf 4)"
            magenta="$(tput setaf 5)"
            cyan="$(tput setaf 6)"
            white="$(tput setaf 7)"
        fi
    fi
}

print_step() {
    stepname="$1"
    stepnr="$2"
    steptotal="$3"

    echo
    echo "${bold}${HLINE}${normal}"
    echo "${bold}    ${stepname} ${blue}(${stepnr}/${steptotal})${normal}"
    echo "${bold}${HLINE}${normal}"
    echo
    # In the interactive display the banner above only goes to the log
    if [ "$TUI_RUNNING" = true ]; then
        tui_step "$stepnr" "$steptotal" "$stepname"
    fi
}

print_bold() {
    title="$1"
    echo
    echo "${bold}${HLINE}${normal}"
    echo
    echo "    ${bold}${title}${normal}"
    for text in "${@:2}"; do
        echo "    ${text}"
    done
    echo
    echo "${bold}${HLINE}${normal}"
    echo
}

print_msg() {
    text="$1"
    echo
    echo -e "${text}"
    echo
}

HLINE="=========================================================================="
enable_colored_output

# ------------------------------
# Interactive display (TUI)
# ------------------------------
# A full screen display with the ioBroker logo, a menu, dialogs and a progress view of the steps.
# It is only used on a real terminal with someone in front of it: --silent, --no-tui or its alias
# --classic, IOB_NO_TUI=true, CI, TERM=dumb, a terminal smaller than 70x24 and a missing /dev/tty (cron,
# cloud-init, rc.local, ssh without -t) all keep the classic line output. Keys are read from
# /dev/tty, so "curl ... | bash -", where stdin is the script itself, works too.
# Plain ANSI sequences and bash 3.2 only: whiptail and dialog are missing on macOS, FreeBSD and
# minimal installations, and macOS ships bash 3.2.
TUI=false         # the interactive display is used
TUI_SCREEN=false  # the alternate screen is shown
TUI_RUNNING=false # the steps run: their output goes to TUI_LOG, the screen shows the progress
TUI_LOG=""
TUI_STEPS=()
TUI_STEP=0
TUI_NOTES=()
TUI_TICKER_PID=""
TUI_SUDO_PID=""
TUI_SUDO_DONE=false
TUI_ESC=$'\033'

# The ioBroker logo, computed from the geometry of img/logos/ioBroker_Logo_Vector_Small.svg:
# D is the dark ring, L the light "i". One terminal row shows two pixel rows.
TUI_LOGO_BIG=(
    "............LLLL............"
    "........DD..LLLL..DD........"
    "......DDDD..LLLL..DDDD......"
    ".....DDDDD..LLLL..DDDDD....."
    "....DDDDDD........DDDDDD...."
    "...DDDDD....LLLL....DDDDD..."
    "..DDDDD.....LLLL.....DDDDD.."
    "..DDDD......LLLL......DDDD.."
    ".DDDD.......LLLL.......DDDD."
    ".DDDD.......LLLL.......DDDD."
    "DDDD........LLLL........DDDD"
    "DDDD........LLLL........DDDD"
    "DDDD........LLLL........DDDD"
    "DDDD........LLLL........DDDD"
    "DDDD........LLLL........DDDD"
    "DDDD........LLLL........DDDD"
    "DDDD........LLLL........DDDD"
    "DDDD........LLLL........DDDD"
    ".DDDD.......LLLL.......DDDD."
    ".DDDD.......LLLL.......DDDD."
    "..DDDD......LLLL......DDDD.."
    "..DDDDD.....LLLL.....DDDDD.."
    "...DDDDD....LLLL....DDDDD..."
    "....DDDDDD........DDDDDD...."
    ".....DDDDDDDDDDDDDDDDDD....."
    "......DDDDDDDDDDDDDDDD......"
    "........DDDDDDDDDDDD........"
    "..........DDDDDDDD.........."
)
TUI_LOGO_SMALL=(
    ".....D.LL.D....."
    "...DDD.LL.DDD..."
    "..DDDD....DDDD.."
    ".DDD...LL...DDD."
    ".DD....LL....DD."
    "DDD....LL....DDD"
    "DD.....LL.....DD"
    "DD.....LL.....DD"
    "DD.....LL.....DD"
    "DD.....LL.....DD"
    "DDD....LL....DDD"
    ".DD....LL....DD."
    ".DDD...LL...DDD."
    "..DDDD....DDDD.."
    "...DDDDDDDDDD..."
    ".....DDDDDD....."
)

# Decides whether the interactive display is used and prepares it. $1 is the log file for the
# output of the steps, the other arguments are those of the script. Returns 1 for the classic output.
tui_init() {
    local log_file="$1"
    shift
    TUI=false
    if [[ "$*" == *--silent* || "$*" == *--no-tui* || "$*" == *--classic* ]] || [ "$IOB_NO_TUI" = "true" ] || [ -n "$CI" ]; then
        return 1
    fi
    case "$TERM" in
    "" | dumb | unknown) return 1 ;;
    esac
    # stdout must be the terminal, and /dev/tty only opens with a controlling terminal
    if ! test -t 1 || ! { : </dev/tty; } 2>/dev/null; then
        return 1
    fi
    TUI_ROWS=0
    TUI_COLS=0
    tui_size
    if [ "$TUI_ROWS" -lt 24 ] || [ "$TUI_COLS" -lt 70 ]; then
        return 1
    fi
    if ! : >"$log_file" 2>/dev/null; then
        log_file=$(mktemp 2>/dev/null) || return 1
    fi
    TUI_LOG="$log_file"
    tui_setup_style
    TUI=true
}

tui_setup_style() {
    local e="$TUI_ESC" colors
    TUI_RESET="${e}[0m"
    TUI_BOLD="${e}[1m"
    TUI_DIM="${e}[2m"
    TUI_REVERSE="${e}[7m"
    TUI_GREEN="${e}[32m"
    TUI_RED="${e}[31m"
    TUI_YELLOW="${e}[33m"
    # The two blues of the logo, as close as the terminal can show them
    colors=$(tput colors 2>/dev/null)
    # A terminal without colors (e.g. TERM=vt100 on a serial console) gets the logo from characters.
    # Without tput the colors are assumed, almost every terminal has them.
    TUI_COLOR=true
    if [[ "$colors" =~ ^-?[0-9]+$ ]] && [ "$colors" -lt 8 ]; then
        TUI_COLOR=false
    fi
    if [ "$COLORTERM" = "truecolor" ] || [ "$COLORTERM" = "24bit" ]; then
        TUI_FG_DARK="38;2;22;68;119" TUI_BG_DARK="48;2;22;68;119"
        TUI_FG_LIGHT="38;2;51;153;204" TUI_BG_LIGHT="48;2;51;153;204"
    elif [[ "$colors" =~ ^[0-9]+$ ]] && [ "$colors" -ge 256 ]; then
        TUI_FG_DARK="38;5;24" TUI_BG_DARK="48;5;24"
        TUI_FG_LIGHT="38;5;32" TUI_BG_LIGHT="48;5;32"
    else
        TUI_FG_DARK="34" TUI_BG_DARK="44"
        TUI_FG_LIGHT="36" TUI_BG_LIGHT="46"
    fi
    TUI_LIGHT="${e}[${TUI_FG_LIGHT}m"
    # Frames and symbols need a UTF-8 locale that really exists, otherwise they show up as garbage
    # and bash counts their bytes instead of their characters. Only characters of the old PC
    # character set (CP437): the Linux console of a Raspberry Pi and PuTTY with its default font
    # have no rounded corners, check marks or braille spinners.
    if [ "$(locale charmap 2>/dev/null)" = "UTF-8" ]; then
        TUI_UTF8=true
        TUI_G_H="─" TUI_G_V="│" TUI_G_TL="┌" TUI_G_TR="┐" TUI_G_BL="└" TUI_G_BR="┘"
        TUI_G_OK="√" TUI_G_FAIL="×" TUI_G_TODO="·" TUI_G_PTR="►" TUI_G_MORE="»"
        TUI_G_BAR="█" TUI_G_BAR_EMPTY="░"
        TUI_G_SPIN=("|" "/" "-" "\\")
        TUI_KEYS_UPDOWN="↑↓" TUI_KEYS_LEFTRIGHT="←→"
    else
        TUI_UTF8=false
        TUI_G_H="-" TUI_G_V="|" TUI_G_TL="+" TUI_G_TR="+" TUI_G_BL="+" TUI_G_BR="+"
        TUI_G_OK="*" TUI_G_FAIL="x" TUI_G_TODO="-" TUI_G_PTR=">" TUI_G_MORE="~"
        TUI_G_BAR="#" TUI_G_BAR_EMPTY="."
        TUI_G_SPIN=("|" "/" "-" "\\")
        TUI_KEYS_UPDOWN="Up/Down" TUI_KEYS_LEFTRIGHT="Left/Right"
    fi
}

# Reads the terminal size again, it may have changed since the last screen
tui_size() {
    local size
    size=$(stty size </dev/tty 2>/dev/null)
    if [[ "$size" =~ ^[0-9]+[[:space:]][0-9]+$ ]]; then
        TUI_ROWS=${size% *}
        TUI_COLS=${size#* }
    fi
    # Short terminals, like the 80x24 of PuTTY, get the small logo beside the box: above it there
    # would be no room left for the logo at all
    if [ "$TUI_ROWS" -lt 32 ] && [ "$TUI_COLS" -ge 79 ]; then
        TUI_LOGO_MODE=side
        TUI_BOX_W=$((TUI_COLS - ${#TUI_LOGO_SMALL[0]} - 5))
    else
        TUI_LOGO_MODE=top
        TUI_BOX_W=$((TUI_COLS - 4))
    fi
    if [ "$TUI_BOX_W" -gt 76 ]; then
        TUI_BOX_W=76
    fi
    TUI_TEXT_W=$((TUI_BOX_W - 6))
}

# Sets TUI_PLAIN to $1 without its color codes, to measure the width of a line
tui_strip() {
    local text="$1"
    TUI_PLAIN=""
    while [[ "$text" == *"$TUI_ESC"* ]]; do
        TUI_PLAIN+="${text%%"$TUI_ESC"*}"
        text="${text#*"$TUI_ESC"}"
        text="${text#*m}"
    done
    TUI_PLAIN+="$text"
}

# Sets TUI_REPEATED to $1 repeated $2 times
tui_repeat() {
    local i
    TUI_REPEATED=""
    for ((i = 0; i < $2; i++)); do
        TUI_REPEATED+="$1"
    done
}

tui_pixel() {
    if [ "$1" = "D" ]; then
        TUI_PX_FG=$TUI_FG_DARK TUI_PX_BG=$TUI_BG_DARK
    else
        TUI_PX_FG=$TUI_FG_LIGHT TUI_PX_BG=$TUI_BG_LIGHT
    fi
}

# Renders a logo bitmap into TUI_LOGO_LINES. With UTF-8 a terminal row shows two pixel rows as upper
# and lower half blocks, colored or, without colors, in the color of the text. Without UTF-8 it shows
# only the upper one of the two pixel rows, as a colored space or, without colors, as # for the ring
# and | for the "i": coarser, but it needs no special font, and the gap between the dot and the stroke
# of the "i" stays, which merging the two rows would close.
tui_render_logo() {
    local -a bitmap=("$@")
    local rows=${#bitmap[@]} width=${#1} y x top bottom bg line
    TUI_LOGO_LINES=()
    for ((y = 0; y < rows; y += 2)); do
        line=""
        for ((x = 0; x < width; x++)); do
            top=${bitmap[y]:x:1}
            bottom=${bitmap[y + 1]:x:1}
            if [ -z "$bottom" ] || [ "$TUI_UTF8" != true ]; then
                bottom="."
            fi
            if [ "$top" = "." ] && [ "$bottom" = "." ]; then
                line+="${TUI_RESET} "
            elif [ "$TUI_UTF8" != true ]; then
                if [ "$TUI_COLOR" != true ]; then
                    if [ "$top" = "D" ]; then
                        line+="#"
                    else
                        line+="|"
                    fi
                else
                    tui_pixel "$top"
                    line+="${TUI_ESC}[0;${TUI_PX_BG}m "
                fi
            elif [ "$TUI_COLOR" != true ]; then
                if [ "$top" = "." ]; then
                    line+="▄"
                elif [ "$bottom" = "." ]; then
                    line+="▀"
                else
                    line+="█"
                fi
            elif [ "$bottom" = "." ]; then
                tui_pixel "$top"
                line+="${TUI_ESC}[0;${TUI_PX_FG}m▀"
            elif [ "$top" = "." ]; then
                tui_pixel "$bottom"
                line+="${TUI_ESC}[0;${TUI_PX_FG}m▄"
            elif [ "$top" = "$bottom" ]; then
                tui_pixel "$top"
                line+="${TUI_ESC}[0;${TUI_PX_FG}m█"
            else
                tui_pixel "$bottom"
                bg=$TUI_PX_BG
                tui_pixel "$top"
                line+="${TUI_ESC}[0;${TUI_PX_FG};${bg}m▀"
            fi
        done
        TUI_LOGO_LINES+=("${line}${TUI_RESET}")
    done
}

# Sets TUI_LOGO to the lines of the logo "big" or "small" and TUI_LOGO_W to its width. Each size is
# rendered only once, a small Raspberry Pi needs a moment for it.
tui_logo() {
    if [ "$1" = big ]; then
        if [ ${#TUI_LOGO_BIG_LINES[@]} -eq 0 ]; then
            tui_render_logo "${TUI_LOGO_BIG[@]}"
            TUI_LOGO_BIG_LINES=("${TUI_LOGO_LINES[@]}")
        fi
        TUI_LOGO=("${TUI_LOGO_BIG_LINES[@]}")
        TUI_LOGO_W=${#TUI_LOGO_BIG[0]}
    else
        if [ ${#TUI_LOGO_SMALL_LINES[@]} -eq 0 ]; then
            tui_render_logo "${TUI_LOGO_SMALL[@]}"
            TUI_LOGO_SMALL_LINES=("${TUI_LOGO_LINES[@]}")
        fi
        TUI_LOGO=("${TUI_LOGO_SMALL_LINES[@]}")
        TUI_LOGO_W=${#TUI_LOGO_SMALL[0]}
    fi
}

# Starts a new screen for a box with the lines of TUI_CONTENT: picks the biggest logo that still
# fits. "flow" as $1 is for the summary, which is printed into the terminal and may scroll.
tui_layout() {
    local free max
    tui_size
    TUI_OUT=()
    TUI_LOGO=()
    TUI_LOGO_W=0
    # The box adds four rows of frame and padding, the key hints one more. A box taller than the
    # screen would run off it, so its end is cut: hints are there, the choices come before them.
    max=$((TUI_ROWS - 5))
    if [ "$1" != flow ] && [ "${#TUI_CONTENT[@]}" -gt "$max" ]; then
        TUI_CONTENT=("${TUI_CONTENT[@]:0:max - 1}" "${TUI_DIM}${TUI_G_MORE} (the terminal is too small for the rest)${TUI_RESET}")
    fi
    if [ "$TUI_LOGO_MODE" = side ]; then
        tui_logo small
        return
    fi
    free=$((TUI_ROWS - ${#TUI_CONTENT[@]} - 5))
    if [ "$free" -ge 15 ]; then
        tui_logo big
    elif [ "$free" -ge 9 ]; then
        tui_logo small
    fi
}

# Appends the text $1, wrapped to the width of the box, to TUI_CONTENT, each line in the style $2.
# \n starts a new line, leading empty lines are dropped. $3 pads it to at least that many lines.
tui_wrap() {
    local text="$1" style="$2" min="${3:-0}" line count=0
    while IFS= read -r line; do
        while [[ "$line" == *" " ]]; do
            line=${line% }
        done
        if [ "$count" -eq 0 ] && [ -z "$line" ]; then
            continue
        fi
        TUI_CONTENT+=("${style}${line}${TUI_RESET}")
        count=$((count + 1))
    done < <(printf '%b\n' "$text" | fold -s -w "$TUI_TEXT_W")
    while [ "$count" -lt "$min" ]; do
        TUI_CONTENT+=("")
        count=$((count + 1))
    done
}

# Renders the box with the lines of TUI_CONTENT into TUI_OUT. $1 is the title, $2 the color of the
# frame. Content line k ends up in row 2 + k of the box.
tui_render_box() {
    local title="$1" frame="${2:-$TUI_LIGHT}" line empty
    tui_repeat "$TUI_G_H" $((TUI_BOX_W - ${#title} - 5))
    TUI_OUT+=("${frame}${TUI_G_TL}${TUI_G_H}${TUI_RESET} ${TUI_BOLD}${title}${TUI_RESET} ${frame}${TUI_REPEATED}${TUI_G_TR}${TUI_RESET}")
    tui_repeat " " "$TUI_TEXT_W"
    empty="${frame}${TUI_G_V}${TUI_RESET}  ${TUI_REPEATED}  ${frame}${TUI_G_V}${TUI_RESET}"
    TUI_OUT+=("$empty")
    for line in "${TUI_CONTENT[@]}"; do
        tui_strip "$line"
        if [ "${#TUI_PLAIN}" -gt "$TUI_TEXT_W" ]; then
            line="${TUI_PLAIN:0:TUI_TEXT_W - 1}${TUI_G_MORE}"
            TUI_PLAIN=$line
        fi
        tui_repeat " " $((TUI_TEXT_W - ${#TUI_PLAIN}))
        TUI_OUT+=("${frame}${TUI_G_V}${TUI_RESET}  ${line}${TUI_RESET}${TUI_REPEATED}  ${frame}${TUI_G_V}${TUI_RESET}")
    done
    TUI_OUT+=("$empty")
    tui_repeat "$TUI_G_H" $((TUI_BOX_W - 2))
    TUI_OUT+=("${frame}${TUI_G_BL}${TUI_REPEATED}${TUI_G_BR}${TUI_RESET}")
}

# Places the logo and the box: sets TUI_LOGO_ROW/TUI_LOGO_COL and TUI_BOX_ROW/TUI_BOX_LEFT, either
# for the whole screen or, with $1 = flow, for lines printed one after another
tui_place() {
    local n=${#TUI_OUT[@]} logo_n=${#TUI_LOGO[@]} rows=$TUI_ROWS block top left
    if [ "$1" = flow ]; then
        rows=0
    fi
    if [ "$TUI_LOGO_MODE" = side ] && [ "$logo_n" -gt 0 ]; then
        block=$n
        if [ "$logo_n" -gt "$block" ]; then
            block=$logo_n
        fi
        left=$(((TUI_COLS - TUI_LOGO_W - 3 - TUI_BOX_W) / 2 + 1))
        TUI_LOGO_COL=$left
        TUI_BOX_LEFT=$((left + TUI_LOGO_W + 3))
    else
        block=$n
        if [ "$logo_n" -gt 0 ]; then
            block=$((n + logo_n + 1))
        fi
        TUI_LOGO_COL=$(((TUI_COLS - TUI_LOGO_W) / 2 + 1))
        TUI_BOX_LEFT=$(((TUI_COLS - TUI_BOX_W) / 2 + 1))
    fi
    top=$(((rows - block - 1) / 2 + 1))
    if [ "$top" -lt 1 ]; then
        top=1
    fi
    if [ "$TUI_LOGO_MODE" = side ]; then
        TUI_LOGO_ROW=$((top + (block - logo_n) / 2))
        TUI_BOX_ROW=$((top + (block - n) / 2))
    else
        TUI_LOGO_ROW=$top
        TUI_BOX_ROW=$((block - n + top))
    fi
    TUI_BLOCK_ROWS=$block
}

# Switches to the alternate screen, which brings back the terminal content of before at the end
tui_enter() {
    if [ "$TUI_SCREEN" = true ]; then
        return
    fi
    trap tui_on_exit EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    printf '%s[?1049h%s[?25l' "$TUI_ESC" "$TUI_ESC" >/dev/tty
    TUI_SCREEN=true
}

# Back to the normal screen, e.g. before a message that must stay visible or a program with its
# own full screen display. The next screen of the display switches over again.
tui_leave() {
    tui_ticker_stop
    if [ "$TUI_SCREEN" != true ]; then
        return 0
    fi
    printf '%s[0m%s[?25h%s[?1049l' "$TUI_ESC" "$TUI_ESC" "$TUI_ESC" >/dev/tty
    stty echo </dev/tty 2>/dev/null
    TUI_SCREEN=false
}

# Clears the screen and shows the logo and the box in TUI_OUT, with the key hints $1 below the box
tui_show() {
    local hints="$1" i buf
    tui_enter
    tui_place
    buf="${TUI_RESET}${TUI_ESC}[2J"
    for ((i = 0; i < ${#TUI_LOGO[@]}; i++)); do
        buf+="${TUI_ESC}[$((TUI_LOGO_ROW + i));${TUI_LOGO_COL}H${TUI_LOGO[i]}"
    done
    for ((i = 0; i < ${#TUI_OUT[@]}; i++)); do
        buf+="${TUI_ESC}[$((TUI_BOX_ROW + i));${TUI_BOX_LEFT}H${TUI_OUT[i]}"
    done
    if [ -n "$hints" ]; then
        tui_strip "$hints"
        buf+="${TUI_ESC}[$((TUI_BOX_ROW + ${#TUI_OUT[@]}));$((TUI_BOX_LEFT + (TUI_BOX_W - ${#TUI_PLAIN}) / 2))H${TUI_DIM}${hints}${TUI_RESET}"
    fi
    printf '%s' "$buf" >/dev/tty
}

# Reads one key from the terminal into TUI_KEY: up, down, left, right, tab, enter, space, esc or the
# character itself. A closed terminal counts as esc, so no dialog can loop forever.
tui_read_key() {
    local key rest
    if ! IFS= read -rsn1 key </dev/tty; then
        TUI_KEY=esc
        return
    fi
    case "$key" in
    "$TUI_ESC")
        IFS= read -rsn2 -t 1 rest </dev/tty || rest=""
        case "$rest" in
        "[A" | "OA") TUI_KEY=up ;;
        "[B" | "OB") TUI_KEY=down ;;
        "[C" | "OC") TUI_KEY=right ;;
        "[D" | "OD") TUI_KEY=left ;;
        *) TUI_KEY=esc ;;
        esac
        ;;
    "" | $'\r' | $'\n') TUI_KEY=enter ;;
    " ") TUI_KEY=space ;;
    $'\t') TUI_KEY=tab ;;
    *) TUI_KEY=$key ;;
    esac
}

# Menu of actions and on/off options. The items come from TUI_MENU_LABELS, TUI_MENU_TYPES (action,
# toggle or quit), TUI_MENU_VALUES (true/false for a toggle) and TUI_MENU_HELP, the lines above
# them from TUI_MENU_HEAD, the warnings below them from TUI_NOTES and a last hint, shown dimmed, from
# TUI_MENU_FOOT. $1 is the title.
# Sets TUI_MENU_CHOICE to the index of the chosen action; Q and Esc choose the quit item.
tui_menu() {
    local title="$1" sel=0 n=${#TUI_MENU_LABELS[@]} i label quit=0 help_lines=0 note line
    tui_size
    # The help of the selected item always gets the same height, so the box does not jump
    for ((i = 0; i < n; i++)); do
        if [ "${TUI_MENU_TYPES[i]}" = quit ]; then
            quit=$i
        fi
        TUI_CONTENT=()
        tui_wrap "${TUI_MENU_HELP[i]}"
        if [ ${#TUI_CONTENT[@]} -gt "$help_lines" ]; then
            help_lines=${#TUI_CONTENT[@]}
        fi
    done
    while true; do
        TUI_CONTENT=()
        for line in "${TUI_MENU_HEAD[@]}"; do
            tui_wrap "$line"
        done
        TUI_CONTENT+=("")
        for ((i = 0; i < n; i++)); do
            label=${TUI_MENU_LABELS[i]}
            if [ "${TUI_MENU_TYPES[i]}" = toggle ]; then
                if [ "${TUI_MENU_VALUES[i]}" = true ]; then
                    label="[x] $label"
                else
                    label="[ ] $label"
                fi
            fi
            if [ "$i" -eq "$sel" ]; then
                TUI_CONTENT+=("${TUI_LIGHT}${TUI_G_PTR} ${TUI_BOLD}${label}${TUI_RESET}")
            else
                TUI_CONTENT+=("  ${label}")
            fi
        done
        TUI_CONTENT+=("")
        tui_wrap "${TUI_MENU_HELP[sel]}" "$TUI_DIM" "$help_lines"
        for note in "${TUI_NOTES[@]}"; do
            TUI_CONTENT+=("")
            tui_wrap "$note" "$TUI_YELLOW"
        done
        if [ -n "$TUI_MENU_FOOT" ]; then
            TUI_CONTENT+=("")
            tui_wrap "$TUI_MENU_FOOT" "$TUI_DIM"
        fi
        tui_layout
        tui_render_box "$title"
        tui_show "${TUI_KEYS_UPDOWN} choose   Space switch   Enter select   Q quit"
        tui_read_key
        case "$TUI_KEY" in
        up | k) sel=$(((sel + n - 1) % n)) ;;
        down | j | tab) sel=$(((sel + 1) % n)) ;;
        space | enter)
            if [ "${TUI_MENU_TYPES[sel]}" = toggle ]; then
                if [ "${TUI_MENU_VALUES[sel]}" = true ]; then
                    TUI_MENU_VALUES[sel]=false
                else
                    TUI_MENU_VALUES[sel]=true
                fi
            elif [ "$TUI_KEY" = enter ]; then
                TUI_MENU_CHOICE=$sel
                return 0
            fi
            ;;
        q | Q | esc)
            TUI_MENU_CHOICE=$quit
            return 0
            ;;
        esac
    done
}

# Yes/no dialog: $1 is the title, $2 the question. Returns 0 for yes, "No" is preselected.
tui_confirm() {
    local sel=1 yes no
    while true; do
        tui_size
        TUI_CONTENT=()
        tui_wrap "$2"
        if [ "$sel" -eq 0 ]; then
            yes="${TUI_REVERSE}${TUI_LIGHT}[ Yes ]${TUI_RESET}" no="[ No ]"
        else
            yes="[ Yes ]" no="${TUI_REVERSE}${TUI_LIGHT}[ No ]${TUI_RESET}"
        fi
        tui_repeat " " $(((TUI_TEXT_W - 16) / 2))
        TUI_CONTENT+=("" "${TUI_REPEATED}${yes}   ${no}")
        tui_layout
        tui_render_box "$1"
        tui_show "${TUI_KEYS_LEFTRIGHT} choose   Enter confirm   Y yes   N no"
        tui_read_key
        case "$TUI_KEY" in
        left | right | up | down | tab) sel=$((1 - sel)) ;;
        y | Y | j | J) return 0 ;;
        n | N | q | Q | esc) return 1 ;;
        enter | space) return "$sel" ;;
        esac
    done
}

# Asks for a text: $1 is the title, $2 the question, "secret" as $3 hides the input.
# The answer is in TUI_INPUT.
tui_input() {
    local row
    tui_size
    TUI_CONTENT=()
    tui_wrap "$2"
    TUI_CONTENT+=("" "${TUI_LIGHT}>${TUI_RESET}")
    tui_layout
    tui_render_box "$1"
    tui_show "Enter confirm"
    # The last line of the box content, behind the "> "
    row=$((TUI_BOX_ROW + 1 + ${#TUI_CONTENT[@]}))
    printf '%s[%d;%dH%s[?25h' "$TUI_ESC" "$row" "$((TUI_BOX_LEFT + 5))" "$TUI_ESC" >/dev/tty
    if [ "$3" = secret ]; then
        IFS= read -rs TUI_INPUT </dev/tty
    else
        IFS= read -r TUI_INPUT </dev/tty
    fi
    printf '%s[?25l' "$TUI_ESC" >/dev/tty
}

# Shows the text $2 under the title $1 and waits for a key. $3 is the color of the frame.
tui_message() {
    tui_size
    TUI_CONTENT=()
    tui_wrap "$2"
    tui_layout
    tui_render_box "$1" "$3"
    tui_show "Enter continue"
    tui_read_key
}

# Yes/no question of the scripts: a dialog in the interactive display, otherwise the classic prompt
# that reads one key. $1 is the title of the dialog, $2 the question, \n starts a new line.
# Returns 0 for yes.
ask_yes_no() {
    local char
    if [ "$TUI" = true ]; then
        tui_confirm "$1" "$2"
        return
    fi
    echo -e "$2 (y/N)"
    read -r -s -n 1 char
    [[ "$char" = "y" || "$char" = "Y" ]]
}

# Asks for a text: $1 is the title of the dialog, $2 the prompt, "secret" as $3 hides the input.
# The answer is in ANSWER.
ask_text() {
    if [ "$TUI" = true ]; then
        tui_input "$1" "$2" "$3"
        ANSWER=$TUI_INPUT
    elif [ "$3" = secret ]; then
        read -r -s -p "$2" ANSWER
        echo
    else
        read -r -p "$2" ANSWER
    fi
}

# A hint for the user: on the start screen of the interactive display, otherwise printed right away.
# \n starts a new line.
tui_note() {
    if [ "$TUI" = true ]; then
        TUI_NOTES+=("$1")
    else
        echo -e "$1"
    fi
}

# A message for the user: a dialog in the interactive display, otherwise printed. $1 is the title
# of the dialog, $2 the text.
tui_say() {
    if [ "$TUI" = true ]; then
        tui_message "$1" "$2"
    else
        echo -e "$2"
    fi
}

# A readable name of the operating system for the start screens
tui_os_name() {
    if [ -r /etc/os-release ]; then
        # shellcheck disable=SC1091
        (. /etc/os-release && echo "${PRETTY_NAME:-$NAME}")
    elif [ "$(uname)" = "Darwin" ]; then
        echo "macOS $(sw_vers -productVersion 2>/dev/null)"
    else
        uname -sr
    fi
}

# Asks for the sudo password once and keeps it valid, so that no password prompt breaks into the
# progress display. Without sudo rights the script ends. If sudo does not keep the password
# (timestamp_timeout=0), the display is turned off and the classic output continues.
tui_need_sudo() {
    if [ "$TUI_SUDO_DONE" = true ] || [ "$EUID" -eq 0 ]; then
        TUI_SUDO_DONE=true
        return 0
    fi
    if ! sudo -n true 2>/dev/null; then
        TUI_CONTENT=()
        tui_wrap "Some steps need administrator rights. Please enter the password of the user $USER for sudo."
        tui_layout
        tui_render_box "Administrator rights"
        tui_show ""
        printf '%s[%d;%dH%s[?25h' "$TUI_ESC" "$((TUI_BOX_ROW + ${#TUI_OUT[@]} + 1))" "$TUI_BOX_LEFT" "$TUI_ESC" >/dev/tty
        if ! sudo -v </dev/tty; then
            tui_leave
            echo "${red}sudo privileges are required but not available.${normal}"
            exit 1
        fi
        printf '%s[?25l' "$TUI_ESC" >/dev/tty
        if ! sudo -n true 2>/dev/null; then
            tui_leave
            TUI=false
            echo "sudo does not keep the password, so the interactive display is turned off."
            return 1
        fi
    fi
    # Without its own output: an inherited terminal would keep "script" and ssh sessions open.
    # sudo finds the terminal of its ticket through the session, not through these descriptors.
    (while kill -0 "$$" 2>/dev/null; do
        sudo -n true 2>/dev/null
        sleep 30
    done) </dev/null >/dev/null 2>&1 &
    TUI_SUDO_PID=$!
    disown "$TUI_SUDO_PID" 2>/dev/null
    TUI_SUDO_DONE=true
}

# Switches to the progress display of TUI_STEPS, $1 is its title. From here on the output of the
# steps goes to TUI_LOG. Returns 1 if the display had to be turned off.
tui_start_steps() {
    TUI_PROGRESS_TITLE="$1"
    tui_need_sudo || return 1
    exec 7>&1 8>&2
    exec >>"$TUI_LOG" 2>&1
    TUI_RUNNING=true
    TUI_STEP=0
    tui_draw_progress
}

# Called by print_step: marks the steps before $1 as done. $2 is the number of steps, $3 the name.
tui_step() {
    tui_ticker_stop
    TUI_STEP=$1
    TUI_STEP_TOTAL=$2
    if [ -z "${TUI_STEPS[$1 - 1]}" ]; then
        TUI_STEPS[$1 - 1]="$3"
    fi
    tui_draw_progress
    tui_ticker_start
}

tui_draw_progress() {
    local i total=${TUI_STEP_TOTAL:-${#TUI_STEPS[@]}} bar_w filled=0 done_bar percent=0
    TUI_CONTENT=()
    TUI_SPIN_LINE=-1
    for ((i = 1; i <= total; i++)); do
        if [ "$i" -lt "$TUI_STEP" ]; then
            TUI_CONTENT+=("${TUI_GREEN}${TUI_G_OK}${TUI_RESET} ${TUI_STEPS[i - 1]}")
        elif [ "$i" -eq "$TUI_STEP" ]; then
            TUI_SPIN_LINE=${#TUI_CONTENT[@]}
            TUI_CONTENT+=("${TUI_LIGHT}${TUI_G_SPIN[0]}${TUI_RESET} ${TUI_BOLD}${TUI_STEPS[i - 1]}${TUI_RESET}")
        else
            TUI_CONTENT+=("${TUI_DIM}${TUI_G_TODO} ${TUI_STEPS[i - 1]}${TUI_RESET}")
        fi
    done
    # The bar counts the finished steps
    bar_w=$((TUI_TEXT_W - 6))
    if [ "$total" -gt 0 ] && [ "$TUI_STEP" -gt 1 ]; then
        filled=$((bar_w * (TUI_STEP - 1) / total))
        percent=$((100 * (TUI_STEP - 1) / total))
    fi
    tui_repeat "$TUI_G_BAR" "$filled"
    done_bar=$TUI_REPEATED
    tui_repeat "$TUI_G_BAR_EMPTY" $((bar_w - filled))
    TUI_CONTENT+=("" "${TUI_LIGHT}${done_bar}${TUI_DIM}${TUI_REPEATED}${TUI_RESET} $(printf '%4d%%' "$percent")" "")
    # Filled in by the ticker with the last line of the log
    TUI_TICK_LINE=${#TUI_CONTENT[@]}
    TUI_CONTENT+=("")
    tui_layout
    tui_render_box "$TUI_PROGRESS_TITLE"
    tui_show "Log: $TUI_LOG"
    TUI_TEXT_COL=$((TUI_BOX_LEFT + 3))
    TUI_TICK_ROW=$((TUI_BOX_ROW + 2 + TUI_TICK_LINE))
    TUI_SPIN_ROW=0
    if [ "$TUI_SPIN_LINE" -ge 0 ]; then
        TUI_SPIN_ROW=$((TUI_BOX_ROW + 2 + TUI_SPIN_LINE))
    fi
}

tui_ticker_start() {
    if [ "$TUI_RUNNING" != true ]; then
        return 0
    fi
    tui_ticker &
    TUI_TICKER_PID=$!
    disown "$TUI_TICKER_PID" 2>/dev/null
}

tui_ticker_stop() {
    local i
    if [ -z "$TUI_TICKER_PID" ]; then
        return 0
    fi
    kill "$TUI_TICKER_PID" 2>/dev/null
    # Wait until it is gone, so that it cannot draw over the next screen
    for ((i = 0; i < 50; i++)); do
        kill -0 "$TUI_TICKER_PID" 2>/dev/null || break
        sleep 0.1 2>/dev/null || sleep 1
    done
    TUI_TICKER_PID=""
}

# Runs in the background while a step works: turns the spinner and shows the last line of the log,
# so that a long npm install does not look like a hang
tui_ticker() {
    local i=0 n=${#TUI_G_SPIN[@]} line blank buf
    tui_repeat " " "$TUI_TEXT_W"
    blank=$TUI_REPEATED
    while kill -0 "$$" 2>/dev/null; do
        line=$(tail -n 1 "$TUI_LOG" 2>/dev/null)
        # Progress output rewrites its line with \r, only the last part is current
        line=${line##*$'\r'}
        # Without CSI sequences and the charset switch ESC ( B that "tput sgr0" emits
        line=$(printf '%s' "$line" | sed -e "s/${TUI_ESC}\[[0-9;?]*[A-Za-z]//g" -e "s/${TUI_ESC}[()][A-Za-z0-9]//g" | tr -d '\000-\037\177')
        line=${line:0:TUI_TEXT_W}
        buf="${TUI_ESC}[${TUI_TICK_ROW};${TUI_TEXT_COL}H${blank}${TUI_ESC}[${TUI_TICK_ROW};${TUI_TEXT_COL}H${TUI_DIM}${line}${TUI_RESET}"
        if [ "$TUI_SPIN_ROW" -gt 0 ]; then
            buf+="${TUI_ESC}[${TUI_SPIN_ROW};${TUI_TEXT_COL}H${TUI_LIGHT}${TUI_G_SPIN[i]}${TUI_RESET}"
        fi
        printf '%s' "$buf" >/dev/tty
        i=$(((i + 1) % n))
        sleep 0.2 2>/dev/null || sleep 1
    done
}

# Ends the progress display after the last step and returns to the normal terminal
tui_finish() {
    if [ "$TUI_RUNNING" != true ]; then
        return 0
    fi
    tui_ticker_stop
    exec 1>&7 2>&8 7>&- 8>&-
    TUI_RUNNING=false
    tui_leave
}

# Prints the logo and a box with TUI_CONTENT into the normal terminal, where it stays visible after
# the script. $1 is the title, $2 the color of the frame, "nologo" as $3 leaves out the logo.
tui_summary() {
    local row logo box
    tui_layout flow
    if [ "$3" = nologo ]; then
        TUI_LOGO=()
    fi
    tui_render_box "$1" "$2"
    tui_place flow
    tui_repeat " " "$TUI_LOGO_W"
    echo
    for ((row = 1; row <= TUI_BLOCK_ROWS; row++)); do
        logo=""
        box=""
        if [ "$row" -ge "$TUI_LOGO_ROW" ] && [ "$row" -lt $((TUI_LOGO_ROW + ${#TUI_LOGO[@]})) ]; then
            logo=${TUI_LOGO[row - TUI_LOGO_ROW]}
        fi
        if [ "$row" -ge "$TUI_BOX_ROW" ] && [ "$row" -lt $((TUI_BOX_ROW + ${#TUI_OUT[@]})) ]; then
            box=${TUI_OUT[row - TUI_BOX_ROW]}
        fi
        if [ "$TUI_LOGO_MODE" = side ] && [ ${#TUI_LOGO[@]} -gt 0 ]; then
            printf '%*s%s   %s\n' $((TUI_LOGO_COL - 1)) "" "${logo:-$TUI_REPEATED}" "$box"
        elif [ -n "$logo" ]; then
            printf '%*s%s\n' $((TUI_LOGO_COL - 1)) "" "$logo"
        else
            printf '%*s%s\n' $((TUI_BOX_LEFT - 1)) "" "$box"
        fi
    done
}

# The box of the summary lists the steps as done
tui_steps_done() {
    local step
    for step in "${TUI_STEPS[@]}"; do
        TUI_CONTENT+=("${TUI_GREEN}${TUI_G_OK}${TUI_RESET} $step")
    done
}

# The last lines of the summary box: where the output of the steps went
tui_log_hint() {
    TUI_CONTENT+=("")
    tui_wrap "You can check the logs under $TUI_LOG"
}

# EXIT trap of the display: restores the terminal and, after an error, shows where it happened
tui_on_exit() {
    local rc=$?
    if [ "$TUI_RUNNING" = true ]; then
        tui_finish
        if [ "$rc" -ne 0 ]; then
            tui_failure "$rc"
        fi
    else
        tui_leave
    fi
    if [ -n "$TUI_SUDO_PID" ]; then
        kill "$TUI_SUDO_PID" 2>/dev/null
    fi
}

tui_failure() {
    local rc="$1" total=${TUI_STEP_TOTAL:-${#TUI_STEPS[@]}} where=""
    TUI_CONTENT=()
    if [ "$TUI_STEP" -gt 0 ]; then
        where="step $TUI_STEP of $total: ${TUI_STEPS[TUI_STEP - 1]}"
    fi
    if [ "$rc" -eq 130 ] || [ "$rc" -eq 143 ]; then
        TUI_CONTENT+=("${TUI_RED}${TUI_G_FAIL}${TUI_RESET} Aborted${where:+ in $where}")
    elif [ -n "$where" ]; then
        TUI_CONTENT+=("${TUI_RED}${TUI_G_FAIL}${TUI_RESET} Failed in $where")
    else
        TUI_CONTENT+=("${TUI_RED}${TUI_G_FAIL}${TUI_RESET} Failed with exit code $rc")
    fi
    TUI_CONTENT+=("")
    tui_wrap "Above are the last lines of the log. The whole log is in $TUI_LOG"
    # The log first, so that the box is what stays in view
    echo
    tail -n 30 "$TUI_LOG"
    tui_summary "$TUI_PROGRESS_TITLE" "$TUI_RED" nologo
}

get_platform_params() {
    # Test which platform this script is being run on
    # When adding another supported platform, also add detection for the install command
    # HOST_PLATFORM:    Name of the platform
    # INSTALL_CMD:      Command for package installation
    # INSTALL_CMD_ARGS: Arguments for $INSTALL_CMD to install something
    # INSTALL_CMD_UPD_ARGS: Subcommand and arguments for $INSTALL_CMD to refresh the
    #                   package metadata, so callers do not have to branch per manager
    # IOB_DIR:          Directory where iobroker should be installed
    # IOB_USER:          The user to run ioBroker as

    INSTALL_CMD_UPD_ARGS="update"

    unamestr=$(uname)
    case "$unamestr" in
    "Linux")
        HOST_PLATFORM="linux"
        INSTALL_CMD="apt-get"
        INSTALL_CMD_ARGS="install -yq"
        if [[ $(which "dnf" 2>/dev/null) == *"/dnf" ]]; then
            INSTALL_CMD="dnf"
            # The args -y and -q have to be separate
            INSTALL_CMD_ARGS="install -q -y"
            INSTALL_CMD_UPD_ARGS="-y makecache"
        elif [[ $(which "yum" 2>/dev/null) == *"/yum" ]]; then
            INSTALL_CMD="yum"
            # The args -y and -q have to be separate
            INSTALL_CMD_ARGS="install -q -y"
            INSTALL_CMD_UPD_ARGS="-y makecache"
        fi
        IOB_DIR="/opt/iobroker"
        IOB_USER="iobroker"
        ;;
    "Darwin")
        # OSX and Linux are the same in terms of install procedure
        HOST_PLATFORM="osx"
        ROOT_GROUP="wheel"
        INSTALL_CMD="brew"
        INSTALL_CMD_ARGS="install"
        IOB_DIR="/usr/local/iobroker"
        IOB_USER="$USER"
        ;;
    "FreeBSD")
        HOST_PLATFORM="freebsd"
        ROOT_GROUP="wheel"
        INSTALL_CMD="pkg"
        INSTALL_CMD_ARGS="install -yq"
        IOB_DIR="/opt/iobroker"
        IOB_USER="iobroker"
        ;;
    *)
        # The following should never happen, but better be safe than sorry
        echo "Unsupported platform $unamestr"
        exit 1
        ;;
    esac
    if [ "$IS_ROOT" = true ]; then
        USER_GROUP="$ROOT_GROUP"
    fi
}

function set_some_common_params() {
    CONTROLLER_DIR="$IOB_DIR/node_modules/iobroker.js-controller"
    INSTALLER_INFO_FILE="$IOB_DIR/INSTALLER_INFO.txt"

    # Where the fixer script is located
    FIXER_URL="https://iobroker.net/fix.sh"

    # Where the diag script is located
    DIAG_URL="https://iobroker.net/diag.sh"

    # Where the nodejs Update script is located
    NODE_UPDATER_URL="https://iobroker.net/node-update.sh"

    # Where the Docker helper script is located
    DOCKER_URL="https://iobroker.net/docker.sh"

    # Where the full updater script is located
    FULL_UPDATER_URL="https://iobroker.net/full_updater.sh"

    # Remember the full path of bash
    BASH_CMDLINE=$(which bash)

    # Check if "sudo" command is available (in case we're not root)
    if [ "$IS_ROOT" != true ]; then
        if [[ $(which "sudo" 2>/dev/null) != *"/sudo" ]]; then
            echo "${red}Cannot continue because the \"sudo\" command is not available!${normal}"
            echo "Please install it first using \"$INSTALL_CMD install sudo\""
            exit 1
        fi
    fi

    # Starting with Debian 10 (Buster), we need to add the [/usr[/local]]/sbin
    # directories to PATH for non-root users
    if [ -d "/sbin" ]; then add_to_path "/sbin"; fi
    if [ -d "/usr/sbin" ]; then add_to_path "/usr/sbin"; fi
    if [ -d "/usr/local/sbin" ]; then add_to_path "/usr/local/sbin"; fi
}

install_package_linux() {
    package="$1"
    # Test if the package is installed
    if [ "$INSTALL_CMD" = "yum" ] || [ "$INSTALL_CMD" = "dnf" ]; then
        rpm -q "$package" &>/dev/null
    else
        dpkg -s "$package" &>/dev/null
    fi
    if [ $? -ne 0 ]; then
        if [ "$INSTALL_CMD" = "yum" ] || [ "$INSTALL_CMD" = "dnf" ]; then
            # Install it; capture stderr for error reporting, discard stdout
            errormessage=$($SUDOX $INSTALL_CMD $INSTALL_CMD_ARGS "$package" 2>&1 >/dev/null)
            install_exit=$?
            if [ $install_exit -eq 0 ]; then
                echo "Installed $package"
            elif [ "$errormessage" != "" ]; then
                echo "$errormessage"
            fi
        else
            # Install it
            errormessage=$($SUDOX $INSTALL_CMD update -qq && $SUDOX $INSTALL_CMD $INSTALL_CMD_ARGS --no-install-recommends -yqq $package)
            # Hide "Error: Nothing to do"
            if [ "$errormessage" != "Error: Nothing to do" ]; then
                if [ "$errormessage" != "" ]; then
                    echo "$errormessage"
                fi
                echo "Installed $package"
            fi
        fi
    fi
}

install_package_freebsd() {
    package="$1"
    # check if package is installed (pkg is nice enough to provide us with a exitcode)
    if ! $INSTALL_CMD info "$1" >/dev/null 2>&1; then
        # Install it
        $SUDOX $INSTALL_CMD $INSTALL_CMD_ARGS "$1" >/dev/null
        echo "Installed $package"
    fi
}

install_package_macos() {
    package="$1"
    # Test if the package is installed (Use brew to install essential tools)
    $INSTALL_CMD list | grep "$package" &>/dev/null
    if [ $? -ne 0 ]; then
        # Install it
        $INSTALL_CMD $INSTALL_CMD_ARGS $package &>/dev/null
        if [ $? -eq 0 ]; then
            echo "Installed $package"
        else
            echo "$package was not installed"
        fi
    fi
}

install_package() {
    case "$HOST_PLATFORM" in
    "linux")
        install_package_linux $1
        ;;
    "osx")
        install_package_macos $1
        ;;
    "freebsd")
        install_package_freebsd $1
        ;;
    # The following should never happen, but better be safe than sorry
    *)
        echo "Unsupported platform $HOST_PLATFORM"
        ;;
    esac
}

install_necessary_packages() {
    # Determine the platform we operate on and select the installation routine/packages accordingly
    # TODO: Which other packages do we need by default?
    case "$HOST_PLATFORM" in
    "linux")
        declare -a packages=(
            "acl"         # To use setfacl
            "sudo"        # To use sudo (obviously)
            "libcap2-bin" # To give nodejs access to protected ports
            # These are used by a couple of adapters and should therefore exist:
            "build-essential"
            "gcc"
            "make"
            "libavahi-compat-libdnssd-dev"
            "libudev-dev"
            "libpam0g-dev"
            "pkg-config"
            "git"
            "curl"
            "unzip"
            "distro-info"
            # These are required for canvas
            "libcairo2-dev"
            "libpango1.0-dev"
            "libjpeg-dev"
            "libgif-dev"
            "librsvg2-dev"
            "libpixman-1-dev"
            "net-tools"     # To fix issue #277
            "cmake"         # https://github.com/ioBroker/ioBroker.js-controller/issues/1604
            "polkitd"       # some LXC miss it
            "passwd"        # some LXC miss it
            "lsb-release"   # some LXC miss it
        )
        for pkg in "${packages[@]}"; do
            install_package $pkg
        done

        # ==================
        # Configure packages

        # Give nodejs access to protected ports and raw devices like ble
        cmdline="$SUDOX setcap"

        if running_in_docker; then
            capabilities=$(grep ^CapBnd /proc/$$/status)
            if [[ $(capsh --decode=${capabilities:(-16)}) == *"cap_net_admin"* ]]; then
                $cmdline 'cap_net_admin,cap_net_bind_service,cap_net_raw+eip' "$(eval readlink -f $(command -v node))"
            else
                $cmdline 'cap_net_bind_service,cap_net_raw+eip' "$(eval readlink -f $(command -v node))"
                echo "${yellow}Docker detected!"
                echo "If you have any adapters that need the CAP_NET_ADMIN capability,"
                echo "you need to start the docker container with the option --cap-add=NET_ADMIN"
                echo "and manually add that capability to node${normal}"
            fi
        else
            $cmdline 'cap_net_admin,cap_net_bind_service,cap_net_raw+eip' "$(eval readlink -f $(command -v node))"
        fi
        ;;
    "freebsd")
        declare -a packages=(
            "sudo"
            "git"
            "curl"
            "bash"
            "unzip"
            "avahi-libdns" # avahi gets installed along with this
            "dbus"
            "nss_mdns" # needed for the mdns host resolution
            "gcc"
            "python" # Required for node-gyp compilation
        )
        for pkg in "${packages[@]}"; do
            install_package $pkg
        done
        # we need to do some setting up things after installing the packages
        # ensure dns_sd.h is where node-gyp expect it
        ln -s /usr/local/include/avahi-compat-libdns_sd/dns_sd.h /usr/include/dns_sd.h
        # enable dbus in the avahi configuration
        # FreeBSD sed needs an explicit backup extension after -i, GNU sed does not
        sed -i '' -e 's/#enable-dbus/enable-dbus/' /usr/local/etc/avahi/avahi-daemon.conf
        # enable mdns usage for host resolution
        sed -i '' -e 's/hosts: file dns/hosts: file dns mdns/' /etc/nsswitch.conf

        # enable services avahi/dbus
        sysrc -f /etc/rc.conf dbus_enable="YES"
        sysrc -f /etc/rc.conf avahi_daemon_enable="YES"

        # start services
        service dbus start
        service avahi-daemon start
        ;;
    "osx")
        # Test if brew is installed. If it is, install some packages that are often used.
        $INSTALL_CMD -v &>/dev/null
        if [ $? -eq 0 ]; then
            declare -a packages=(
                # These are used by a couple of adapters and should therefore exist:
                "pkg-config"
                "git"
                "curl"
                "unzip"
            )
            for pkg in "${packages[@]}"; do
                install_package $pkg
            done
        else
            echo "${yellow}Since brew is not installed, frequently-used dependencies could not be installed."
            echo "Before installing some adapters, you might have to install some packages yourself."
            echo "Please check the adapter manuals before installing them.${normal}"
        fi
        ;;
    *) ;;

    esac
}

disable_npm_audit() {
    # Make sure the npmrc file exists
    $SUDOX touch .npmrc
    # If .npmrc does not contain "audit=false", we need to change it
    $SUDOX grep -q -E "^audit=false" .npmrc &>/dev/null
    if [ $? -ne 0 ]; then
        # Remember its contents (minus any possible audit=true)
        NPMRC_FILE=$($SUDOX grep -v -E "^audit=true" .npmrc)
        # And write it back
        write_to_file "$NPMRC_FILE" .npmrc
        # Append the line to disable audit
        append_to_file "# disable npm audit warnings" .npmrc
        append_to_file "audit=false" .npmrc
    fi
    # Make sure that npm can access the .npmrc
    if [ "$HOST_PLATFORM" = "osx" ]; then
        $SUDOX chown -R $USER .npmrc
    else
        $SUDOX chown -R $USER:$USER_GROUP .npmrc
    fi
}

disable_npm_updatenotifier() {
    # Make sure the npmrc file exists
    $SUDOX touch .npmrc
    # If .npmrc does not contain "update-notifier=false", we need to change it
    $SUDOX grep -q -E "^update-notifier=false" .npmrc &>/dev/null
    if [ $? -ne 0 ]; then
        # Remember its contents (minus any possible update-notifier=true)
        NPMRC_FILE=$($SUDOX grep -v -E "^update-notifier=true" .npmrc)
        # And write it back
        write_to_file "$NPMRC_FILE" .npmrc
        # Append the line to disable update-notifier
        append_to_file "# disable npm update-notifier information" .npmrc
        append_to_file "update-notifier=false" .npmrc
    fi
    # Make sure that npm can access the .npmrc
    if [ "$HOST_PLATFORM" = "osx" ]; then
        $SUDOX chown -R $USER .npmrc
    else
        $SUDOX chown -R $USER:$USER_GROUP .npmrc
    fi
}

# This is obsolete and can maybe removed
set_npm_python() {
    # Make sure the npmrc file exists
    $SUDOX touch .npmrc
    # If .npmrc does not contain "python=", we need to change it
    $SUDOX grep -q -E "^python=" .npmrc &>/dev/null
    if [ $? -ne 0 ]; then
        # Remember its contents
        NPMRC_FILE=$($SUDOX grep -v -E "^python=" .npmrc)
        # And write it back
        write_to_file "$NPMRC_FILE" .npmrc
        # Append the line to change the python binary
        append_to_file "# change link from python3 to python2.7 (needed for gyp)" .npmrc
        append_to_file "python=/usr/local/bin/python2.7" .npmrc
    fi
    # Make sure that npm can access the .npmrc
    if [ "$HOST_PLATFORM" = "osx" ]; then
        $SUDOX chown -R $USER .npmrc
    else
        $SUDOX chown -R $USER:$USER_GROUP .npmrc
    fi
}

force_strict_npm_version_checks() {
    # Make sure the npmrc file exists
    $SUDOX touch .npmrc
    # If .npmrc does not contain "engine-strict=true", we need to change it
    $SUDOX grep -q -E "^engine-strict=true" .npmrc &>/dev/null
    if [ $? -ne 0 ]; then
        # Remember its contents (minus any possible engine-strict=false)
        NPMRC_FILE=$($SUDOX grep -v -E "^engine-strict=false" .npmrc)
        # And write it back
        write_to_file "$NPMRC_FILE" .npmrc
        # Append the line to force strict version checks
        append_to_file "# force strict version checks" .npmrc
        append_to_file "engine-strict=true" .npmrc
    fi
    # Make sure that npm can access the .npmrc
    if [ "$HOST_PLATFORM" = "osx" ]; then
        $SUDOX chown -R $USER .npmrc
    else
        $SUDOX chown -R $USER:$USER_GROUP .npmrc
    fi
}

# Adds dirs to the PATH variable without duplicating entries
add_to_path() {
    case ":$PATH:" in
    *":$1:"*) : ;; # already there
    *) PATH="$1:$PATH" ;;
    esac
}

function write_to_file() {
    echo "$1" | $SUDOX tee "$2" &>/dev/null
}
function append_to_file() {
    echo "$1" | $SUDOX tee -a "$2" &>/dev/null
}

running_in_docker() {
    # Test if we're running inside a container or as github actions job while building docker container image
    if awk -F/ '$2 == "docker"' /proc/self/cgroup | read || awk -F/ '$2 == "buildkit"' /proc/self/cgroup | read || test -f /.dockerenv || test -f /run/.containerenv || test -f /opt/scripts/.docker_config/.thisisdocker; then
        return 0
    else
        return 1
    fi
}

change_npm_command_user() {
    # patches the npm command for the current user (if iobroker was installed as non-root),
    # so that it is executed as `iobroker` when inside the iobroker directory
    NPM_COMMAND_FIX_PATH=~/.iobroker/npm_command_fix
    NPM_COMMAND_FIX=$(
        cat <<-EOF
		# While inside the iobroker directory, execute npm as iobroker
		function npm() {
			__real_npm=\$(which npm)
			if [[ \$(pwd) == "$IOB_DIR"* ]]; then
				sudo -H -u $IOB_USER \$__real_npm \$*
			else
				eval \$__real_npm \$*
			fi
		}
		EOF
    )
    BASHRC_LINES=$(
        cat <<-EOF

		# Forces npm to run as $IOB_USER when inside the iobroker installation dir
		source ~/.iobroker/npm_command_fix
		EOF
    )

    mkdir -p ~/.iobroker
    write_to_file "$NPM_COMMAND_FIX" "$NPM_COMMAND_FIX_PATH"
    # Activate the change
    source "$NPM_COMMAND_FIX_PATH"

    # Make sure the bashrc file exists - it should, but you never know...
    touch ~/.bashrc
    # If .bashrc does not contain the source command, we need to add it
    sudo grep -q -E "^source ~/\.iobroker/npm_command_fix" ~/.bashrc &>/dev/null
    if [ $? -ne 0 ]; then
        echo "$BASHRC_LINES" >>~/.bashrc
    fi
}

change_npm_command_root() {
    # patches the npm command for the ROOT user (always! (independent of which user installed iobroker)),
    # so that it is executed as `iobroker` when inside the iobroker directory
    NPM_COMMAND_FIX_PATH=/root/.iobroker/npm_command_fix
    NPM_COMMAND_FIX=$(
        cat <<-EOF
		# While inside the iobroker directory, execute npm as iobroker
		function npm() {
			__real_npm=\$(which npm)
			if [[ \$(pwd) == "$IOB_DIR"* ]]; then
				sudo -H -u $IOB_USER \$__real_npm \$*
			else
				eval \$__real_npm \$*
			fi
		}
		EOF
    )
    BASHRC_LINES=$(
        cat <<-EOF

		# Forces npm to run as $IOB_USER when inside the iobroker installation dir
		source /root/.iobroker/npm_command_fix
		EOF
    )

    sudo mkdir -p /root/.iobroker
    write_to_file "$NPM_COMMAND_FIX" "$NPM_COMMAND_FIX_PATH"
    # Activate the change
    if [ "$IS_ROOT" = "true" ]; then
        source "$NPM_COMMAND_FIX_PATH"
    fi

    # Make sure the bashrc file exists - it should, but you never know...
    sudo touch /root/.bashrc
    # If .bashrc does not contain the source command, we need to add it
    sudo grep -q -E "^source /root/\.iobroker/npm_command_fix" /root/.bashrc &>/dev/null
    if [ $? -ne 0 ]; then
        append_to_file "$BASHRC_LINES" /root/.bashrc
    fi
}

enable_cli_completions() {
    # Performs the necessary configuration for CLI auto completion
    COMPLETIONS_PATH=~/.iobroker/iobroker_completions
    COMPLETIONS=$(
        cat <<-'EOF'
		iobroker_yargs_completions()
		{
			local cur_word args type_list

			cur_word="${COMP_WORDS[COMP_CWORD]}"
			args=("${COMP_WORDS[@]}")

			# ask yargs to generate completions.
			type_list=$(iobroker --get-yargs-completions "${args[@]}")
			# Commands handled by the iob wrapper itself (fix, nodejs-update, docker,
			# diag, full-update) are not known to the yargs CLI - add them when completing
			# the command word, so e.g. "iob full<TAB>" suggests "full-update".
			if [ "$COMP_CWORD" -eq 1 ]; then
				type_list="$type_list fix nodejs-update docker diag full-update"
			fi

			COMPREPLY=( $(compgen -W "${type_list}" -- ${cur_word}) )

			# if no match was found, fall back to filename completion
			if [ ${#COMPREPLY[@]} -eq 0 ]; then
			COMPREPLY=()
			fi

			return 0
		}
		complete -o default -F iobroker_yargs_completions iobroker
		complete -o default -F iobroker_yargs_completions iob
		EOF
    )
    BASHRC_LINES=$(
        cat <<-EOF

		# Enable ioBroker command auto-completion
		source ~/.iobroker/iobroker_completions
		EOF
    )

    mkdir -p ~/.iobroker
    write_to_file "$COMPLETIONS" "$COMPLETIONS_PATH"
    # Activate the change
    source "$COMPLETIONS_PATH"

    # Make sure the bashrc file exists - it should, but you never know...
    touch ~/.bashrc
    # If .bashrc does not contain the source command, we need to add it
    sudo grep -q -E "^source ~/\.iobroker/iobroker_completions" ~/.bashrc &>/dev/null
    if [ $? -ne 0 ]; then
        echo "$BASHRC_LINES" >>~/.bashrc
    fi
}

set_root_permissions() {
    file="$1"
    $SUDOX chown root:$ROOT_GROUP $file
    $SUDOX chmod 755 $file
}

make_executable() {
    file="$1"
    $SUDOX chmod 755 $file
}

change_owner() {
    user="$1"
    file="$2"
    if [ "$HOST_PLATFORM" == "osx" ]; then
        owner="$user"
    else
        owner="$user:$user"
    fi
    cmdline="$SUDOX chown"
    if [ -d $file ]; then
        # recursively chown directories
        cmdline="$cmdline -R"
    elif [ -L $file ]; then
        # change ownership of symbolic links
        cmdline="$cmdline -h"
    fi
    $cmdline $owner $file
}

function add2sudoers() {
    local xsudoers=$1
    shift
    xarry=("$@")
    for cmd in "${xarry[@]}"; do
        # Test each command if and where it is installed
        cmd_bin=$(echo $cmd | cut -d ' ' -f1)
        cmd_path=$(which $cmd_bin 2>/dev/null)
        if [ $? -eq 0 ]; then
            # Then add the command to SUDOERS_CONTENT
            full_cmd=$(echo "$cmd" | sed -e "s|$cmd_bin|$cmd_path|")
            SUDOERS_CONTENT+=$xsudoers"NOPASSWD: $full_cmd\n"
        fi
    done
}

# First line of the sudoers file in hardened mode. The fixer looks for it, so that a hardened
# installation stays hardened on "iob fix" without passing --hardened again.
# docker.sh carries a copy, so that "iob docker" leaves the docker group alone: change both together.
HARDENED_SUDOERS_MARKER="# ioBroker hardened mode: no root rights for the iobroker user"

# Returns 0 if the installation should be hardened: either --hardened was passed (IOB_HARDENED=true)
# or the existing sudoers file was written in hardened mode. The marker is read from the root-owned
# sudoers file and not from the ioBroker directory, because the iobroker user must not be able
# to switch the hardening off.
is_hardened_setup() {
    local sudoers_file="$1"
    [ "$IOB_HARDENED" = "true" ] && return 0
    $SUDOX grep -qsxF "$HARDENED_SUDOERS_MARKER" "$sudoers_file" &>/dev/null
}

create_user_linux() {
    username="$1"
    id "$username" &>/dev/null
    if [ $? -ne 0 ]; then
        # User does not exist
        $SUDOX useradd -m -s /usr/sbin/nologin "$username"
        $SUDOX chmod -R g+rx /home/"$username"
        echo "User $username created"
    fi
    # Add the current non-root user to the iobroker group so he can access the iobroker dir
    if [ "$username" != "$USER" ] && [ "$IS_ROOT" = false ]; then
        sudo usermod -a -G $username $USER
    fi

    SUDOERS_FILE="/etc/sudoers.d/iobroker"
    # In hardened mode the iobroker user gets no sudo rights at all, and only members of the
    # iobroker group (not every local user) may control the service and run the CLI
    local hardened=false
    local sudo_principal="ALL"
    if is_hardened_setup "$SUDOERS_FILE"; then
        hardened=true
        sudo_principal="%$username"
        echo "Hardened mode: the user $username gets no sudo rights"
    fi

    if [ "$hardened" = true ]; then
        SUDOERS_CONTENT="$HARDENED_SUDOERS_MARKER\n"
    else
        SUDOERS_CONTENT="$username ALL=(ALL) ALL\n"
    fi
    # Add the user to all groups we need and give him passwordless sudo privileges
    # Define which commands iobroker may execute as sudo without password
    declare -a iob_commands=(
        "shutdown" "halt" "poweroff" "reboot"
        "systemctl start" "systemctl stop"
        "mount" "umount" "systemd-run"
        "apt-get" "apt" "dpkg" "make"
        "docker"
        "ping" "fping"
        "arp-scan"
        "setcap"
        "nmcli"
        "vcgencmd"
        "cat"
        "df"
        "mysqldump"
        "ldconfig"
    )
    if [ "$hardened" != true ]; then
        add2sudoers "$username ALL=(ALL) " "${iob_commands[@]}"
    fi

    # Additionally, define which iobroker-related commands may be executed by every user
    # (in hardened mode only by members of the iobroker group)
    declare -a all_user_commands=(
        "systemctl start iobroker"
        "systemctl stop iobroker"
        "systemctl restart iobroker"
    )
    add2sudoers "$sudo_principal ALL=" "${all_user_commands[@]}"

    # Furthermore, allow all users to execute node iobroker.js as iobroker
    if [ "$IOB_USER" != "$USER" ]; then
        add2sudoers "$sudo_principal ALL=($IOB_USER) " "node $CONTROLLER_DIR/iobroker.js *"
    fi

    $SUDOX rm -f $SUDOERS_FILE
    echo -e "$SUDOERS_CONTENT" >~/temp_sudo_file
    $SUDOX visudo -c -q -f ~/temp_sudo_file &&
        $SUDOX chown root:$ROOT_GROUP ~/temp_sudo_file &&
        $SUDOX chmod 440 ~/temp_sudo_file &&
        $SUDOX mv ~/temp_sudo_file $SUDOERS_FILE &&
        echo "Created $SUDOERS_FILE"
    # Add the user to all groups if they exist
    declare -a groups=(
        audio
        bluetooth
        dialout
        docker
        gpio
        i2c
        plugdev
        redis
        tty
        video
    )
    for grp in "${groups[@]}"; do
        # Membership in the docker group is equivalent to root rights
        if [ "$grp" = "docker" ] && [ "$hardened" = true ]; then
            if getent group docker &>/dev/null; then
                # gpasswd/pw exit non-zero when the user is not a member, which is exactly the
                # state we want, so the outcome is verified instead of the exit code. Being in
                # the docker group is equivalent to root, so a hardened setup must not keep it.
                $SUDOX gpasswd -d "$username" docker &>/dev/null || true
                # The verification must not fail open: if "id" cannot resolve the user, its
                # output is empty and a plain grep would read that as "not a member" and let a
                # hardened setup report success. Capture the status separately and stop when
                # membership cannot be established either way.
                local user_groups
                if ! user_groups=$(id -nG "$username" 2>/dev/null); then
                    echo "ERROR: cannot read the group membership of $username."
                    echo "Hardened mode cannot be verified, so the installation is stopped."
                    exit 1
                fi
                if printf '%s\n' "$user_groups" | tr ' ' '\n' | grep -qx docker; then
                    echo "ERROR: could not remove $username from the docker group."
                    echo "Membership there is equivalent to root rights, so this installation is NOT hardened."
                    echo "Remove it manually ($SUDOX gpasswd -d $username docker) and run the fixer again."
                    exit 1
                fi
            fi
            continue
        fi
        getent group $grp &>/dev/null && $SUDOX usermod -a -G $grp $username
    done
}

create_user_freebsd() {
    username="$1"
    id "$username" &>/dev/null
    if [ $? -ne 0 ]; then
        # User does not exist
        $SUDOX pw useradd -m -s /usr/sbin/nologin -n "$username"
    fi
    SUDOERS_FILE="/usr/local/etc/sudoers.d/iobroker"
    # In hardened mode the iobroker user gets no sudo rights at all, and only members of the
    # iobroker group (not every local user) may control the service and run the CLI
    local hardened=false
    local sudo_principal="ALL"
    if is_hardened_setup "$SUDOERS_FILE"; then
        hardened=true
        sudo_principal="%$username"
        echo "Hardened mode: the user $username gets no sudo rights"
    fi

    # Add the user to all groups we need and give him passwordless sudo privileges
    # Define which commands may be executed as sudo without password
    if [ "$hardened" = true ]; then
        SUDOERS_CONTENT="$HARDENED_SUDOERS_MARKER\n"
    else
        SUDOERS_CONTENT="$username ALL=(ALL) ALL\n"
    fi
    # Add the user to all groups we need and give him passwordless sudo privileges
    # Define which commands iobroker may execute as sudo without password
    declare -a iob_commands=(
        "shutdown" "halt" "poweroff" "reboot"
        "service iobroker start" "service iobroker stop"
        "mount" "umount" "systemd-run"
        "pkg" "make"
        "docker"
        "ping" "fping"
        "arp-scan"
        "setcap"
        "nmcli"
        "vcgencmd"
        "cat"
        "df"
        "mysqldump"
        "ldconfig"
    )
    if [ "$hardened" != true ]; then
        add2sudoers "$username ALL=(ALL) " "${iob_commands[@]}"
    fi

    # Additionally, define which iobroker-related commands may be executed by every user
    # (in hardened mode only by members of the iobroker group)
    declare -a all_user_commands=(
        "service iobroker start"
        "service iobroker stop"
        "service iobroker restart"
    )
    add2sudoers "$sudo_principal ALL=" "${all_user_commands[@]}"

    # Furthermore, allow all users to execute node iobroker.js as iobroker
    if [ "$IOB_USER" != "$USER" ]; then
        add2sudoers "$sudo_principal ALL=($IOB_USER) " "node $CONTROLLER_DIR/iobroker.js *"
    fi

    $SUDOX rm -f $SUDOERS_FILE
    echo -e "$SUDOERS_CONTENT" >~/temp_sudo_file
    $SUDOX visudo -c -q -f ~/temp_sudo_file &&
        $SUDOX chown root:$ROOT_GROUP ~/temp_sudo_file &&
        $SUDOX chmod 440 ~/temp_sudo_file &&
        $SUDOX mv ~/temp_sudo_file $SUDOERS_FILE &&
        echo "Created $SUDOERS_FILE"

    # Add the user to all groups if they exist
    declare -a groups=(
        audio
        bluetooth
        dialout
        docker
        gpio
        i2c
        plugdev
        redis
        tty
        video
    )
    for grp in "${groups[@]}"; do
        # Membership in the docker group is equivalent to root rights
        if [ "$grp" = "docker" ] && [ "$hardened" = true ]; then
            if getent group docker &>/dev/null; then
                # gpasswd/pw exit non-zero when the user is not a member, which is exactly the
                # state we want, so the outcome is verified instead of the exit code. Being in
                # the docker group is equivalent to root, so a hardened setup must not keep it.
                $SUDOX pw group mod docker -d "$username" &>/dev/null || true
                # The verification must not fail open: if "id" cannot resolve the user, its
                # output is empty and a plain grep would read that as "not a member" and let a
                # hardened setup report success. Capture the status separately and stop when
                # membership cannot be established either way.
                local user_groups
                if ! user_groups=$(id -nG "$username" 2>/dev/null); then
                    echo "ERROR: cannot read the group membership of $username."
                    echo "Hardened mode cannot be verified, so the installation is stopped."
                    exit 1
                fi
                if printf '%s\n' "$user_groups" | tr ' ' '\n' | grep -qx docker; then
                    echo "ERROR: could not remove $username from the docker group."
                    echo "Membership there is equivalent to root rights, so this installation is NOT hardened."
                    echo "Remove it manually ($SUDOX pw group mod docker -d $username) and run the fixer again."
                    exit 1
                fi
            fi
            continue
        fi
        getent group $grp && $SUDOX pw group mod $grp -m $username
    done
}

fix_dir_permissions() {
    # Give the user access to all necessary directories
    # When autostart is enabled, we need to fix the permissions so that `iobroker` can access it
    echo "Fixing directory permissions..."

    change_owner $IOB_USER $IOB_DIR
    # These commands are only for the fixer
    if [ "$FIXER_VERSION" != "" ]; then
        # ioBroker install dir
        change_owner $IOB_USER $IOB_DIR
        # and the npm cache dir
        if [ -d "/home/$IOB_USER/.npm" ]; then
            change_owner $IOB_USER "/home/$IOB_USER/.npm"
        fi
    fi

    if [ "$IS_ROOT" != true ]; then
        sudo usermod -a -G $IOB_USER $USER
    fi
    # Give the iobroker group write access to all files by setting the default ACL
    $SUDOX setfacl -Rdm g:$IOB_USER:rwx $IOB_DIR &>/dev/null && $SUDOX setfacl -Rm g:$IOB_USER:rwx $IOB_DIR &>/dev/null
    if [ $? -ne 0 ]; then
        # We cannot rely on default permissions on this system
        echo "${yellow}This system does not support setting default permissions.${normal}"
        echo "${yellow}Do not use npm to manually install adapters unless you know what you are doing!${normal}"
        echo "ACL enabled: false" | $SUDOX tee -a "$INSTALLER_INFO_FILE"
    else
        echo "ACL enabled: true" | $SUDOX tee -a "$INSTALLER_INFO_FILE"
    fi
}

install_nodejs() {
    print_bold "Installing Node.js $NODE_MAJOR..."

    if [ "$INSTALL_CMD" = "yum" ] || [ "$INSTALL_CMD" = "dnf" ]; then
        $SUDOX rm -f /etc/yum.repos.d/nodesource*.repo
        REPO_DIR="/etc/yum.repos.d"
        SYS_ARCH=$(uname -m)
        NODEJS_REPO_CONTENT="[nodesource-nodejs]
name=Node.js Packages for Linux RPM based distros - $SYS_ARCH
baseurl=https://rpm.nodesource.com/pub_${NODE_MAJOR}.x/nodistro/nodejs/$SYS_ARCH
priority=9
enabled=1
gpgcheck=1
gpgkey=https://rpm.nodesource.com/gpgkey/ns-operations-public.key
module_hotfixes=1"

        if [ "$IS_ROOT" = true ]; then
            echo "$NODEJS_REPO_CONTENT" | tee $REPO_DIR/nodesource-nodejs.repo >/dev/null
            $INSTALL_CMD makecache --disablerepo="*" --enablerepo="nodesource-nodejs"
            $INSTALL_CMD $INSTALL_CMD_ARGS nodejs
        else
            echo "$NODEJS_REPO_CONTENT" | $SUDOX tee $REPO_DIR/nodesource-nodejs.repo >/dev/null
            $SUDOX $INSTALL_CMD makecache --disablerepo="*" --enablerepo="nodesource-nodejs"
            $SUDOX $INSTALL_CMD $INSTALL_CMD_ARGS nodejs
        fi
    elif [ "$INSTALL_CMD" = "pkg" ]; then
        $SUDOX $INSTALL_CMD $INSTALL_CMD_ARGS node
    elif [ "$INSTALL_CMD" = "brew" ]; then
        echo "${red}Cannot install Node.js using brew.${normal}"
        echo "Please download Node.js from $NODE_JS_BREW_URL"
        echo "Then try to install ioBroker again!"
        exit 1
    else
        if [ "$IS_ROOT" = true ]; then
            $INSTALL_CMD update >/dev/null 2>&1
            $INSTALL_CMD $INSTALL_CMD_ARGS ca-certificates curl gnupg >/dev/null 2>&1
            mkdir -p /usr/share/keyrings
            rm -f /usr/share/keyrings/nodesource.gpg >/dev/null 2>&1
            rm -f /etc/apt/keyrings/nodesource.gpg >/dev/null 2>&1
            curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | gpg --dearmor -o /usr/share/keyrings/nodesource.gpg
            chmod 644 /usr/share/keyrings/nodesource.gpg
            arch=$(dpkg --print-architecture)
            if [ "$arch" != "amd64" ] && [ "$arch" != "arm64" ]; then
                echo -e "Unsupported architecture: $arch. Only amd64 and arm64 are supported."
            fi

#   echo "deb [arch=$arch signed-by=/usr/share/keyrings/nodesource.gpg] https://deb.nodesource.com/node_${NODE_MAJOR}.x nodistro main" | $SUDOX tee /etc/apt/sources.list.d/nodesource.list > /dev/null
rm /etc/apt/sources.list.d/nodesource.* 2>/dev/null
    cat <<EOF | tee /etc/apt/sources.list.d/nodesource.sources > /dev/null
Types: deb
URIs: https://deb.nodesource.com/node_$NODE_MAJOR.x
Suites: nodistro
Components: main
Architectures: $arch
Signed-By: /usr/share/keyrings/nodesource.gpg
EOF


# Nodejs Config
echo "Package: nodejs" | tee /etc/apt/preferences.d/nodejs > /dev/null
echo "Pin: origin deb.nodesource.com" | tee -a /etc/apt/preferences.d/nodejs > /dev/null
echo "Pin-Priority: 1001" | tee -a /etc/apt/preferences.d/nodejs > /dev/null

        else
            $SUDOX $INSTALL_CMD update >/dev/null 2>&1
            $SUDOX $INSTALL_CMD $INSTALL_CMD_ARGS ca-certificates curl gnupg >/dev/null 2>&1
            $SUDOX mkdir -p /usr/share/keyrings
            $SUDOX rm /usr/share/keyrings/nodesource.gpg >/dev/null 2>&1
            $SUDOX rm /etc/apt/keyrings/nodesource.gpg >/dev/null 2>&1
            curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | $SUDOX gpg --dearmor -o /usr/share/keyrings/nodesource.gpg
            $SUDOX chmod 644 /usr/share/keyrings/nodesource.gpg
            arch=$(dpkg --print-architecture)

    if [ "$arch" != "amd64" ] && [ "$arch" != "arm64" ]; then
      echo -e "Unsupported architecture: $arch. Only amd64 and arm64 are supported."
    fi

#   echo "deb [arch=$arch signed-by=/usr/share/keyrings/nodesource.gpg] https://deb.nodesource.com/node_${NODE_MAJOR}.x nodistro main" | $SUDOX tee /etc/apt/sources.list.d/nodesource.list > /dev/null
$SUDOX rm /etc/apt/sources.list.d/nodesource.* 2>/dev/null
    cat <<EOF | $SUDOX tee /etc/apt/sources.list.d/nodesource.sources > /dev/null
Types: deb
URIs: https://deb.nodesource.com/node_$NODE_MAJOR.x
Suites: nodistro
Components: main
Architectures: $arch
Signed-By: /usr/share/keyrings/nodesource.gpg
EOF


# Nodejs Config
echo "Package: nodejs" | $SUDOX tee /etc/apt/preferences.d/nodejs > /dev/null
echo "Pin: origin deb.nodesource.com" | $SUDOX tee -a /etc/apt/preferences.d/nodejs > /dev/null
echo "Pin-Priority: 1001" | $SUDOX tee -a /etc/apt/preferences.d/nodejs > /dev/null

        fi
    fi
    install_package nodejs

    # Check if nodejs is now installed
    if [[ $(which "node" 2>/dev/null) != *"/node" ]]; then
        echo "${red}Cannot install Node.js! Please install it manually.${normal}"
        exit 1
    else
        echo "${bold}Node.js installed successfully!${normal}"
    fi
}

detect_ip_address() {
    # Detect IP address - ensure only one IP is returned
    local IP
    IP_COMMAND=$(type "ip" &>/dev/null && echo "ip addr show" || echo "ifconfig")
    # Keyed on the command actually used, not on the platform: ifconfig (macOS, FreeBSD,
    # and any Linux without iproute2) prints "inet 10.0.0.5 netmask ...", while
    # "ip addr show" prints "inet 10.0.0.5/24 ...". FreeBSD used to take the CIDR branch,
    # which never matches, so the installer ended with "Open http://:8081".
    if [ "$IP_COMMAND" = "ifconfig" ]; then
        IP=$($IP_COMMAND | grep inet | grep -v inet6 | grep -v 127.0.0.1 | grep -Eo "([0-9]+\.){3}[0-9]+" | head -1)
    else
        IP=$($IP_COMMAND | grep inet | grep -v inet6 | grep -v 127.0.0.1 | grep -Eo "([0-9]+\.){3}[0-9]+\/[0-9]+" | cut -d "/" -f1 | head -1)
    fi
    # Ensure we return only the first IP address, removing any potential newlines or extra content
    IP=$(echo "$IP" | head -1 | tr -d '\n\r' | awk '{print $1}')
    echo "$IP"
}

# Waits until Redis answers on the address that configure_iobroker_redis writes into iobroker.json
wait_for_redis() {
    local i
    for i in {1..30}; do
        if redis-cli -h 127.0.0.1 -p 6379 ping 2>/dev/null | grep -q PONG; then
            return 0
        fi
        sleep 1
    done
    echo "${red}Redis does not answer on 127.0.0.1:6379, cannot continue the installation with --redis.${normal}"
    return 1
}

install_redis() {
    echo "Installing and configuring Redis..."

    # Install Redis server
    if [ "$HOST_PLATFORM" = "linux" ]; then
        install_package redis-server

        # Configure Redis. Tested via sudo: /etc/redis is not readable for a normal user, so a
        # plain -f skipped this block on every installation that was not started as root.
        REDIS_CONF="/etc/redis/redis.conf"
        if $SUDOX test -f "$REDIS_CONF"; then
            echo "Configuring Redis..."

            # Backup original config
            $SUDOX cp "$REDIS_CONF" "$REDIS_CONF.backup"

            # Configure bind to localhost and potentially other interfaces
            $SUDOX sed -i 's/^bind 127.0.0.1 ::1/bind 127.0.0.1/' "$REDIS_CONF"
        else
            echo "Warning: Redis configuration file not found at $REDIS_CONF"
        fi

        # Detect init system and enable/start Redis service
        if [[ $(ps -p 1 -o comm=) = "systemd" ]] &>/dev/null; then
            $SUDOX systemctl enable redis-server
            $SUDOX systemctl start redis-server
        elif [[ -f /etc/init.d/cron && ! -L /etc/init.d/cron ]]; then
            $SUDOX service redis-server start
            $SUDOX update-rc.d redis-server defaults
        fi
    elif [ "$HOST_PLATFORM" = "osx" ]; then
        # macOS installation
        if command -v brew >/dev/null 2>&1; then
            brew install redis
            brew services start redis
        else
            echo "Homebrew not found. Please install Redis manually on macOS"
        fi
    elif [ "$HOST_PLATFORM" = "freebsd" ]; then
        # FreeBSD installation
        install_package redis
        $SUDOX sysrc redis_enable=YES
        $SUDOX service redis start
    fi

    # The Redis databases are initialized at the end of the installer, which has no way to
    # work without a running Redis. Stop here with a clear message rather than there.
    wait_for_redis || return 1
    echo "Redis installed and running"
}

configure_iobroker_redis() {
    echo "Configuring ioBroker to use Redis..."

    local IOB_CONFIG_FILE="$IOB_DIR/iobroker-data/iobroker.json"
    if [ ! -d "$IOB_DIR/iobroker-data" ]; then
        mkdir -p "$IOB_DIR/iobroker-data"
        change_owner "$IOB_USER" "$IOB_DIR/iobroker-data"
    fi

    # The caller ensures that the controller settings exist before the Redis
    # backend is merged in: in installer.sh "setup first" runs first and this
    # function is called only afterwards.

    # Merge objects/states into the existing config instead of overwriting the
    # file, so the settings created by "setup first" are kept.
    # unquoted on purpose: IOB_NODE_CMDLINE may carry a sudo prefix
    # shellcheck disable=SC2086
    if ! REDIS_CONFIG_OUTPUT=$($IOB_NODE_CMDLINE -e '
        const fs = require("fs");
        const file = process.argv[1];
        const config = JSON.parse(fs.readFileSync(file, "utf8"));
        config.objects = { type: "redis", host: "127.0.0.1", port: 6379, options: { db: 0 } };
        config.states = { type: "redis", host: "127.0.0.1", port: 6379, options: { db: 1 } };
        fs.writeFileSync(file, JSON.stringify(config, null, 2) + "\n");
    ' "$IOB_CONFIG_FILE" 2>&1); then
        echo "Configuring ioBroker to use Redis failed. Output:"
        printf '%s\n' "$REDIS_CONFIG_OUTPUT" >&2
        return 1
    fi
    change_owner "$IOB_USER" "$IOB_CONFIG_FILE"

    echo "ioBroker configured to use Redis backend"
}

set_valid_redis_locale() {
    # Dynamically detect the redis-server service file path
    local REDIS_SERVICE_FILE
    REDIS_SERVICE_FILE=$(systemctl show -p FragmentPath redis-server 2>/dev/null | cut -d= -f2)
    # Check if redis is installed
    if [ -n "$REDIS_SERVICE_FILE" ] && [ -f "$REDIS_SERVICE_FILE" ]; then
        # Check if redis is used by ioBroker
        if grep -q "\"type\": \"redis\"" "$IOB_DIR/iobroker-data/iobroker.json" 2>/dev/null; then
            # Check if the redis service file already contains the LC_ALL setting
            if ! grep -q "LC_ALL" "$REDIS_SERVICE_FILE"; then
                $SUDOX sed -i '/\[Service\]/a Environment="LC_ALL=C"' "$REDIS_SERVICE_FILE"
                $SUDOX systemctl daemon-reload
                $SUDOX systemctl restart redis-server
            fi
        fi
    fi
}

echo "library: loaded"
