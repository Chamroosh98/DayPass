#!/bin/sh

# Detect and initialize the active package manager engine (apk or opkg)
detect_package_manager()
{
    
    # 1. Identify standard package manager binary
    if command -v apk >/dev/null 2>&1; then
        PKG_MANAGER="apk"
        log_info "Package manager identified : [apk] (Alpine/OpenWrt NextGen)" 2>/dev/null || echo "[INFO] Package manager: apk"
    elif command -v opkg >/dev/null 2>&1; then
        PKG_MANAGER="opkg"
        log_info "Package manager identified : [opkg] (Legacy OpenWrt)" 2>/dev/null || echo "[INFO] Package manager: opkg"
    else
        log_error "Critical Error : Neither 'apk' nor 'opkg' package manager was found!" 2>/dev/null || echo "[ERROR] No package manager found!"
        exit 1
    fi

    export PKG_MANAGER
}

# $1 apk|opkg. Prints the IPv4-only flag that binary accepts, or nothing.
# opkg accepts --force-ipv4. OpenWrt 25 apk does not; only --ipv4 or -4
# are passed when `apk --help` actually lists them.
pkg_ipv4_flag()
{
    _pf_help=""

    case "$1" in
        opkg)
            printf '%s\n' "--force-ipv4"
            return 0
            ;;
        apk)
            _pf_help=$(apk --help 2>&1 || true)
            case "$_pf_help" in
                *--ipv4*)
                    printf '%s\n' "--ipv4"
                    return 0
                    ;;
            esac
            case "$_pf_help" in
                *" -4 "*|*" -4,"*|*"[-4"*|*"( -4)"*)
                    printf '%s\n' "-4"
                    return 0
                    ;;
            esac
            ;;
    esac
    return 1
}

# Return the manager's exit status, including after the optional IPv4 retry.
pkg_update_attempt()
{
    "$PKG_MANAGER" update "$@" >>"${PKG_UPDATE_LOG:-/dev/null}" 2>&1 &
    local pid=$!
    if command -v ui_spinner >/dev/null 2>&1; then
        ui_spinner "$pid" "Updating package database ..."
    else
        wait "$pid"
    fi
}

pkg_update()
{
    local status flag
    [ -n "${PKG_MANAGER:-}" ] || detect_package_manager
    case "$PKG_MANAGER" in
        apk) set -- --timeout 5 ;;
        opkg) set -- ;;
        *) return 1 ;;
    esac
    pkg_update_attempt "$@" && return 0
    status=$?
    if ! flag=$(pkg_ipv4_flag "$PKG_MANAGER"); then
        [ "$PKG_MANAGER" = apk ] || return "$status"
        log_warn "APK refresh failed (exit $status). Retrying once with the configured repositories."
        pkg_update_attempt "$@"
        return $?
    fi
    log_warn "Index refresh failed; retrying $PKG_MANAGER with $flag."
    pkg_update_attempt "$flag" "$@"
}

# No arguments means a fresh index is required. A repository-only operation
# can pass the exact package names requested by the feed-only batch.
pkg_apk_repository_ready()
{
    local PKG_UPDATE_LOG refresh_status package cached_hit
    PKG_UPDATE_LOG=$(mktemp /tmp/daypass-apk-index.XXXXXX) || return 1
    if pkg_update; then
        rm -f "$PKG_UPDATE_LOG"
        return 0
    else
        refresh_status=$?
    fi

    log_warn "APK repository refresh failed (exit $refresh_status). Details: [$PKG_UPDATE_LOG]"
    cat "$PKG_UPDATE_LOG" >&2
    if [ "$#" -gt 0 ]; then
        if ! cached_hit=$(apk --no-network query --from repositories --available \
                --summarize name "$@" 2>>"$PKG_UPDATE_LOG"); then
            log_error "APK could not read local repository metadata."
            cat "$PKG_UPDATE_LOG" >&2
            return "$refresh_status"
        fi
        for package do
            if ! printf '%s\n' "$cached_hit" | grep -Fxq -- "$package"; then
                log_error "APK has no usable local repository record for [$package]."
                cat "$PKG_UPDATE_LOG" >&2
                return "$refresh_status"
            fi
        done
        if apk --no-network add --simulate --upgrade "$@" </dev/null >>"$PKG_UPDATE_LOG" 2>&1; then
            log_info "APK resolved the requested repository packages using local metadata."
            return 0
        fi
        log_error "APK could not resolve the requested packages without a repository connection."
        cat "$PKG_UPDATE_LOG" >&2
    else
        log_error "A successful APK refresh is required before downloading local package payloads."
    fi
    return "$refresh_status"
}

# Get currently installed version string of a specific package
pkg_get_installed_version()
{
    pkg="$1"
    [ -z "$pkg" ] && echo "" && return 1
    [ -z "${PKG_MANAGER:-}" ] && detect_package_manager

    if [ "$PKG_MANAGER" = "apk" ]; then
        if ! apk info -e "$pkg" >/dev/null 2>&1; then
            echo ""
            return 0
        fi
        ver=$(apk list --installed "$pkg" 2>/dev/null | awk '{print $1}' | sed "s/^$pkg-//")
        [ -z "$ver" ] && ver=$(apk info -v "$pkg" 2>/dev/null | sed -e "s/^$pkg-//" -e 's/ WARNING:.*//')
        echo "$ver"
    elif [ "$PKG_MANAGER" = "opkg" ]; then
        opkg status "$pkg" 2>/dev/null | awk '/^Version:/ {print $2}'
    fi
}

pkg_versions_match()
{
    [ -n "$1" ] && [ -n "$2" ] || return 1
    case "$1" in "$2"|"$2"-[0-9]*) return 0 ;; esac
    case "$2" in "$1"-[0-9]*) return 0 ;; esac
    return 1
}

# 0 = a payload download is required, 1 = already installed and current.
# Concrete manifest versions that differ still download; unknown/"Latest"
# versions do not force a re-download of a package opkg/apk already has.
pkg_payload_required()
{
    _pp_pkg="$1"
    [ -n "$_pp_pkg" ] || return 0

    pkg_installed "$_pp_pkg" || return 0

    _pp_inst=$(pkg_get_installed_version "$_pp_pkg" 2>/dev/null | awk 'NR==1 { print $1 }')
    _pp_man=""
    if command -v manifest_lookup >/dev/null 2>&1 \
        && [ -n "${MANIFEST_FILE:-}" ] && [ -f "$MANIFEST_FILE" ]; then
        _pp_man=$(manifest_lookup "version" "$_pp_pkg" 2>/dev/null)
    fi

    case "$_pp_man" in
        ""|null|Latest|N/A) return 1 ;;
    esac

    pkg_versions_match "$_pp_inst" "$_pp_man" && return 1
    return 0
}

# Check if target package is currently installed on host system
pkg_installed()
{
    PACKAGE_NAME="$1"
    [ -z "$PACKAGE_NAME" ] && return 1

    [ -n "${PKG_MANAGER:-}" ] || detect_package_manager
    pkg_installed_live "$PACKAGE_NAME"
}

# A failed inventory must never look like an empty router.
pkg_installed_names()
{
    local listing
    case "${PKG_MANAGER:-}" in
        apk) apk info ;;
        opkg)
            listing=$(opkg list-installed) || return 1
            printf '%s\n' "$listing" | awk 'NF {print $1}'
            ;;
        *) return 1 ;;
    esac
}

pkg_installed_live()
{
    if [ "$PKG_MANAGER" = "apk" ]; then
        apk info -e "$1" >/dev/null 2>&1 || return 1
    elif [ "$PKG_MANAGER" = "opkg" ]; then
        opkg status "$1" 2>/dev/null | grep -q "Status: .* installed" || return 1
    else
        return 1
    fi
}

# Record a package that was just installed so later menus skip the package database.
pkg_cache_add()
{
    [ -n "$1" ] || return 0
    if [ -f /tmp/daypass_pkg_cache ] && grep -qx "$1" /tmp/daypass_pkg_cache 2>/dev/null; then
        return 0
    fi
    printf '%s\n' "$1" >> /tmp/daypass_pkg_cache
}

# Install a specific single package via system package manager
pkg_install()
{
    require_package_bootstrap || return 1
    PACKAGE_NAME="$1"
    [ -z "$PACKAGE_NAME" ] && return 1
    [ -z "${PKG_MANAGER:-}" ] && detect_package_manager

    if [ "${2:-}" = repair ]; then
        # The bootstrap probe already proved this dependency is unusable.
        # Repair a registered package; install a missing one without consulting the cache.
        if [ "$PKG_MANAGER" = apk ]; then
            if pkg_installed_live "$PACKAGE_NAME"; then
                apk fix --timeout 10 --reinstall "$PACKAGE_NAME"
            else
                apk add --timeout 10 "$PACKAGE_NAME"
            fi
            return $?
        fi
        if pkg_installed_live "$PACKAGE_NAME"; then
            case "$PKG_MANAGER" in
                opkg) opkg install --force-reinstall "$PACKAGE_NAME" ;;
            esac
            return $?
        fi
    elif pkg_installed "$PACKAGE_NAME"; then
        printf '  [✓] %s is already installed. Skipping.\n' "$PACKAGE_NAME"
        return 0
    fi

    if [ "$PKG_MANAGER" = "apk" ]; then
        # 1. Try standard installation with untrusted keyring bypass
        if apk add --no-cache --allow-untrusted "$PACKAGE_NAME" >/dev/null 2>&1; then
            pkg_cache_add "$PACKAGE_NAME"
            log_success "[$PACKAGE_NAME]" 2>/dev/null
            return 0
        fi

        # 2. IPv4 retry only when this apk build documents an address-family flag
        _pf_flag=$(pkg_ipv4_flag apk) || _pf_flag=""
        if [ -n "$_pf_flag" ]; then
            log_warn "Standard APK installation failed for [$PACKAGE_NAME]. Retrying with [$_pf_flag] ..." 2>/dev/null
            if apk add "$_pf_flag" --no-cache --allow-untrusted "$PACKAGE_NAME" >/dev/null 2>&1; then
                pkg_cache_add "$PACKAGE_NAME"
                log_success "Package [$PACKAGE_NAME] installed successfully via APK (IPv4 fallback)." 2>/dev/null
                return 0
            fi
        fi

        log_error "APK failed to install package : [$PACKAGE_NAME]" 2>/dev/null
        return 1

    elif [ "$PKG_MANAGER" = "opkg" ]; then
        # Install with opkg bypassing unverified signature warnings
        if opkg install --force-checksum "$PACKAGE_NAME" >/dev/null 2>&1; then
            pkg_cache_add "$PACKAGE_NAME"
            log_success "Package [$PACKAGE_NAME] installed successfully via OPKG!" 2>/dev/null
            return 0
        fi

        log_error "OPKG failed to install package : [$PACKAGE_NAME]" 2>/dev/null
        return 1
    fi
}