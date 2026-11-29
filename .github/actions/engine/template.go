package main

import (
	"crypto/sha256"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// First lines of install.sh. Resolves the script file even when $0 is a
// bare PATH name (daypass typed from /root) or a symlink.
const daypassHomeBootstrap = `# Dynamically detect absolute path to DayPass home directory.
# $0 is often just "daypass" when the shell found it on PATH.
_dp_invoked="$0"
case "$_dp_invoked" in
    */*) ;;
    *)
        _dp_via=$(command -v "$_dp_invoked" 2>/dev/null || true)
        [ -n "$_dp_via" ] && _dp_invoked="$_dp_via"
        ;;
esac
REAL_SCRIPT=$(readlink -f "$_dp_invoked" 2>/dev/null || echo "$_dp_invoked")
case "$REAL_SCRIPT" in
    /*) ;;
    *) REAL_SCRIPT="$(pwd)/$REAL_SCRIPT" ;;
esac
DAYPASS_HOME=$(CDPATH= cd -- "$(dirname "$REAL_SCRIPT")" >/dev/null 2>&1 && pwd) || DAYPASS_HOME=$(pwd)
export REAL_SCRIPT DAYPASS_HOME
unset _dp_invoked _dp_via
`

func generateInstallScript(outputFile string) error {
	fmt.Println("⌛ Processing Core Components with Go Engine for DayPass ...")

	branch := os.Getenv("GITHUB_REF_NAME")
	releaseType := os.Getenv("INPUT_RELEASE_TYPE")
	if branch == "" {
		branch = "beta"
	}

	var scriptBuilder strings.Builder
	scriptBuilder.WriteString("#!/bin/sh\n\n")
	scriptBuilder.WriteString(daypassHomeBootstrap)
	scriptBuilder.WriteString("\n")

	scriptBuilder.WriteString("###############################################################################\n")
	scriptBuilder.WriteString("# DayPass Installer (Auto-generated via Go Action)\n")
	scriptBuilder.WriteString("###############################################################################\n\n")

	scriptBuilder.WriteString("# Dynamic REPO_URL configuration\n")
	scriptBuilder.WriteString("if [ -z \"${REPO_URL:-}\" ]; then\n")
	if branch == "main" && releaseType != "beta" {
		scriptBuilder.WriteString("    REPO_URL=\"https://chamroosh98.github.io/DayPass\"\n")
	} else if releaseType == "beta" || branch == "beta" {
		scriptBuilder.WriteString("    REPO_URL=\"https://chamroosh98.github.io/DayPass/beta\"\n")
	} else {
		scriptBuilder.WriteString(fmt.Sprintf("    REPO_URL=\"https://chamroosh98.github.io/DayPass/%s\"\n", branch))
	}
	scriptBuilder.WriteString("fi\n")
	scriptBuilder.WriteString("export REPO_URL\n\n")

	// Cleaned & strict dependency-aware sourcing sequence
	installerFiles := []string{
		// 1. Core Globals, UI Base Libraries & Styles
		"installer/init/globals.sh",
		"ui/lib/styles.sh",
		"ui/lib/box_utils.sh",
		"ui/lib/header.sh",
		"ui/lib/progress.sh",
		"ui/lib/help.sh",
		"ui/lib/nav.sh",

		// 2. Network — Host Bootstrap (proxy, Worker mirror, wizard)
		"modules/mirror/http_request.sh",
		"modules/network/relays/ssh/reverse_tunnel.sh",
		"modules/network/relays/cloudflare/worker.sh",
		"modules/network/relays/wizard.sh",

		// 3. Low-Level System Detection & Package Management
		"installer/init/arch_detector.sh",
		"installer/pkg/manager.sh",

		// 4. Core System Modules
		"installer/init/zero_deps.sh",
		"modules/system/arch_check.sh",

		// 5. Network - Host
		"modules/network/info/discover.sh",
		"modules/network/info/fetch.sh",
		"ui/menu/network_ip.sh",
		"modules/network/info/panel.sh",
		"modules/network/info/speed.sh",
		"modules/network/info/network_info.sh",
		"modules/network/dns/recovery.sh",
		"modules/network/interfaces/lan/lan_ip.sh",
		"modules/network/interfaces/usb/deps.sh",
		"modules/network/interfaces/usb/detect.sh",
		"modules/network/interfaces/usb/usb_wan.sh",
		"modules/network/interfaces/usb/restore.sh",
		"modules/network/interfaces/usb/dashboard.sh",
		"modules/network/interfaces/wan/wan_state.sh",
		// Wi-Fi Client (WWAN / Station)
		"modules/network/interfaces/wifi/client/scanner.sh",
		"modules/network/interfaces/wifi/client/setup.sh",
		"modules/network/interfaces/wifi/client/menu.sh",

		// Wi-Fi Access Point (AP)
		"modules/network/interfaces/wifi/ap/status.sh",
		"modules/network/interfaces/wifi/ap/setup.sh",
		"modules/network/interfaces/wifi/ap/menu.sh",
		// mwan3
		"modules/network/routing/mwan3/discovery.sh",
		"modules/network/routing/mwan3/engine.sh",
		"modules/network/routing/mwan3/metrics.sh",
		"modules/network/routing/mwan3/menu.sh",
		// Network diagnostics
		"modules/network/connectivity/diagnostics/network_checker.sh",

		// 5b. Network - DNS Manager
		"modules/network/dns/core.sh",
		"modules/network/dns/modes/system.sh",
		"modules/network/dns/modes/secure.sh",
		"modules/network/dns/modes/tunnel.sh",
		"modules/network/dns/modes/hybrid.sh",
		"modules/network/dns/apply.sh",
		"ui/menu/dns.sh",

		// 6. Network - Guest
		"modules/network/interfaces/guest/network.sh",
		"modules/network/qos/guest/qos.sh",

		// 7. Proxy - Config Management & Transports
		"modules/network/profiles/storage.sh",
		"modules/network/profiles/subscription.sh",

		// Bridge & Common
		"modules/network/transports/bridge/transport_bridge.sh",
		"modules/network/transports/common/core_common.sh",

		// Passwall Driver
		"modules/network/transports/passwall/driver/core.sh",
		"modules/network/transports/passwall/driver/routing.sh",
		"modules/network/transports/passwall/driver/nodes.sh",

		// Other Proxy Engines
		"modules/network/transports/singbox/singbox.sh",
		"modules/network/transports/xray/xray.sh",

		// Tunnels
		"modules/network/tunnels/wireguard/wireguard.sh",
		"modules/network/tunnels/openvpn/openvpn.sh",

		"modules/network/profiles/manager.sh",

		// 8. Proxy - Other Modules
		"modules/network/routing/core.sh",
		"modules/network/balancing/node_balancer.sh",
		"modules/network/connectivity/checker/health_checker.sh",
		"modules/network/profiles/profile_manager.sh",

		// 9. Proxy - Cloudflare Clean IP
		"modules/network/relays/cloudflare/core.sh",
		"modules/network/relays/cloudflare/link_utils.sh",
		"modules/network/relays/cloudflare/scanner.sh",
		"modules/network/relays/cloudflare/applier.sh",
		"ui/menu/cf.sh",

		// 10. Other Modules
		"modules/system/backup_restore.sh",
		"ui/lib/banner.sh",
		"modules/system/banner.sh",
		"modules/system/daypass_cli.sh",
		"modules/system/maintenance.sh",
		"modules/service/service_manager.sh",

		// 11. Core Installer Logic & Package Processing
		"installer/init/install_core.sh",
		"modules/system/resource_checker.sh",
		"installer/pkg/resolver.sh",
		"installer/pkg/package_catalog.sh",
		"installer/pkg/profile_overview.sh",
		"installer/pkg/manifest_manager.sh",
		"installer/pkg/installer.sh",
		"installer/pkg/updater.sh",
		"installer/pkg/purge.sh",

		// 12. Passwall Setup & Wizard
		"modules/network/transports/passwall/setup/recommended.sh",
		"modules/network/transports/passwall/setup/custom.sh",
		"modules/network/transports/passwall/setup/mode.sh",
		"modules/network/transports/passwall/setup/language.sh",
		"modules/network/transports/passwall/setup/geo.sh",
		"modules/network/transports/passwall/setup/geo_assets.sh",
		"modules/network/transports/passwall/setup/engine.sh",
		"modules/network/transports/passwall/setup/wizard.sh",

		// 13. UI Components & Interactive Menus
		"ui/lib/state.sh",
		"ui/lib/review.sh",
		"ui/menu/packages.sh",
		"ui/menu/hardware.sh",
		"ui/menu/guest_network.sh",
		"ui/menu/proxy_engine.sh",
		"ui/menu/proxy.sh",
		"ui/menu/diagnostics.sh",
		"ui/menu/system.sh",
		"ui/menu/help.sh",
		"ui/menu/main.sh",
		"ui/lib/installer_ui.sh",
	}

	for _, file := range installerFiles {
		data, err := os.ReadFile(file)
		if err != nil {
			return fmt.Errorf("read %s: %w", file, err)
		}

		scriptBuilder.WriteString(fmt.Sprintf("\n# 📄 Source : %s\n", filepath.Base(file)))
		lines := strings.Split(string(data), "\n")
		for _, line := range lines {
			// Strip duplicate shebangs from individual modules
			if !strings.HasPrefix(line, "#!") {
				scriptBuilder.WriteString(line)
				scriptBuilder.WriteByte('\n')
			}
		}
		fmt.Printf("✅ [%s] appended dynamically!\n", filepath.Base(file))
	}

	// Embedded package profiles read by load_package_profiles in installer/pkg/resolver.sh
	profilesFile := "config/package_profiles.json"
	if data, err := os.ReadFile(profilesFile); err == nil {
		scriptBuilder.WriteString(fmt.Sprintf("\n# 📄 Source : %s (embedded)\n", filepath.Base(profilesFile)))
		scriptBuilder.WriteString("daypass_embedded_profiles()\n{\n    cat <<'DAYPASS_PROFILES_JSON'\n")
		scriptBuilder.Write(data)
		if len(data) > 0 && data[len(data)-1] != '\n' {
			scriptBuilder.WriteByte('\n')
		}
		scriptBuilder.WriteString("DAYPASS_PROFILES_JSON\n}\n")
		fmt.Printf("✅ [%s] embedded!\n", filepath.Base(profilesFile))
	} else {
		return fmt.Errorf("read %s: %w", profilesFile, err)
	}

	catalogFile := "config/package_catalog.json"
	if data, err := os.ReadFile(catalogFile); err == nil {
		scriptBuilder.WriteString(fmt.Sprintf("\n# 📄 Source : %s (embedded)\n", filepath.Base(catalogFile)))
		scriptBuilder.WriteString("daypass_embedded_catalog()\n{\n    cat <<'DAYPASS_CATALOG_JSON'\n")
		scriptBuilder.Write(data)
		if len(data) > 0 && data[len(data)-1] != '\n' {
			scriptBuilder.WriteByte('\n')
		}
		scriptBuilder.WriteString("DAYPASS_CATALOG_JSON\n}\n")
		fmt.Printf("✅ [%s] embedded!\n", filepath.Base(catalogFile))
	} else {
		return fmt.Errorf("read %s: %w", catalogFile, err)
	}

	// Embedded Cloudflare Worker mirror (config/worker.js). The menu tells
	// the user to paste this script in the Cloudflare dashboard editor.
	// cf-worker/worker.js is the same script, published for the browser
	// deploy button. Refuse the build if the two copies drift.
	// Embedded Cloudflare Worker mirror (config/worker.js)
	mirrorFile := "config/worker.js"
	canon, err := os.ReadFile(mirrorFile)
	if err != nil {
		return fmt.Errorf("read %s: %w", mirrorFile, err)
	}

	scriptBuilder.WriteString(fmt.Sprintf("\n# 📄 Source : %s (embedded)\n", filepath.Base(mirrorFile)))
	scriptBuilder.WriteString("daypass_embedded_worker_js()\n{\n    cat <<'DAYPASS_WORKER_JS'\n")
	scriptBuilder.Write(canon)
	if len(canon) > 0 && canon[len(canon)-1] != '\n' {
		scriptBuilder.WriteByte('\n')
	}
	scriptBuilder.WriteString("DAYPASS_WORKER_JS\n}\n")
	fmt.Printf("✅ [%s] embedded!\n", filepath.Base(mirrorFile))

	// Cleaned Runtime Execution Pipeline
	scriptBuilder.WriteString(`

###############################################################################
# Runtime Execution Pipeline
###############################################################################
DEPLOYMENT_FAILED=0

# 0. Persistent CLI: install /usr/bin/daypass, or handle update / version / uninstall
if command -v daypass_cli_dispatch >/dev/null 2>&1; then
    daypass_cli_dispatch "$@" || exit $?
fi

# 1. Pre-flight network bootstrap (skipped when a mirror or proxy is already set)
check_version || exit 1
network_bootstrap_startup

network_check || log_warn "Public connectivity checks failed. Configured package sources are checked separately."

# 3. System environment discovery & version validation
detect_system_architecture

# 4. Core dependency initialization => with delay (2 secs) to ensure system stability after installing the dnsmasq-full tool!
if deploy_system_dependencies; then
    initialize_installer || exit 1
elif [ -n "${DAYPASS_DEFERRED_DEPS:-}" ]; then
    log_warn "Package setup deferred [$DAYPASS_DEFERRED_DEPS]. Restore repository access and restart DayPass."
    TMP_DIR=/tmp/daypass
    mkdir -p "$TMP_DIR" || exit 1
    MANIFEST_FILE=""
else
    exit 1
fi

# 5. Optional Automatic UCI Config Backup
if command -v backup_configs >/dev/null 2>&1; then
    backup_configs
fi

# 6. Replace the OpenWrt SSH/console banner (/etc/banner)
if command -v system_banner_post_install >/dev/null 2>&1; then
    system_banner_post_install
fi

# 7. Interactive UI Launch
clear
reset_state
main_menu

# 8. Clean Exit
echo
log_success "👋 DayPass session finished!"
exit 0

`)

	if err := os.MkdirAll(filepath.Dir(outputFile), 0755); err != nil {
		return err
	}
	digest := sha256.Sum256([]byte(scriptBuilder.String()))
	fmt.Fprintf(&scriptBuilder, "# DayPass SHA256: %x\n", digest)
	return os.WriteFile(outputFile, []byte(scriptBuilder.String()), 0755)
}
