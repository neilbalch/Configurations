#!/usr/bin/env bash
# Build the Intel RAPL package-power helper and the KDE System Monitor plugin.
# The helper runs as root, samples package energy once a second, and publishes
# only the average in watts. System Monitor then shows "CPU Package Power".
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${HERE}/cpu-package-power"

die() {
  echo "$*" >&2
  exit 1
}

as_root() {
  if [[ "$(id -u)" -eq 0 ]]; then
    "$@"
  else
    sudo "$@"
  fi
}

command -v dpkg >/dev/null 2>&1 || die "This installer needs dpkg."
[[ -f "${SRC}/CMakeLists.txt" && -f "${SRC}/cpu-package-powerd.c" && -f "${SRC}/cpupowerplugin.cpp" ]] \
  || die "Missing sources in ${SRC}"

package_domain=""
for name_file in /sys/class/powercap/intel-rapl:[0-9]/name /sys/class/powercap/intel-rapl:[0-9][0-9]/name; do
  [[ -f "$name_file" ]] || continue
  domain_name="$(tr -d '[:space:]' < "$name_file")"
  if [[ "$domain_name" == package-* ]]; then
    package_domain="${name_file%/name}"
    break
  fi
done
[[ -n "$package_domain" ]] || die "No Intel RAPL package domain in /sys/class/powercap. This sensor is for Intel CPUs."

multiarch="$(dpkg-architecture -qDEB_HOST_MULTIARCH)"
plugin_dir="/usr/lib/${multiarch}/qt6/plugins/ksystemstats"

echo "Installing the compiler and KDE sensor headers."
as_root apt-get update
as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y \
  g++ \
  cmake \
  qt6-base-dev \
  libkf6coreaddons-dev \
  libksysguard-dev \
  libsensors-dev \
  ksystemstats

[[ -d "$plugin_dir" ]] || die "ksystemstats plugin directory is missing: ${plugin_dir}"

work="$(mktemp -d /var/tmp/cpu-package-power.XXXXXX)"
trap 'rm -rf "$work"' EXIT

echo "Building the helper and plugin."
cmake -S "$SRC" -B "$work" -DCMAKE_BUILD_TYPE=Release
cmake --build "$work" -j"$(nproc)"
[[ -x "${work}/cpu-package-powerd" && -f "${work}/ksystemstats_plugin_cpupower.so" ]] \
  || die "Build did not produce the helper and plugin."

echo "Installing the helper, plugin, and service."
as_root install -d /usr/local/sbin "$plugin_dir"
as_root install -m 0755 "${work}/cpu-package-powerd" /usr/local/sbin/cpu-package-powerd
as_root install -m 0644 "${work}/ksystemstats_plugin_cpupower.so" "${plugin_dir}/ksystemstats_plugin_cpupower.so"
as_root install -m 0644 "${SRC}/cpu-package-power.service" /etc/systemd/system/cpu-package-power.service
as_root systemctl daemon-reload
as_root systemctl enable --now cpu-package-power.service

if [[ -n "${XDG_RUNTIME_DIR:-}" ]] && command -v systemctl >/dev/null 2>&1; then
  systemctl --user try-restart plasma-ksystemstats.service || true
fi

echo "Installed CPU Package Power."
echo "In System Monitor, edit a page and add the sensor named CPU Package Power."
echo "The raw RAPL energy counter stays root-only. The chart reads /run/cpu-package-power/package_watts."
