#!/bin/sh
# ============================================================
# DayPass - Menu navigation contract
#   0 : Back (sub-menus) / Exit (root menu)
#   q : Quit DayPass from any screen
#   h : Contextual help of the current screen
# ============================================================

# 2 spaces + exactly 60 box-drawing marks. Every screen uses this line.
UI_DIVIDER="  ────────────────────────────────────────────────────────────"
export UI_DIVIDER

# Optional $1 is a color escape (CYAN, GRAY, DIM, ...).
ui_divider() {
    if [ -n "${1:-}" ]; then
        printf '%s%s%s\n' "$1" "$UI_DIVIDER" "${RESET:-}"
    else
        printf '%s\n' "$UI_DIVIDER"
    fi
}

daypass_quit() {
    echo
    printf "  ${GRAY}TNX for using DayPass! =)${RESET}\n"
    stty sane 2>/dev/null
    exit 0
}

# Ctrl-C leaves the terminal usable and ends the session cleanly
daypass_interrupt() {
    trap - INT TERM
    echo
    log_warn "Interrupted."
    daypass_quit
}

# Reads one answer from the terminal into UI_CHOICE. A closed terminal (EOF)
# ends the session instead of looping on empty input forever.
# $1 prompt text
ui_read() {
    printf "  ⁉️ %s : " "$1"
    if ! read -r UI_CHOICE </dev/tty; then
        UI_CHOICE=""
        daypass_quit
    fi
}

# $1 highest option number
ui_prompt() {
    ui_read "Select option [0-$1]"
}

ui_pause() {
    printf "\n  ${GRAY}Press [Enter] to continue ...${RESET}"
    read -r _ </dev/tty || daypass_quit
}

# $1 "root" | "main" | "review" (compact cancel footer) | default (back)
ui_nav_footer() {
    _nav_muted="${COLOR_MUTED:-${GRAY:-\033[90m}}"
    case "${1:-}" in
        back) _nav_back="0) Back" ;;
        root) _nav_back="0) Exit DayPass" ;;
        main) _nav_back="0) Back to Main Menu" ;;
        review) _nav_back="0) Cancel" ;;
        *)    _nav_back="0) Back / Skip" ;;
    esac
    if [ "${1:-}" != "root" ]; then
        _nav_line="$_nav_back   q) Quit DayPass   h) Help"
    else
        _nav_line="$_nav_back   h) Help"
    fi
    if [ "${1:-}" != "review" ]; then echo; fi
    ui_divider
    printf "  ${_nav_muted}%s${RESET}\n" "$_nav_line"
    if [ "${1:-}" != "review" ]; then echo; fi
}

# Horizontal pager. $1 current page, $2 page count, then optional extra actions.
# Page 1 mutes Previous. The last page mutes Next and emphasizes Finish / Back.
render_pager_footer() {
    _pg_page="${1:-1}"
    _pg_pages="${2:-1}"
    _pg_muted="${COLOR_MUTED:-${GRAY:-\033[90m}}"
    shift 2

    case "$_pg_page" in *[!0-9]*) _pg_page=1 ;; esac
    case "$_pg_pages" in *[!0-9]*) _pg_pages=1 ;; esac
    [ "$_pg_pages" -ge 1 ] || _pg_pages=1
    [ "$_pg_page" -ge 1 ] || _pg_page=1

    if [ "$_pg_page" -ge "$_pg_pages" ]; then
        _pg_next="n) Next"
        _pg_back="0) Finish / Back"
    else
        _pg_next="n) Next"
        _pg_back="0) Back / Skip"
    fi
    if [ "$_pg_page" -le 1 ]; then
        _pg_prev="p) Previous"
    else
        _pg_prev="p) Previous"
    fi

    # Compile the nav line with muted color formatting wrapping each item
    _pg_line="${_pg_muted}${_pg_next}   ${_pg_prev}   ${_pg_back}   q) Quit DayPass${RESET}"
    
    for _pg_extra in "$@"; do
        [ -n "$_pg_extra" ] || continue
        # Strip bold/color tags from the passed arguments to enforce muted style, or keep them if you prefer. 
        # Here we just append the raw argument.
        _pg_line="${_pg_line}   ${_pg_extra}"
    done

    echo
    ui_divider
    # One clean line: Page indicator + Nav buttons
    printf '  %s📄 Page %s%s%s/%s%s%s   %s\n' \
        "$_pg_muted" \
        "${BOLD}${CYAN}" "$_pg_page" "${RESET}${_pg_muted}" \
        "${YELLOW}" "$_pg_pages" "${RESET}" \
        "$_pg_line"
}

ui_title() {
    echo "  $1"
    ui_divider
}

# $1 PID of a background job  $2 message
# Animates on one line until the PID exits, then returns that job's status.
ui_spinner() {
    _sp_pid="$1"
    _sp_msg="${2:-Working ...}"
    _sp_st=0

    case "$_sp_pid" in
        ''|*[!0-9]*|0*) return 1 ;;
    esac

    if command -v tput >/dev/null 2>&1; then
        tput civis 2>/dev/null || printf '\033[?25l'
    else
        printf '\033[?25l'
    fi

    set -- ⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏
    while kill -0 "$_sp_pid" 2>/dev/null; do
        printf '\r  %s %s\033[K' "$1" "$_sp_msg"
        shift
        [ "$#" -gt 0 ] || set -- ⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏
        if sleep 0.1 2>/dev/null; then
            :
        elif command -v usleep >/dev/null 2>&1; then
            usleep 100000 2>/dev/null || sleep 1
        else
            sleep 1
        fi
    done

    printf '\r\033[K'
    if command -v tput >/dev/null 2>&1; then
        tput cnorm 2>/dev/null || printf '\033[?25h'
    else
        printf '\033[?25h'
    fi

    wait "$_sp_pid" 2>/dev/null
    _sp_st=$?
    return "$_sp_st"
}

ui_show_help() {
    if command -v show_help >/dev/null 2>&1; then
        show_help "$1"
    else
        log_warn "Help module not loaded!"
        sleep 1
    fi
}

# Runs a loaded action and returns its status to the calling menu. $1 function, $2 label for the error message.
ui_run() {
    local fn="$1"
    local label="${2:-$1}"
    if [ "$#" -ge 2 ]; then shift 2; else shift "$#"; fi

    case "$fn" in
        config_manager_menu|profile_manager_menu|proxy_engine_menu|clean_ip_menu|node_balancer_menu|probe_selected_nodes|apply_balancer|health_checker_menu)
            if ! command -v jq >/dev/null 2>&1; then
                log_error "$label requires jq. Restore repository access and restart DayPass to install it."
                ui_pause
                return 1
            fi ;;
    esac
    if command -v "$fn" >/dev/null 2>&1; then
        "$fn" "$@" || return $?
        return 0
    fi
    log_error "$label module not found!"
    sleep 2
    return 1
}

# Handles the shared keys. Returns 0 when the key was consumed, 1 otherwise.
# $1 choice, $2 help module id
ui_nav_common() {
    case "$1" in
        q|Q) daypass_quit ;;
        h|H) ui_show_help "$2"; return 0 ;;
    esac
    return 1
}
