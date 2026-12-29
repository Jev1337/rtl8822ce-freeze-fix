#!/bin/sh
# Installs or removes rtl8822ce-freeze-fix on any distribution that uses systemd.
# On Debian, Ubuntu and Mint, use the .deb package instead.
set -eu
N=rtl8822ce-freeze-fix
[ "$(id -u)" = 0 ] || { echo "Please run this with sudo." >&2; exit 1; }
[ -d /run/systemd/system ] || { echo "This needs systemd." >&2; exit 1; }
if command -v dpkg-query >/dev/null 2>&1 && dpkg-query -W -f='${Status}' $N 2>/dev/null | grep -q 'ok installed'; then
	echo "The $N package is installed. Manage it with apt instead." >&2; exit 1
fi
command -v setpci >/dev/null 2>&1 || echo "setpci is missing (package: pciutils). Using the fallback, which needs more power." >&2
cd "$(dirname "$0")"
case "${1:-install}" in
install)
	install -Dm755 src/$N /usr/local/sbin/$N
	install -Dm755 src/rtl8822ce-freeze-check /usr/local/sbin/rtl8822ce-freeze-check
	[ -e /etc/default/$N ] || install -Dm644 src/$N.default /etc/default/$N
	sed 's|/usr/sbin/|/usr/local/sbin/|' src/$N.service >/etc/systemd/system/$N.service
	chmod 644 /etc/systemd/system/$N.service
	# Fedora and others with SELinux
	if command -v restorecon >/dev/null 2>&1; then restorecon /usr/local/sbin/$N /etc/systemd/system/$N.service /etc/default/$N || true; fi
	systemctl daemon-reload
	systemctl enable $N.service
	systemctl restart $N.service
	sleep 1
	/usr/local/sbin/$N status
	;;
uninstall)
	systemctl disable --now $N.service || true
	rm -f /etc/systemd/system/$N.service /etc/default/$N /usr/local/sbin/$N /usr/local/sbin/rtl8822ce-freeze-check
	systemctl daemon-reload
	echo "Removed."
	;;
*) echo "Usage: $0 [install|uninstall]" >&2; exit 2 ;;
esac
