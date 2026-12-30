#!/usr/bin/env bash
# ==============================================================================
#  NovaPanel - server management console
#  Install, run, repair and back up your panel.   bash novapanel.sh help
# ==============================================================================
set -euo pipefail
export HOME="${HOME:-/root}"   # cron and systemd can start us without it

NOVA_VERSION="2.1.0"
NODE_PINNED="22.20.0"
APP_NAME_PM2="novapanel"
TUNNEL_PM2="novapanel-tunnel"
LEGACY_PM2=("ptero-js" "ptero-js-cloudflared")
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -n "${APP_DIR:-}" ]]; then APP_DIR="${APP_DIR%/}"
elif [[ -f "$SRC_DIR/app.ts" ]]; then APP_DIR="$SRC_DIR"
else APP_DIR="/opt/novapanel"; fi
# Kept in your home folder: a fixed name in /tmp can be hijacked by another user.
LOG_FILE="${NOVA_LOG:-${XDG_STATE_HOME:-$HOME/.local/state}/novapanel/setup.log}"
ASSUME_YES="${NOVA_YES:-0}"

# ---------------------------------------------------------------- look & feel --
# Change the look with:  bash novapanel.sh theme <name> ["Brand Name"]
THEMES=(nova neon matrix arctic amber mono)
THEME_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/novapanel/style"

TTY=0; [[ -t 1 && "${TERM:-dumb}" != "dumb" && -z "${NO_COLOR:-}" ]] && TTY=1
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in *[Uu][Tt][Ff]*) UTF=1 ;; *) UTF=0 ;; esac
[[ "${NOVA_ASCII:-0}" == 1 ]] && UTF=0
TRUECOLOR=0; [[ "${COLORTERM:-}" == *truecolor* || "${COLORTERM:-}" == *24bit* ]] && TRUECOLOR=1

valid_theme() { local t; for t in "${THEMES[@]}"; do [[ "$t" == "$1" ]] && return 0; done; return 1; }
clean_brand() { local b="${1//[^A-Za-z0-9 ]/}"; printf '%s' "${b:0:14}"; }

# paint "R;G;B" 256code [fg|bg] -> escape sequence
paint() {
    local layer=38; [[ "${3:-fg}" == bg ]] && layer=48
    if (( TRUECOLOR )); then printf '\e[%s;2;%sm' "$layer" "$1"; else printf '\e[%s;5;%sm' "$layer" "$2"; fi
}

GRAD=()
apply_theme() {
    local saved_theme="" saved_brand=""
    if [[ -r "$THEME_FILE" ]]; then { IFS= read -r saved_theme; IFS= read -r saved_brand; } <"$THEME_FILE" || true; fi
    THEME="${NOVA_THEME:-$saved_theme}"; valid_theme "$THEME" || THEME=nova
    BRAND="$(clean_brand "${NOVA_BRAND:-$saved_brand}")"; [[ -n "${BRAND// /}" ]] || BRAND="Nova"

    # five logo rows (truecolor:256), top to bottom; row 1 = section A, row 4 = section B
    local g
    case "$THEME" in
        nova)   g="167;119;255:135 196;160;255:141 222;190;255:183 255;204;0:220 255;149;0:208" ;;
        neon)   g="34;211;238:45 103;190;245:75 167;160;240:147 220;130;210:176 244;114;182:205" ;;
        matrix) g="190;242;100:155 134;239;130:120 74;222;128:78 34;197;94:41 22;163;74:35" ;;
        arctic) g="239;246;255:255 191;219;254:153 147;197;253:111 96;165;250:75 59;130;246:69" ;;
        amber)  g="254;240;138:228 253;224;71:221 251;191;36:214 251;146;60:208 234;88;12:202" ;;
        mono)   g="250;250;250:255 229;229;229:254 200;200;200:251 170;170;170:248 140;140;140:245" ;;
    esac

    GRAD=()
    if (( TTY )); then
        R=$'\e[0m' B=$'\e[1m'
        local s; for s in $g; do GRAD+=("$(paint "${s%:*}" "${s#*:}")"); done
        V="${GRAD[0]}" C="${GRAD[3]}"
        G="$(paint "74;222;128" 78)" Y="$(paint "250;204;21" 220)" E="$(paint "248;113;113" 203)"
        M="$(paint "138;138;150" 245)" W="$(paint "244;244;245" 255)"
        XBTN="$(paint "220;38;38" 160 bg)$(paint "255;255;255" 231)$B"
    else
        R="" B="" V="" C="" G="" Y="" E="" M="" W="" XBTN=""
        GRAD=("" "" "" "" "")
    fi
}
apply_theme

if (( UTF )); then
    I_OK="✔" I_NO="✖" I_WARN="▲" I_DOT="●" I_SEC="◆" I_PTR="❯" I_LINE="─" I_HEAVY="━"
    I_TEE="├─" I_END="└─" I_PIX="█" I_FILL="█" I_VOID="░"
    SPIN=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
else
    I_OK="+" I_NO="x" I_WARN="!" I_DOT="*" I_SEC="*" I_PTR=">" I_LINE="-" I_HEAVY="="
    I_TEE="|-" I_END="\`-" I_PIX="#" I_FILL="#" I_VOID="."
    SPIN=('|' '/' '-' '\')
fi

WIDTH=58
term_cols() {
    local c=""
    # ask the terminal itself: inside $(...) stdout is a pipe, so "-t 1" would always be false
    c="$( { stty size </dev/tty | awk '{print $2}'; } 2>/dev/null || true)"
    [[ "$c" =~ ^[0-9]+$ ]] && (( c > 0 )) || c="${COLUMNS:-80}"
    echo "$c"
}

n="$(term_cols)"; (( n - 4 < WIDTH && n > 24 )) && WIDTH=$(( n - 4 )); unset n

say()  { printf '  %s\n' "$*"; }
ok()   { printf '  %s%s%s  %s\n' "$G" "$I_OK" "$R" "$*"; }
warn() { printf '  %s%s%s  %s\n' "$Y" "$I_WARN" "$R" "$*"; }
err()  { printf '  %s%s%s  %s\n' "$E" "$I_NO" "$R" "$*" >&2; }
hint() { printf '     %s%s%s\n' "$M" "$*" "$R"; }

repeat() { local s="" i; for ((i = 0; i < $2; i++)); do s+="$1"; done; printf '%s' "$s"; }
divider() { printf '  %s%s%s\n' "$M" "$(repeat "${1:-$I_LINE}" "$WIDTH")" "$R"; }
section() { printf '\n  %s%s %s%s\n' "${2:-$V}$B" "$I_SEC" "${1^^}" "$R"; }

# 5x5 pixel font: each row is a 5-bit number
declare -A FONT=(
    [A]="14 17 31 17 17" [B]="30 17 30 17 30" [C]="15 16 16 16 15" [D]="30 17 17 17 30" [E]="31 16 30 16 31"
    [F]="31 16 30 16 16" [G]="15 16 19 17 15" [H]="17 17 31 17 17" [I]="31 4 4 4 31"    [J]="7 2 2 18 12"
    [K]="17 18 28 18 17" [L]="16 16 16 16 31" [M]="17 27 21 17 17" [N]="17 25 21 19 17" [O]="14 17 17 17 14"
    [P]="30 17 30 16 16" [Q]="14 17 21 18 13" [R]="30 17 30 18 17" [S]="15 16 14 1 30"  [T]="31 4 4 4 4"
    [U]="17 17 17 17 14" [V]="17 17 17 10 4"  [W]="17 17 21 27 17" [X]="17 10 4 10 17"  [Y]="17 10 4 4 4"
    [Z]="31 2 4 8 31"    [0]="14 19 21 25 14" [1]="4 12 4 4 14"    [2]="30 1 14 16 31"  [3]="30 1 14 1 30"
    [4]="18 18 31 2 2"   [5]="31 16 30 1 30"  [6]="14 16 30 17 14" [7]="31 1 2 4 4"     [8]="14 17 14 17 14"
    [9]="14 17 15 1 14"  [" "]="0 0 0 0 0"
)

logo() {
    local word="${BRAND^^}" n cols px=2 row i bit line rows=()
    n=${#word}; cols="$(term_cols)"
    (( n * 12 + 2 > cols )) && px=1
    if (( n * (5 * px + 2) + 2 > cols )); then printf '  %s%s%s\n' "${GRAD[0]}$B" "$word" "$R"; return 0; fi
    for row in 0 1 2 3 4; do
        line=""
        for ((i = 0; i < n; i++)); do
            read -r -a rows <<<"${FONT[${word:i:1}]}"
            for bit in 16 8 4 2 1; do
                if (( rows[row] & bit )); then line+="$(repeat "$I_PIX" $px)"; else line+="$(repeat ' ' $px)"; fi
            done
            line+="  "
        done
        printf '  %s%s%s\n' "${GRAD[row]}" "$line" "$R"
    done
}

clear_screen() { if (( TTY )); then printf '\e[H\e[2J\e[3J'; fi; }

banner() {
    clear_screen; printf '\n'; logo
    printf '\n  %s%s PANEL%s %s- your servers, your rules%s   %sv%s%s\n' "$W$B" "${BRAND^^}" "$R" "$M" "$R" "$C" "$NOVA_VERSION" "$R"
    divider "$I_HEAVY"
}

# compact header used by every command screen
title() {
    clear_screen
    printf '\n  %s%s %s%s %s/ %s%s\n' "$V$B" "$I_SEC" "${BRAND^^}" "$R" "$M" "$R$W$B${1^^}" "$R"
    [[ -n "${2:-}" ]] && printf '    %s%s%s\n' "$M" "$2" "$R"
    divider "$I_HEAVY"
}

# a block of "label value" rows drawn as a tree
CARD=()
card_open() { CARD=(); section "$1" "${2:-$C}"; }
card_kv()   { CARD+=("$(printf '%s%-12s%s %s' "$M" "$1" "$R" "$2")"); }
card_close() {
    local i n=${#CARD[@]} t
    for ((i = 0; i < n; i++)); do
        t="$I_TEE"; (( i == n - 1 )) && t="$I_END"
        printf '  %s%s%s %s\n' "$M" "$t" "$R" "${CARD[i]}"
    done
    CARD=()
}

progress_bar() { # progress_bar done total
    local size=20 full
    full=$(( $1 * size / $2 ))
    printf '%s%s%s%s%s' "$V" "$(repeat "$I_FILL" "$full")" "$M" "$(repeat "$I_VOID" $((size - full)))" "$R"
}

init_log() { mkdir -p "$(dirname "$LOG_FILE")"; (umask 077; : >"$LOG_FILE"); chmod 600 "$LOG_FILE"; }

kill_tree() { # background steps ignore Ctrl+C, so stop them and their children by hand
    local child
    for child in $(awk -v p="$1" '{pid=$1; sub(/^.*\) /, ""); if ($2 == p) print pid}' /proc/[0-9]*/stat 2>/dev/null || true); do
        kill_tree "$child"
    done
    kill "$1" 2>/dev/null || true
}

# run_step "label" command...  - progress animation, output goes to the log, stops on failure
STEP_NOW=0 STEP_TOTAL=0
run_step() {
    local label="$1"; shift
    local rc=0 i=0 pid began=$SECONDS tag=""
    if (( STEP_TOTAL )); then
        STEP_NOW=$((STEP_NOW + 1))
        tag="$(printf '%2d/%-2d ' "$STEP_NOW" "$STEP_TOTAL")"
    fi
    [[ -f "$LOG_FILE" ]] || init_log
    printf '\n### %s\n' "$label" >>"$LOG_FILE"
    ( set -e; "$@" ) >>"$LOG_FILE" 2>&1 &
    pid=$!
    trap 'kill_tree "$pid"; printf "\e[?25h\n"; exit 130' INT TERM
    if (( TTY )); then
        printf '\e[?25l'
        while kill -0 "$pid" 2>/dev/null; do
            printf '\r\e[K  %s%s%s  %s%s%s%s %s%ss%s' "$V" "${SPIN[i++ % ${#SPIN[@]}]}" "$R" "$M" "$tag" "$R" "$label" "$M" "$((SECONDS - began))" "$R"
            if (( STEP_TOTAL )); then printf '\n\e[K     %s %s%d%%%s\r\e[1A' "$(progress_bar $((STEP_NOW - 1)) "$STEP_TOTAL")" "$M" $(( (STEP_NOW - 1) * 100 / STEP_TOTAL )) "$R"; fi
            sleep 0.12
        done
        printf '\r\e[J\e[?25h'
    fi
    wait "$pid" || rc=$?
    trap - INT TERM
    if (( rc == 0 )); then
        local dots=$(( 40 - ${#label} - ${#tag} )); (( dots < 2 )) && dots=2
        printf '  %s%s%s  %s%s%s%s %s%s %ss%s\n' "$G" "$I_OK" "$R" "$M" "$tag" "$R" "$label" "$M" "$(repeat . "$dots")" "$((SECONDS - began))" "$R"
        return 0
    fi
    err "$tag$label"
    hint "Last lines of ${LOG_FILE}:"
    tail -n 15 "$LOG_FILE" | sed 's/^/      /' >&2
    return "$rc"
}

# --------------------------------------------------------------------- prompts --
ask() { # ask VAR "Question" "default"
    local __v="$1" q="$2" def="${3:-}" a=""
    if [[ "$ASSUME_YES" == 1 ]]; then printf -v "$__v" '%s' "$def"; return 0; fi
    read -r -p "  ${V}${I_PTR}${R} ${q}${def:+ ${M}[${def}]${R}}  " a || { err "No input."; exit 1; }
    printf -v "$__v" '%s' "${a:-$def}"
}
confirm() { # confirm "Question" y|n
    local def="${2:-y}" a=""
    if [[ "$ASSUME_YES" == 1 ]]; then [[ "$def" == y ]]; return; fi
    read -r -p "  ${V}${I_PTR}${R} $1 ${M}$([[ $def == y ]] && echo '[Y/n]' || echo '[y/N]')${R} " a || return 1
    a="${a:-$def}"; [[ "${a,,}" == y || "${a,,}" == yes ]]
}

read_key() { # one key press into KEY; arrow keys and other escape codes are ignored
    local rest=""
    IFS= read -rsn1 KEY || return 1
    if [[ "$KEY" == $'\e' ]]; then IFS= read -rsn5 -t 0.05 rest || true; [[ -z "$rest" ]] || KEY="?"; fi
}

# choose "item|description"...  -> sets CHOICE (index), returns 1 on back
CHOICE=0 KEY=""
choose() {
    local items=("$@") n=$# i t
    printf '\n'
    for i in "${!items[@]}"; do
        t="$I_TEE"; (( i == n - 1 )) && t="$I_END"
        printf '  %s%s%s %s[%d]%s %-14s %s%s%s\n' "$M" "$t" "$R" "$W$B" "$((i + 1))" "$R" "${items[i]%%|*}" "$M" "${items[i]#*|}" "$R"
    done
    printf '\n  %s 0  BACK %s\n\n' "$XBTN" "$R"
    while true; do
        printf '\r  %s%s%s Press a number  ' "$V" "$I_PTR" "$R"
        if [[ -t 0 ]]; then read_key || return 1; else read -r KEY || return 1; fi
        case "$KEY" in
            0|q|Q|$'\e') printf '\n'; return 1 ;;
            [1-9]) if (( KEY <= n )); then CHOICE=$((KEY - 1)); printf '%s\n' "$KEY"; return 0; fi ;;
        esac
        [[ -t 0 ]] || return 1
    done
}

# ------------------------------------------------------------------- detection --
as_root() {
    if [[ $(id -u) -eq 0 ]]; then "$@"
    elif command -v sudo >/dev/null 2>&1; then sudo "$@"
    else echo "root or sudo is required for: $*" >&2; return 1; fi
}
prime_sudo() { # ask for the password before any spinner hides the prompt
    if [[ $(id -u) -ne 0 ]] && command -v sudo >/dev/null 2>&1; then sudo -v || warn "sudo unavailable"; fi
}
use_runtime_path() {
    local d
    for d in "$APP_DIR/runtime/bin" "$APP_DIR/runtime/node/bin"; do
        [[ -d "$d" && ":$PATH:" != *":$d:"* ]] && PATH="$d:$PATH"
    done
    export PATH
}
node_bin() {
    local c v
    for c in "$APP_DIR/runtime/node/bin/node" "$(command -v node 2>/dev/null || true)"; do
        [[ -n "$c" && -x "$c" ]] || continue
        # node:sqlite works without a flag from 22.13
        v="$("$c" -p 'const [a,b]=process.versions.node.split(".").map(Number); a*1000+b' 2>/dev/null || echo 0)"
        (( v >= 22013 )) && { echo "$c"; return 0; }
    done
    return 1
}
java_major() { "$1" -version 2>&1 | sed -n 's/.*version "\([0-9]*\).*/\1/p' | head -n1; }
java_bin() { # newest Java that can run current Minecraft (21 or later)
    local c v best="" top=20
    for c in "$APP_DIR"/runtime/java/*/bin/java "$(command -v java 2>/dev/null || true)"; do
        [[ -n "$c" && -x "$c" ]] || continue
        v="$(java_major "$c" || true)"
        [[ "$v" =~ ^[0-9]+$ ]] && (( v > top )) && { top=$v; best="$c"; }
    done
    [[ -n "$best" ]] && echo "$best"
}
# pm2 is a Node script: PATH must be set in THIS shell, not only inside $(pm2_bin)
use_runtime_path
pm2_bin() { command -v pm2 2>/dev/null; }

# pm2_info NAME -> "status|restarts|memoryMB|cwd"
pm2_info() {
    local p n
    p="$(pm2_bin)" || { echo "no-pm2|0|0|"; return 0; }
    n="$(node_bin)" || { echo "unknown|0|0|"; return 0; }
    "$p" jlist 2>/dev/null | "$n" -e '
        let s = "";
        process.stdin.on("data", (d) => (s += d)).on("end", () => {
            let a;
            const at = s.search(/\[\s*(\{|\])/);
            try { a = JSON.parse(s.slice(at)).find((x) => x.name === process.argv[1]); } catch {}
            const e = (a && a.pm2_env) || {};
            console.log([a ? e.status : "not-added", e.restart_time || 0, Math.round(((a && a.monit && a.monit.memory) || 0) / 1048576), e.pm_cwd || ""].join("|"));
        });' "$1" || echo "unknown|0|0|"
}
pm2_state() { local i; i="$(pm2_info "${1:-$APP_NAME_PM2}")"; echo "${i%%|*}"; }

state_badge() {
    case "$1" in
        online)    printf '%s%s Online%s' "$G" "$I_DOT" "$R" ;;
        errored)   printf '%s%s Error, run Doctor%s' "$E" "$I_DOT" "$R" ;;
        stopped|stopping) printf '%s%s Stopped%s' "$Y" "$I_DOT" "$R" ;;
        launching|"waiting restart") printf '%s%s Starting%s' "$Y" "$I_DOT" "$R" ;;
        not-added) printf '%s%s Not started%s' "$M" "$I_DOT" "$R" ;;
        no-pm2)    printf '%s%s PM2 not installed%s' "$M" "$I_DOT" "$R" ;;
        *)         printf '%s%s %s%s' "$Y" "$I_DOT" "$1" "$R" ;;
    esac
}

env_get() {
    [[ -f "$APP_DIR/.env" ]] || return 0
    grep -E "^$1=" "$APP_DIR/.env" | head -n1 | cut -d= -f2- | tr -d "\"'\r" || true
}
env_set() {
    local f="$APP_DIR/.env"
    local v; v="$(printf '%s' "$2" | sed 's/[\\&|]/\\&/g')"   # keep sed from reading the value as syntax
    if grep -qE "^$1=" "$f"; then sed -i "s|^$1=.*|$1=$v|" "$f"
    else
        [[ -z "$(tail -c1 "$f")" ]] || printf '\n' >>"$f"
        printf '%s=%s\n' "$1" "$2" >>"$f"
    fi
}
panel_port() { local p; p="$(env_get PORT)"; echo "${p:-3000}"; }
is_installed() { [[ -f "$APP_DIR/.env" && -d "$APP_DIR/node_modules" ]]; }
port_busy() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
free_port() { local p="$1"; while port_busy "$p"; do p=$((p + 1)); done; echo "$p"; }
server_ip() {
    local ip=""
    ip="$(curl -fsS --max-time 3 https://api.ipify.org 2>/dev/null || true)"
    [[ -z "$ip" ]] && ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
    echo "${ip:-127.0.0.1}"
}
require_app() {
    [[ -f "$APP_DIR/app.ts" ]] && is_installed && return 0
    err "$BRAND is not installed in $APP_DIR yet. Choose Set up first."
    return 1
}
nova_cli() { use_runtime_path; (cd "$APP_DIR" && "$(node_bin)" --import tsx --disable-warning=ExperimentalWarning scripts/nova-cli.ts "$@"); }

# ---------------------------------------------------------------- provisioning --
step_system_tools() {
    local need=() t
    for t in curl tar xz unzip openssl git python3; do command -v "$t" >/dev/null 2>&1 || need+=("$t"); done
    python3 -c "import ensurepip" >/dev/null 2>&1 || need+=(python3-venv)
    (( ${#need[@]} == 0 )) && return 0
    if command -v apt-get >/dev/null 2>&1; then
        export DEBIAN_FRONTEND=noninteractive
        as_root apt-get update -qq
        as_root apt-get install -y -qq curl ca-certificates tar xz-utils unzip openssl git procps python3 python3-venv python3-pip
    elif command -v dnf >/dev/null 2>&1; then as_root dnf install -y -q python3 curl ca-certificates tar xz unzip openssl git procps-ng
    elif command -v yum >/dev/null 2>&1; then as_root yum install -y -q python3 curl ca-certificates tar xz unzip openssl git procps-ng
    elif command -v apk >/dev/null 2>&1; then as_root apk add --no-cache bash python3 curl ca-certificates tar xz unzip openssl git procps
    else echo "Install these first: ${need[*]}"; return 1; fi
}
step_project_files() {
    if [[ "$SRC_DIR" != "$APP_DIR" && -f "$SRC_DIR/app.ts" && ! -f "$APP_DIR/app.ts" ]]; then
        mkdir -p "$APP_DIR"
        tar -C "$SRC_DIR" --exclude=node_modules --exclude=.env --exclude='storage/*.sqlite*' -cf - . | tar -C "$APP_DIR" -xf -
    fi
    [[ -f "$APP_DIR/app.ts" ]] || { echo "Panel files not found. Run novapanel.sh from inside the unzipped folder."; return 1; }
    mkdir -p "$APP_DIR"/storage/{servers,backups,logs} "$APP_DIR"/runtime/java
}
step_node() {
    node_bin >/dev/null && return 0
    local arch tmp
    case "$(uname -m)" in x86_64|amd64) arch=x64 ;; aarch64|arm64) arch=arm64 ;; *) echo "Unsupported CPU: $(uname -m)"; return 1 ;; esac
    tmp="$(mktemp)"
    local name="node-v${NODE_PINNED}-linux-${arch}.tar.xz" want
    trap "rm -f '$tmp'" EXIT
    curl -fsSL "https://nodejs.org/dist/v${NODE_PINNED}/$name" -o "$tmp"
    want="$(curl -fsSL "https://nodejs.org/dist/v${NODE_PINNED}/SHASUMS256.txt" | awk -v n="$name" '$2 == n {print $1}')"
    [[ -n "$want" && "$(sha256sum "$tmp" | cut -d' ' -f1)" == "$want" ]] || { echo "Node.js download failed its checksum."; return 1; }
    mkdir -p "$APP_DIR/runtime/node"
    tar -xJf "$tmp" -C "$APP_DIR/runtime/node" --strip-components=1
    rm -f "$tmp"
}
step_java() {
    java_bin >/dev/null && return 0
    local arch tmp dest="$APP_DIR/runtime/java/temurin-21"
    case "$(uname -m)" in x86_64|amd64) arch=x64 ;; aarch64|arm64) arch=aarch64 ;; *) echo "Unsupported CPU: $(uname -m)"; return 1 ;; esac
    tmp="$(mktemp)"
    trap "rm -f '$tmp'" EXIT
    curl -fsSL "https://api.adoptium.net/v3/binary/latest/21/ga/linux/${arch}/jre/hotspot/normal/eclipse" -o "$tmp"
    mkdir -p "$dest"
    tar -xzf "$tmp" -C "$dest" --strip-components=1
    rm -f "$tmp"
}
step_pm2() {
    use_runtime_path
    command -v pm2 >/dev/null 2>&1 && return 0
    local npm; npm="$(dirname "$(node_bin)")/npm"
    [[ -x "$npm" ]] || npm="$(command -v npm)"
    if [[ -w "$("$npm" prefix -g)/lib" ]]; then "$npm" install -g pm2
    else as_root env "PATH=$PATH" "$npm" install -g pm2; fi
    command -v pm2 >/dev/null 2>&1
}
# Zips made on Windows or phones drop the "executable" bit from bundled tools.
fix_exec_bits() {
    local f
    for f in "$APP_DIR"/node_modules/.bin/* "$APP_DIR"/node_modules/@esbuild/*/bin/* "$APP_DIR"/node_modules/*/node_modules/@esbuild/*/bin/*; do
        [[ -f "$f" && ! -x "$f" ]] && chmod +x "$f" 2>/dev/null
    done
    return 0
}
deps_ok() { # really compile a TypeScript file: merely loading tsx does not catch a broken compiler
    local probe="$APP_DIR/.nova-probe-$$.ts" rc=0
    [[ -d "$APP_DIR/node_modules" ]] || return 1
    printf 'const n: number = %s%s; void n;\n' "$$" "$RANDOM" >"$probe" || return 1
    (cd "$APP_DIR" && "$(node_bin)" --import tsx "$probe") >/dev/null 2>&1 || rc=1
    rm -f "$probe"
    return "$rc"
}
step_dependencies() {
    use_runtime_path
    cd "$APP_DIR"
    fix_exec_bits
    # node_modules copied from Windows/macOS has the wrong binaries and crashes on start
    if [[ -d node_modules ]] && ! deps_ok; then rm -rf node_modules; fi
    local npm; npm="$(dirname "$(node_bin)")/npm"; [[ -x "$npm" ]] || npm="$(command -v npm)"
    "$npm" install --omit=dev --no-audit --no-fund
    fix_exec_bits
}
step_env() {
    local port="$1" f="$APP_DIR/.env" k url j cur
    if [[ ! -f "$f" ]]; then
        (umask 077; cp "$APP_DIR/.env.example" "$f")
        env_set DB_CONNECTION sqlite
    fi
    for k in APP_KEY JWT_SECRET; do   # never run with the public example secrets
        cur="$(env_get "$k")"
        [[ -n "$cur" && "$cur" != CHANGE_ME* ]] || env_set "$k" "\"$(openssl rand -hex 32)\""
    done
    env_set NODE_ENV production
    env_set PORT "$port"
    url="$(env_get APP_URL)"   # keep a custom domain
    if [[ -z "$url" || "$url" =~ ^http://(localhost|127\.0\.0\.1)(:[0-9]+)?/?$ ]]; then env_set APP_URL "\"http://localhost:$port\""; fi
    j="$(java_bin || true)"; cur="$(env_get DEFAULT_JAVA_PATH)"
    if [[ -n "$j" ]] && { [[ ! -x "$cur" ]] || (( $(java_major "$cur" || echo 0) < 21 )); }; then env_set DEFAULT_JAVA_PATH "$j"; fi
    chmod 600 "$f"
}
step_port_permission() {
    local port; port="$(panel_port)"
    if (( port < 1024 )) && [[ $(id -u) -ne 0 ]]; then
        command -v setcap >/dev/null 2>&1 || { echo "Port $port needs root. Pick a port above 1023."; return 1; }
        as_root setcap 'cap_net_bind_service=+ep' "$(readlink -f "$(node_bin)")"
    fi
}

# --------------------------------------------------------------------- service --
pm2_persist() {
    local p; p="$(pm2_bin)"
    "$p" save >/dev/null 2>&1 || true
    if [[ -d /run/systemd/system && $(id -u) -eq 0 ]]; then "$p" startup systemd -u root --hp "$HOME" >/dev/null 2>&1 || true
    elif [[ -d /etc/cron.d && -w /etc/cron.d ]]; then
        # No systemd (containers, many VPS): bring the saved PM2 apps back after a reboot.
        printf '@reboot %s PATH=%s HOME=%s %s resurrect >/dev/null 2>&1\n' "$(id -un)" "$PATH" "$HOME" "$p" >/etc/cron.d/novapanel-resurrect
    fi
}
step_start() {
    use_runtime_path
    cd "$APP_DIR"
    local p; p="$(pm2_bin)"
    "$p" delete "$APP_NAME_PM2" >/dev/null 2>&1 || true
    rm -f "${PM2_HOME:-$HOME/.pm2}/logs/$APP_NAME_PM2"-*.log
    NOVA_NODE="$(node_bin)" "$p" start ecosystem.config.cjs
    sleep 4
    # A PM2 background process started from a folder that was since moved or deleted
    # cannot launch anything. Restart it from the current PM2 and try again.
    if pm2_daemon_stale; then
        echo "PM2 is running from files that no longer exist; restarting it."
        "$p" delete "$APP_NAME_PM2" >/dev/null 2>&1 || true
        "$p" save --force || true   # so your other PM2 apps come back after the restart
        "$p" kill
        "$p" resurrect || true
        "$p" delete "$APP_NAME_PM2" >/dev/null 2>&1 || true
        rm -f "${PM2_HOME:-$HOME/.pm2}/logs/$APP_NAME_PM2"-*.log
        NOVA_NODE="$(node_bin)" "$p" start ecosystem.config.cjs
    fi
    pm2_persist
}
pm2_daemon_stale() {
    grep -qs "Cannot find module .*ProcessContainer" "${PM2_HOME:-$HOME/.pm2}/logs/$APP_NAME_PM2"-*.log
}
step_health() {
    local port i state; port="$(panel_port)"
    for i in $(seq 1 40); do
        state="$(pm2_state)"
        [[ "$state" == errored ]] && break
        # require PM2 "online" too, so another program on the port cannot pass the check
        if [[ "$state" == online ]] && (( i > 3 )) && curl -fsS "http://127.0.0.1:$port/healthz" >/dev/null 2>&1; then return 0; fi
        sleep 1
    done
    echo "Panel did not come up (PM2: $(pm2_state)). Recent panel log:"
    show_errors 12
    return 1
}
show_errors() {
    local f="${PM2_HOME:-$HOME/.pm2}/logs"
    cat "$f/${APP_NAME_PM2}-out.log" "$f/${APP_NAME_PM2}-error.log" 2>/dev/null | grep -E 'ERROR|Error|EADDR|EACCES|Cannot' | tail -n "${1:-8}" || true
}
boot_hint() { # say so when the panel will not survive a reboot
    [[ $(id -u) -eq 0 ]] && return 0
    warn "Not yet set to start after a reboot."
    hint "Run: pm2 startup   (then run the command it prints)"
}
start_and_verify() {
    run_step "Starting panel with PM2" step_start
    run_step "Health check on port $(panel_port)" step_health
}

# ----------------------------------------------------- moving from an old copy --
import_legacy() {
    local p info cwd=""
    p="$(pm2_bin)" || return 0
    info="$(pm2_info "${LEGACY_PM2[0]}")"
    [[ "${info%%|*}" == not-added || "${info%%|*}" == unknown ]] && return 0
    cwd="${info##*|}"
    warn "An older panel is registered in PM2 (${LEGACY_PM2[0]}${cwd:+, $cwd})."
    confirm "Stop it so it does not block the port? (its files are kept)" y || return 0
    "$p" delete "${LEGACY_PM2[0]}" >/dev/null 2>&1 || true
    "$p" save >/dev/null 2>&1 || true
    if [[ -n "$cwd" && "$cwd" != "$APP_DIR" && -f "$cwd/.env" && ! -f "$APP_DIR/.env" ]] &&
        confirm "Copy its accounts, settings and server files into $BRAND?" y; then
        mkdir -p "$APP_DIR/storage"
        cp -a "$cwd/storage/." "$APP_DIR/storage/"
        cp -a "$cwd/.env" "$APP_DIR/.env"
        ok "Old data copied. Original left untouched in $cwd"
    fi
}

# --------------------------------------------------------------------- actions --
prompt_admin() {
    ADMIN_EMAIL="${NOVA_ADMIN_EMAIL:-}" ADMIN_USER="${NOVA_ADMIN_USER:-}" ADMIN_PASS="${NOVA_ADMIN_PASS:-}"
    while [[ ! "$ADMIN_EMAIL" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]]; do
        [[ "$ASSUME_YES" == 1 ]] && { err "Set NOVA_ADMIN_EMAIL, NOVA_ADMIN_USER and NOVA_ADMIN_PASS."; return 1; }
        ask ADMIN_EMAIL "Admin email"
    done
    while [[ ! "$ADMIN_USER" =~ ^[a-zA-Z0-9_.-]{2,32}$ ]]; do
        [[ "$ASSUME_YES" == 1 ]] && { err "NOVA_ADMIN_USER is missing or invalid."; return 1; }
        ask ADMIN_USER "Admin username" admin
    done
    while (( ${#ADMIN_PASS} < 8 )); do
        [[ "$ASSUME_YES" == 1 ]] && { err "NOVA_ADMIN_PASS needs 8+ characters."; return 1; }
        local again=""
        read -r -s -p "  ${V}${I_PTR}${R} Password ${M}[8+ characters]${R}  " ADMIN_PASS || return 1; printf '\n'
        read -r -s -p "  ${V}${I_PTR}${R} Repeat password  " again || return 1; printf '\n'
        [[ "$ADMIN_PASS" == "$again" ]] || { err "Passwords do not match."; ADMIN_PASS=""; }
    done
}

has_admin() {
    [[ -f "$APP_DIR/.env" ]] || return 1
    [[ "$(env_get DB_CONNECTION)" == mysql ]] && return 0
    local n; n="$(node_bin)" || return 1
    "$n" --disable-warning=ExperimentalWarning -e '
        const { DatabaseSync } = require("node:sqlite");
        const db = new DatabaseSync(process.argv[1], { readOnly: true });
        process.exit(db.prepare("SELECT 1 FROM users WHERE root_admin = 1 LIMIT 1").get() ? 0 : 1);
    ' "$APP_DIR/storage/database.sqlite" 2>/dev/null
}

action_install() {
    title "Install" "Node.js, Java, PM2, database and your admin account"
    preflight
    use_runtime_path
    import_legacy
    local port def=80 have_admin=0
    [[ $(id -u) -ne 0 ]] && def=8080
    if [[ -f "$APP_DIR/.env" ]]; then def="$(panel_port)"; fi
    if has_admin; then have_admin=1; fi
    [[ "$(pm2_state)" != online ]] && def="$(free_port "$def")"
    while true; do
        ask port "Panel port" "${NOVA_PORT:-$def}"
        if [[ ! "$port" =~ ^[0-9]+$ ]] || (( port < 1 || port > 65535 )); then err "Enter a number from 1 to 65535."
        elif port_busy "$port" && ! { [[ "$(pm2_state)" == online ]] && [[ "$port" == "$(panel_port)" ]]; }; then
            err "Port $port is already used by another program. Try $(free_port "$port")."
        else break; fi
        [[ "$ASSUME_YES" == 1 ]] && return 1
    done
    local make_admin=1
    if (( have_admin )) && ! confirm "Existing data found. Create or reset an admin account too?" n; then make_admin=0; fi
    (( make_admin )) && prompt_admin

    card_open "Ready to install"
    card_kv "Folder" "$APP_DIR"
    card_kv "Port" "$port"
    card_kv "Database" "$([[ -f "$APP_DIR/.env" ]] && env_get DB_CONNECTION || echo sqlite)"
    (( make_admin )) && card_kv "Admin" "$ADMIN_USER <$ADMIN_EMAIL>"
    card_close
    printf '\n'
    confirm "Continue?" y || { warn "Cancelled."; return 0; }
    section "Installing"
    init_log
    prime_sudo
    STEP_NOW=0 STEP_TOTAL=$((11 + make_admin))
    run_step "System tools" step_system_tools
    run_step "Panel files" step_project_files
    run_step "Node.js 22.13+" step_node
    use_runtime_path
    run_step "Java runtime" step_java
    run_step "PM2 process manager" step_pm2
    run_step "Configuration" step_env "$port"
    run_step "Dependencies" step_dependencies
    run_step "Database" nova_cli seed
    (( make_admin )) && run_step "Admin account" nova_cli create-admin "$ADMIN_EMAIL" "$ADMIN_USER" "$ADMIN_PASS"
    run_step "Port permission" step_port_permission
    start_and_verify
    STEP_TOTAL=0

    card_open "$BRAND is live"
    card_kv "Address" "${C}http://$(server_ip):$port${R}"
    (( make_admin )) && card_kv "Login" "$ADMIN_USER"
    card_kv "Logs" "bash novapanel.sh logs"
    card_close
    boot_hint
}

action_update() {
    title "Update" "A backup is made first"
    require_app
    init_log; prime_sudo
    action_backup quiet
    if [[ -n "${NOVA_REPO:-}" ]]; then
        [[ -d "$APP_DIR/.git" ]] || { err "$APP_DIR is not a git clone of $NOVA_REPO."; return 1; }
        run_step "Downloading latest code" git -C "$APP_DIR" pull --ff-only "$NOVA_REPO"
    elif [[ "$SRC_DIR" != "$APP_DIR" && -f "$SRC_DIR/app.ts" ]]; then
        run_step "Copying new files from $SRC_DIR" step_overlay
    else
        hint "No new source given (set NOVA_REPO, or run novapanel.sh from a newer copy)."
        hint "Refreshing dependencies and database instead."
    fi
    run_step "Dependencies" step_dependencies
    run_step "Database migrations" nova_cli migrate
    start_and_verify
}
step_overlay() {
    tar -C "$SRC_DIR" --exclude=node_modules --exclude=.env --exclude=storage --exclude=runtime -cf - . | tar -C "$APP_DIR" -xf -
}

action_admin() {
    title "Admin account"
    require_app
    hint "An existing email gets its password reset."
    prompt_admin
    run_step "Saving account" nova_cli create-admin "$ADMIN_EMAIL" "$ADMIN_USER" "$ADMIN_PASS"
}

action_start() {
    title "Start / Restart"
    require_app; init_log; prime_sudo
    run_step "Port permission" step_port_permission
    start_and_verify
    card_open "Panel is running"
    card_kv "Address" "${C}http://$(server_ip):$(panel_port)${R}"
    card_close
    boot_hint
}
action_stop() {
    title "Stop"
    local p state
    p="$(pm2_bin)" || { err "PM2 is not installed."; return 1; }
    state="$(pm2_state)"
    if [[ "$state" == not-added || "$state" == stopped ]]; then ok "The panel is already stopped."; return 0; fi
    init_log
    run_step "Stopping panel" "$p" stop "$APP_NAME_PM2"
    "$p" save >/dev/null 2>&1 || true
}
action_restart() { action_start; }

action_status() {
    title "Status"
    local info state restarts mem cwd java
    info="$(pm2_info "$APP_NAME_PM2")"
    IFS='|' read -r state restarts mem cwd <<<"$info"
    card_open "Service"
    card_kv "State" "$(state_badge "$state")"
    card_kv "Installed" "$(is_installed && echo yes || echo no)"
    card_kv "Address" "http://127.0.0.1:$(panel_port)"
    card_kv "Memory" "${mem} MB"
    card_kv "Restarts" "$restarts"
    card_kv "Folder" "$APP_DIR"
    card_close
    card_open "Runtime"
    card_kv "Node.js" "$(n="$(node_bin)" && "$n" -v || echo missing)"
    java="$(java_bin || true)"
    card_kv "Java" "$([[ -n "$java" ]] && "$java" -version 2>&1 | grep -m1 " version " || echo missing)"
    card_kv "Tunnel" "$(state_badge "$(pm2_state "$TUNNEL_PM2")")"
    card_kv "Disk free" "$(df -h "$APP_DIR" 2>/dev/null | awk 'NR==2{print $4}' || echo '?')"
    card_close
    if [[ "$state" == errored ]]; then printf '\n'; err "Recent errors:"; show_errors; hint "Fix automatically: bash novapanel.sh doctor"; fi
    return 0
}

action_logs() {
    title "Logs" "Last ${1:-40} lines"
    local p; p="$(pm2_bin)" || { err "PM2 is not installed."; return 1; }
    "$p" logs "$APP_NAME_PM2" --lines "${1:-40}" --nostream
    printf '\n'
    hint "Follow live with: pm2 logs $APP_NAME_PM2"
}

action_doctor() {
    title "Doctor" "Finds problems and offers to fix them"
    [[ -f "$APP_DIR/app.ts" ]] || { err "No panel files in $APP_DIR."; return 1; }
    use_runtime_path
    local problems=0 need_deps=0 need_env=0 need_port=0 port state
    bad() { err "$1"; problems=$((problems + 1)); }
    section "Checks"
    if node_bin >/dev/null; then ok "Node.js $("$(node_bin)" -v)"; else bad "Node.js 22.13+ is missing"; fi
    if node_bin >/dev/null && deps_ok; then
        ok "Dependencies load"; else bad "Dependencies are missing or broken"; need_deps=1; fi
    if [[ -f "$APP_DIR/.env" ]]; then ok ".env present"; else bad ".env is missing"; need_env=1; fi
    if java_bin >/dev/null; then ok "Java $(java_major "$(java_bin)")"; else bad "Java 21+ is missing (new Minecraft servers cannot start)"; fi
    if pm2_bin >/dev/null; then ok "PM2 installed"; else bad "PM2 is missing"; fi
    if [[ -w "$APP_DIR/storage" ]] || mkdir -p "$APP_DIR/storage" 2>/dev/null; then ok "Storage is writable"; else bad "Storage folder is not writable"; fi
    port="$(panel_port)"; state="$(pm2_state)"
    if [[ "$state" != online ]] && port_busy "$port"; then bad "Port $port is taken by another program"; need_port=1; else ok "Port $port"; fi
    case "$state" in
        online) ok "Service is online" ;;
        *) bad "Service is $state"; [[ "$state" == errored ]] && show_errors 5 | sed 's/^/      /' ;;
    esac
    printf '\n'
    if (( problems == 0 )); then ok "Everything looks healthy."; return 0; fi
    confirm "Fix $problems problem(s) and restart the panel?" y || return 0
    init_log; prime_sudo
    section "Repairing"
    run_step "System tools" step_system_tools
    run_step "Node.js" step_node
    use_runtime_path
    run_step "Java runtime" step_java
    run_step "PM2" step_pm2
    if (( need_port )); then port="$(free_port "$port")"; warn "Moving the panel to port $port"; fi
    if (( need_env || need_port )); then run_step "Configuration" step_env "$port"; fi
    if (( need_deps )); then run_step "Dependencies" step_dependencies; fi
    run_step "Database" nova_cli seed
    run_step "Port permission" step_port_permission
    start_and_verify
    ok "Repaired. Panel is at http://$(server_ip):$port"
    (( need_env )) && warn "A new .env was created: add an admin with: bash novapanel.sh admin"
    return 0
}

action_port() {
    title "Change port"
    require_app
    local port="${1:-}"
    [[ -n "$port" ]] || ask port "New port" "$(panel_port)"
    if [[ ! "$port" =~ ^[0-9]+$ ]] || (( port < 1 || port > 65535 )); then err "Invalid port."; return 1; fi
    [[ "$port" != "$(panel_port)" ]] && port_busy "$port" && { err "Port $port is in use. Free port: $(free_port "$port")"; return 1; }
    init_log; prime_sudo
    run_step "Saving port $port" step_env "$port"
    run_step "Port permission" step_port_permission
    start_and_verify
}

backup_dir() {
    local d="${BACKUP_ROOT:-/var/backups/novapanel}"
    mkdir -p "$d" 2>/dev/null && [[ -w "$d" ]] || d="$HOME/novapanel-backups"
    mkdir -p "$d"; echo "$d"
}
step_backup() { # step_backup FILE with_servers
    umask 077
    local tmp rc=0; tmp="$(mktemp -d)"
    trap "rm -rf '$tmp'" EXIT
    cp "$APP_DIR/.env" "$tmp/.env"
    mkdir -p "$tmp/storage"
    [[ -f "$APP_DIR/storage/.panel-secrets.json" ]] && cp "$APP_DIR/storage/.panel-secrets.json" "$tmp/storage/"
    if [[ "$(env_get DB_CONNECTION)" == mysql ]]; then
        nova_cli db-backup "$tmp"
    elif [[ -f "$APP_DIR/storage/database.sqlite" ]]; then
        # VACUUM INTO gives a consistent copy while the panel is running
        "$(node_bin)" --disable-warning=ExperimentalWarning -e '
            const { DatabaseSync } = require("node:sqlite");
            new DatabaseSync(process.argv[1]).exec("VACUUM INTO \x27" + process.argv[2].replace(/\x27/g, "\x27\x27") + "\x27");
        ' "$APP_DIR/storage/database.sqlite" "$tmp/storage/database.sqlite"
    fi
    local extra=()
    [[ "$2" == yes && -d "$APP_DIR/storage/servers" ]] && extra=(-C "$APP_DIR" storage/servers)
    # tar exits 1 when a running Minecraft server changes a file mid-read; that is not a failure
    tar -czf "$1" -C "$tmp" . "${extra[@]}" || rc=$?
    (( rc <= 1 )) || { rm -f "$1"; return "$rc"; }
}
action_backup() {
    [[ "${1:-}" == quiet ]] || title "Backup" "Database, settings and (optionally) worlds"
    require_app
    local servers=no f
    if [[ "${1:-}" != quiet ]] && confirm "Include Minecraft server files? (can be large)" n; then servers=yes; fi
    [[ "${1:-}" == quiet ]] || init_log
    f="$(backup_dir)/novapanel-$(date +%Y%m%d-%H%M%S).tar.gz"
    run_step "Writing backup" step_backup "$f" "$servers"
    hint "$f"
}
step_unpack() { # step_unpack FILE DIR - open and check before anything is touched
    tar -xzf "$1" -C "$2"
    [[ -f "$2/.env" ]] || { echo "Not a panel backup: it has no .env file."; return 1; }
}
action_restore() {
    title "Restore" "Go back to an earlier backup"
    require_app
    local f="${1:-}" files=()
    if [[ -z "$f" ]]; then
        mapfile -t files < <(ls -1t "$(backup_dir)"/novapanel-*.tar.gz 2>/dev/null | head -n 9)
        (( ${#files[@]} )) || { warn "No backups in $(backup_dir)"; return 0; }
        local items=() x name
        for x in "${files[@]}"; do name="$(basename "$x" .tar.gz)"; items+=("${name#novapanel-}|$(du -h "$x" | cut -f1)"); done
        choose "${items[@]}" || return 0
        f="${files[$CHOICE]}"
    fi
    [[ -f "$f" ]] || { err "No such file: $f"; return 1; }
    f="$(readlink -f "$f")"
    warn "This replaces the current database and .env."
    confirm "Restore $(basename "$f")?" n || return 0
    init_log
    local tmp dump p
    tmp="$(mktemp -d)"
    trap "rm -rf '$tmp'" EXIT
    run_step "Checking backup" step_unpack "$f" "$tmp"
    action_backup quiet
    if p="$(pm2_bin)"; then "$p" stop "$APP_NAME_PM2" >/dev/null 2>&1 || true; fi
    run_step "Removing old database journals" rm -f "$APP_DIR"/storage/database.sqlite-{wal,shm,journal}
    run_step "Restoring files" cp -a "$tmp/." "$APP_DIR/"
    if [[ "$(env_get DB_CONNECTION)" == mysql ]]; then
        dump="$(ls -1 "$tmp"/pterodactyl-db-*.sql 2>/dev/null | head -n1 || true)"
        if [[ -n "$dump" ]]; then run_step "Importing MySQL dump" nova_cli db-restore "$dump"
        else warn "No MySQL dump in this backup: the database was not changed."; fi
        rm -f "$APP_DIR"/pterodactyl-db-*.sql
    fi
    start_and_verify
}

action_java() {
    title "Java" "Pick the version your Minecraft server needs"
    require_app
    local vers=(8 11 17 21 25)
    choose "Java 8|Minecraft 1.8 - 1.16" "Java 11|older modded servers" "Java 17|Minecraft 1.18 - 1.20.4" \
        "Java 21|Minecraft 1.20.5 and newer" "Java 25|newest releases" || return 0
    init_log
    run_step "Installing Java ${vers[$CHOICE]}" nova_cli java-install "${vers[$CHOICE]}"
}

# ------------------------------------------------------------ cloudflare tunnel --
step_cloudflared() {
    use_runtime_path
    command -v cloudflared >/dev/null 2>&1 && return 0
    local arch
    case "$(uname -m)" in x86_64|amd64) arch=amd64 ;; aarch64|arm64) arch=arm64 ;; armv7l|armhf) arch=arm ;; *) return 1 ;; esac
    mkdir -p "$APP_DIR/runtime/bin"
    curl -fsSL "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$arch" -o "$APP_DIR/runtime/bin/cloudflared"
    chmod +x "$APP_DIR/runtime/bin/cloudflared"
}
parse_token() { # accepts a raw token or a whole "cloudflared service install <token>" line
    local c t
    c="$(printf '%s' "$1" | tr -d "\r\"'\`" | sed -E $'s#\x1b\\[[0-9;?]*[ -/]*[@-~]##g' | tr '\n\t' '  ')"
    t="$(printf '%s' "$c" | grep -Eo 'eyJ[A-Za-z0-9_+/=-]{20,}' | tail -n1 || true)"
    [[ -z "$t" ]] && t="$(printf '%s' "$c" | grep -Eo '[A-Za-z0-9_+/=-]{40,}' | tail -n1 || true)"
    [[ -n "$t" ]] && printf '%s' "$t"
}
tunnel_url() {
    local d="${PM2_HOME:-$HOME/.pm2}/logs"
    cat "$d/$TUNNEL_PM2"-*.log 2>/dev/null | grep -Eo 'https://[a-zA-Z0-9-]+\.trycloudflare\.com' | tail -n1 || true
}
action_tunnel() {
    title "Cloudflare Tunnel" "A public address without opening ports"
    local mode="${1:-}" p token="" url=""
    if [[ -z "$mode" ]]; then
        choose "Quick tunnel|free trycloudflare.com address" "Named tunnel|your own domain, needs a token" \
            "Show status|address and recent log" "Remove tunnel|stop and delete" || return 0
        local modes=(quick token status stop); mode="${modes[$CHOICE]}"
    fi
    case "$mode" in
        status)
            card_open "Tunnel"; card_kv "Service" "$(state_badge "$(pm2_state "$TUNNEL_PM2")")"
            url="$(tunnel_url)"; [[ -n "$url" ]] && card_kv "Address" "$url"; card_close
            p="$(pm2_bin)" && "$p" logs "$TUNNEL_PM2" --lines 15 --nostream || true ;;
        stop)
            p="$(pm2_bin)" || return 0
            "$p" delete "$TUNNEL_PM2" >/dev/null 2>&1 || true; "$p" save >/dev/null 2>&1 || true
            ok "Tunnel removed." ;;
        quick|token)
            if [[ "$mode" == token ]]; then
                local raw="${2:-${CLOUDFLARE_TOKEN:-}}"
                [[ -n "$raw" ]] || ask raw "Paste the tunnel token or install command"
                token="$(parse_token "$raw")" || { err "That does not look like a tunnel token."; return 1; }
            fi
            init_log; prime_sudo
            run_step "System tools" step_system_tools
            run_step "Node.js" step_node
            run_step "PM2" step_pm2
            run_step "cloudflared" step_cloudflared
            use_runtime_path
            p="$(pm2_bin)"
            "$p" delete "$TUNNEL_PM2" >/dev/null 2>&1 || true
            rm -f "${PM2_HOME:-$HOME/.pm2}/logs/$TUNNEL_PM2"-*.log
            if [[ "$mode" == token ]]; then
                TUNNEL_TOKEN="$token" run_step "Starting named tunnel" "$p" start "$(command -v cloudflared)" --interpreter none --name "$TUNNEL_PM2" -- tunnel --no-autoupdate run
                hint "In Cloudflare, point your public hostname to http://127.0.0.1:$(panel_port)"
            else
                run_step "Starting quick tunnel" "$p" start "$(command -v cloudflared)" --interpreter none --name "$TUNNEL_PM2" -- tunnel --no-autoupdate --url "http://127.0.0.1:$(panel_port)"
                local i
                for i in $(seq 1 20); do url="$(tunnel_url)"; [[ -n "$url" ]] && break; sleep 1; done
                if [[ -n "$url" ]]; then ok "Public address: $url"; else warn "No address yet. Check: bash novapanel.sh tunnel status"; fi
            fi
            pm2_persist ;;
        *) err "Use: tunnel quick|token|status|stop"; return 1 ;;
    esac
}

action_uninstall() {
    title "Uninstall" "This cannot be undone"
    # Only ever delete a folder that is recognisably this panel.
    [[ -f "$APP_DIR/app.ts" && -f "$APP_DIR/novapanel.sh" && -f "$APP_DIR/ecosystem.config.cjs" ]] || { err "$APP_DIR does not look like a $BRAND install. Nothing removed."; return 1; }
    case "$APP_DIR" in /|/root|/home|/opt|"$HOME") err "Refusing to delete $APP_DIR"; return 1 ;; esac
    warn "Deletes $APP_DIR including the database and ALL Minecraft worlds."
    if [[ "${1:-}" != --purge ]]; then
        if confirm "Make a full backup first?" y && is_installed; then
            init_log
            run_step "Full backup" step_backup "$(backup_dir)/novapanel-final-$(date +%Y%m%d-%H%M%S).tar.gz" yes
            hint "Saved in $(backup_dir)"
        fi
        local word=""; ask word "Type DELETE to confirm"
        [[ "$word" == DELETE ]] || { warn "Cancelled."; return 0; }
    fi
    local p n
    if p="$(pm2_bin)"; then
        "$p" delete "$APP_NAME_PM2" >/dev/null 2>&1 || true
        "$p" delete "$TUNNEL_PM2" >/dev/null 2>&1 || true
        for n in $("$p" jlist 2>/dev/null | grep -Eo '"name":"(nova-playit|novapanel-mc)-[a-zA-Z0-9_-]+"' | cut -d'"' -f4 | sort -u || true); do
            "$p" delete "$n" >/dev/null 2>&1 || true
        done
        "$p" save --force >/dev/null 2>&1 || true
    fi
    rm -f /etc/cron.d/novapanel-resurrect 2>/dev/null || true
    cd /
    rm -rf -- "$APP_DIR"
    ok "$BRAND removed."
    exit 0
}

preflight() { # warn early instead of failing halfway
    local mem disk
    mem=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 0)
    disk=$(df -Pm "$SRC_DIR" | awk 'NR==2{print $4}')
    card_open "System check"; card_kv "Memory" "${mem} MB"; card_kv "Free disk" "${disk} MB"; card_close
    (( mem >= 1500 )) || warn "Under 1.5 GB RAM: Minecraft servers may crash."
    (( disk >= 3000 )) || warn "Under 3 GB free disk."
}

step_languages() {
    if command -v apt-get >/dev/null 2>&1; then
        export DEBIAN_FRONTEND=noninteractive
        as_root apt-get update -qq
        as_root apt-get install -y -qq python3 python3-venv python3-pip golang-go ruby-full php-cli lua5.4 build-essential
    elif command -v dnf >/dev/null 2>&1; then as_root dnf install -y -q python3 python3-pip golang ruby php-cli lua gcc gcc-c++ make
    elif command -v apk >/dev/null 2>&1; then as_root apk add --no-cache python3 py3-pip go ruby php lua5.4 build-base
    else echo "No supported package manager (apt, dnf or apk)."; return 1; fi
}
step_bun_deno() {
    local npm; npm="$(dirname "$(node_bin)")/npm"; [[ -x "$npm" ]] || npm="$(command -v npm)"
    if [[ -w "$("$npm" prefix -g)/lib" ]]; then "$npm" install -g bun deno
    else as_root env "PATH=$PATH" "$npm" install -g bun deno; fi
}
action_languages() {
    title "Languages" "Python, Go, Ruby, PHP, Lua, C/C++, Bun, Deno"
    init_log; prime_sudo
    run_step "Python, Go, Ruby, PHP, Lua, C/C++" step_languages
    node_bin >/dev/null || { warn "Bun and Deno need Node.js: run Install first."; return 0; }
    run_step "Bun and Deno" step_bun_deno
}

action_mc() {
    title "Minecraft address" "Let players reach one server"
    [[ -f "$APP_DIR/mc-tunnel.sh" ]] || { err "mc-tunnel.sh is not in $APP_DIR."; return 1; }
    bash "$APP_DIR/mc-tunnel.sh"
}

action_theme() {
    local name="${1:-}" brand="${2:-}"
    if [[ -z "$name" ]]; then
        title "Theme" "Colours and the name in the logo"
        choose "Nova|purple and gold" "Neon|cyan and pink" "Matrix|terminal green" "Arctic|ice blue" "Amber|retro orange" \
            "Mono|black and white" || return 0
        name="${THEMES[$CHOICE]}"
        printf '\n'; ask brand "Brand name shown in the logo" "$BRAND"
    fi
    name="${name,,}"
    valid_theme "$name" || { err "Unknown theme. Choose: ${THEMES[*]}"; return 1; }
    brand="$(clean_brand "${brand:-$BRAND}")"
    [[ -n "${brand// /}" ]] || brand="$BRAND"
    mkdir -p "$(dirname "$THEME_FILE")"
    printf '%s\n%s\n' "$name" "$brand" >"$THEME_FILE"
    apply_theme
    banner; printf '\n'
    ok "Saved: $THEME theme, \"$BRAND\""
}

help_row() { printf '  %s%s%s %s%-32s%s %s%s%s\n' "$M" "${3:-$I_TEE}" "$R" "$W" "$1" "$R" "$M" "$2" "$R"; }
usage() {
    title "Help" "bash novapanel.sh [command]     (no command opens the menu)"
    section "Deployment & services"
    help_row "install"                      "install or reinstall"
    help_row "doctor"                       "find and fix problems"
    help_row "start | stop | restart"       "control the panel"
    help_row "status"                       "health and resources"
    help_row "logs [lines]"                 "recent output" "$I_END"
    section "Maintenance" "$C"
    help_row "backup | restore [file]"      "save and roll back"
    help_row "update"                       "apply a newer version"
    help_row "port [number]"                "change the panel port"
    help_row "admin"                        "add admin / reset password"
    help_row "java"                         "add a Java version"
    help_row "languages"                    "install runtimes"
    help_row "tunnel [quick|token|status|stop]" "Cloudflare"
    help_row "mc"                           "Minecraft address"
    help_row "theme [name] [brand]"         "${THEMES[*]}"
    help_row "uninstall | version"          "" "$I_END"
    section "Unattended install"
    say "NOVA_YES=1 NOVA_PORT=8080 NOVA_ADMIN_EMAIL=... \\"
    say "NOVA_ADMIN_USER=... NOVA_ADMIN_PASS=... bash novapanel.sh install"
    printf '\n'
}

# Run an action with "stop on first error" intact. Never call this with "|| something":
# bash would then ignore set -e inside it and carry on past failed steps.
RC=0
run_action() {
    set +e
    ( set -e; "$@" )
    RC=$?
    set -e
}

system_status() {
    local load ram disk state restarts mem cwd
    load="$(awk '{print $1}' /proc/loadavg 2>/dev/null || true)"
    ram="$(awk '/^MemTotal/{t=$2} /^MemAvailable/{a=$2} END{if (t) printf "%.1f/%.1f GB", (t-a)/1048576, t/1048576}' /proc/meminfo 2>/dev/null || true)"
    disk="$(df -Ph "$([[ -d "$APP_DIR" ]] && echo "$APP_DIR" || echo /)" 2>/dev/null | awk 'NR==2{print $4}' || true)"
    IFS='|' read -r state restarts mem cwd <<<"$(pm2_info "$APP_NAME_PM2")"
    printf '\n  %s%s SYSTEM STATUS%s\n' "$W$B" "$I_DOT" "$R"
    printf '    %sLoad%s %s   %sRAM%s %s   %sDisk free%s %s\n' "$M" "$R" "${load:-?}" "$M" "$R" "${ram:-?}" "$M" "$R" "${disk:-?}"
    printf '    %sPanel%s %s   %sPort%s %s' "$M" "$R" "$(state_badge "$state")" "$M" "$R" "$(panel_port)"
    [[ "$state" == online ]] && printf '   %sMemory%s %s MB' "$M" "$R" "$mem"
    printf '\n'
}

cell() { printf '%s%s%s %s[%s]%s %-18s' "$M" "$1" "$R" "$W$B" "$2" "$R" "$3"; }
grid() { # grid "key:Label"... - two columns, filled top to bottom (one column on narrow screens)
    local items=("$@") n=$# half i t
    if (( $(term_cols) < 56 )); then half=$n; else half=$(( (n + 1) / 2 )); fi
    for ((i = 0; i < half; i++)); do
        t="$I_TEE"; (( i == half - 1 )) && t="$I_END"
        printf '  '; cell "$t" "${items[i]%%:*}" "${items[i]#*:}"
        if (( i + half < n )); then
            t="$I_TEE"; (( i + half == n - 1 )) && t="$I_END"
            printf '   '; cell "$t" "${items[i + half]%%:*}" "${items[i + half]#*:}"
        fi
        printf '\n'
    done
}
prompt_key() { # prompt_key "exit label"
    printf '\n  %s %s %s\n\n' "$XBTN" "0  $1" "$R"
    divider
    printf '  %s%s%s Press a key  ' "$V" "$I_PTR" "$R"
    read_key
}
pause() { printf '\n  %s%s%s %sPress any key to return%s ' "$V" "$I_PTR" "$R" "$M" "$R"; read_key; }

run_from_menu() {
    run_action "$1"
    if [[ "$1" == action_uninstall && ! -d "$APP_DIR" ]]; then exit 0; fi
    pause || exit 0
}

toolbox() {
    while true; do
        title "Toolbox" "Maintenance and tools"
        section "Data"
        grid "1:Backup" "2:Restore" "3:Update"
        section "Network" "$C"
        grid "4:Change port" "5:Cloudflare tunnel" "6:Minecraft address"
        section "System"
        grid "7:Admin account" "8:Java versions" "9:Languages"
        section "Panel" "$C"
        grid "t:Theme" "h:Help" "x:Uninstall"
        prompt_key "BACK" || return 0
        case "$KEY" in
            1) run_from_menu action_backup ;;   2) run_from_menu action_restore ;; 3) run_from_menu action_update ;;
            4) run_from_menu action_port ;;     5) run_from_menu action_tunnel ;;  6) run_from_menu action_mc ;;
            7) run_from_menu action_admin ;;    8) run_from_menu action_java ;;    9) run_from_menu action_languages ;;
            t|T) run_from_menu action_theme ;;  h|H) run_from_menu usage ;;        x|X) run_from_menu action_uninstall ;;
            0|q|Q|$'\e') return 0 ;;
        esac
    done
}

menu() {
    [[ -t 0 ]] || { usage; return 0; }
    trap 'printf "\e[?25h\n"; exit 130' INT
    while true; do
        apply_theme
        banner
        system_status
        section "Deployment & services"
        grid "1:Install" "2:Doctor" "3:Start / Restart" "4:Stop" "5:Status" "6:Logs"
        section "Maintenance & tools" "$C"
        grid "7:Toolbox"
        prompt_key "EXIT" || break
        case "$KEY" in
            1) run_from_menu action_install ;; 2) run_from_menu action_doctor ;; 3) run_from_menu action_start ;;
            4) run_from_menu action_stop ;;    5) run_from_menu action_status ;; 6) run_from_menu action_logs ;;
            7) toolbox ;;
            0|q|Q) break ;;
        esac
    done
    printf '\n'; say "Goodbye."
}

# Everything runs from this one block, so an update that rewrites this file cannot break the run.
main() {
    local cmd="${1:-menu}"; shift || true
    case "$cmd" in
        menu) menu ;;
        install|update|admin|start|stop|restart|status|logs|doctor|port|backup|restore|java|languages|tunnel|mc|uninstall|theme)
            run_action "action_$cmd" "$@"; exit "$RC" ;;
        cloudflare) run_action action_tunnel "$@"; exit "$RC" ;;
        version|--version) echo "$NOVA_VERSION" ;;
        help|--help|-h) usage ;;
        *) err "Unknown command: $cmd"; usage; exit 1 ;;
    esac
}
main "$@"; exit
