#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

BUILD_ONLY=0
DIRECT_IFACE=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --build-only)
      BUILD_ONLY=1
      shift
      ;;
    --direct)
      DIRECT_IFACE="${2:-}"
      if [ -z "$DIRECT_IFACE" ]; then
        echo "Error: --direct requires an Ethernet interface name (e.g. --direct eth0)"
        exit 1
      fi
      shift 2
      ;;
    -h|--help)
      echo "Usage: pxe-boot [--direct <iface>] [--build-only]"
      echo ""
      echo "Builds the headless NixOS netboot image and starts a temporary pixiecore"
      echo "proxyDHCP/TFTP/HTTP server so new clients can PXE boot into it."
      echo ""
      echo "Options:"
      echo "  --direct <iface>  Direct laptop-to-client Ethernet mode: assigns 192.168.55.1/24"
      echo "                    to <iface> and runs a temporary dnsmasq DHCP server on it."
      echo "  --build-only      Build kernel/initrd/iPXE script without starting servers."
      exit 0
      ;;
    *)
      echo "Unknown argument: $1"
      echo "Usage: pxe-boot [--direct <iface>] [--build-only]"
      exit 1
      ;;
  esac
done

if [ -n "$DIRECT_IFACE" ]; then
  if ! ip link show "$DIRECT_IFACE" >/dev/null 2>&1; then
    echo "❌ Error: interface '$DIRECT_IFACE' does not exist."
    echo "Available interfaces:"
    ip -br link show
    exit 1
  fi
fi

echo "======================================================"
echo " NixOS Headless PXE Netboot Server (pixiecore)"
echo "======================================================"

echo "=== [1/2] Building Netboot Kernel, Initrd & iPXE Config ==="
KERNEL_OUT=$(nix build --no-link --print-out-paths .#nixosConfigurations.netboot.config.system.build.kernel)
INITRD_OUT=$(nix build --no-link --print-out-paths .#nixosConfigurations.netboot.config.system.build.netbootRamdisk)
IPXE_OUT=$(nix build --no-link --print-out-paths .#nixosConfigurations.netboot.config.system.build.netbootIpxeScript)

KERNEL="${KERNEL_OUT}/bzImage"
INITRD="${INITRD_OUT}/initrd"

# Extract kernel cmdline from generated netboot.ipxe (strip leading `kernel bzImage ` and iPXE `${cmdline}`)
CMDLINE=$(grep -m1 '^kernel ' "${IPXE_OUT}/netboot.ipxe" | sed -E 's/^kernel [^ ]+ //; s/ \$\{cmdline\}//')

if [ ! -f "$KERNEL" ] || [ ! -f "$INITRD" ] || [ -z "$CMDLINE" ]; then
  echo "❌ Error: failed to locate netboot artifacts or parse kernel cmdline."
  exit 1
fi

echo "✓ Kernel:  $KERNEL"
echo "✓ Initrd:  $INITRD"
echo "✓ Cmdline: $CMDLINE"

if [ "$BUILD_ONLY" -eq 1 ]; then
  echo "Build-only mode complete."
  exit 0
fi

PIXIE_BIN="$(command -v pixiecore)"
DIRECT_IP="192.168.55.1"
DIRECT_PREFIX="24"
LEASE_FILE="/tmp/pxe-direct-dnsmasq.leases"
DNSMASQ_PID=""
NM_UNMANAGED=0
FW_CHAIN=""
FW_RULES=()

open_firewall() {
  if ! command -v iptables >/dev/null 2>&1; then
    return
  fi

  if sudo iptables -nL nixos-fw >/dev/null 2>&1; then
    FW_CHAIN="nixos-fw"
  else
    FW_CHAIN="INPUT"
  fi

  local iface_args=()
  if [ -n "$DIRECT_IFACE" ]; then
    iface_args=(-i "$DIRECT_IFACE")
  fi

  local spec
  for spec in "udp 67" "udp 69" "udp 4011" "tcp 64172"; do
    local proto port
    read -r proto port <<<"$spec"
    local rule="${iface_args[*]} -p ${proto} --dport ${port} -j ACCEPT"
    if ! sudo iptables -C "$FW_CHAIN" "${iface_args[@]}" -p "$proto" --dport "$port" -j ACCEPT 2>/dev/null; then
      sudo iptables -I "$FW_CHAIN" 1 "${iface_args[@]}" -p "$proto" --dport "$port" -j ACCEPT
      FW_RULES+=("${proto}:${port}")
    fi
  done
  if [ "${#FW_RULES[@]}" -gt 0 ]; then
    echo "✓ Temporarily opened firewall chain '${FW_CHAIN}': ${FW_RULES[*]}"
  fi
}

close_firewall() {
  if [ -z "$FW_CHAIN" ] || [ "${#FW_RULES[@]}" -eq 0 ]; then
    return
  fi

  local iface_args=()
  if [ -n "$DIRECT_IFACE" ]; then
    iface_args=(-i "$DIRECT_IFACE")
  fi

  local entry
  for entry in "${FW_RULES[@]}"; do
    local proto="${entry%%:*}"
    local port="${entry##*:}"
    sudo iptables -D "$FW_CHAIN" "${iface_args[@]}" -p "$proto" --dport "$port" -j ACCEPT 2>/dev/null || true
  done
}

cleanup() {
  if [ -n "$DNSMASQ_PID" ] && kill -0 "$DNSMASQ_PID" 2>/dev/null; then
    sudo kill "$DNSMASQ_PID" 2>/dev/null || true
    wait "$DNSMASQ_PID" 2>/dev/null || true
  fi
  close_firewall
  if [ -n "$DIRECT_IFACE" ]; then
    sudo ip addr del "${DIRECT_IP}/${DIRECT_PREFIX}" dev "$DIRECT_IFACE" 2>/dev/null || true
    if [ "$NM_UNMANAGED" -eq 1 ]; then
      sudo nmcli device set "$DIRECT_IFACE" managed yes 2>/dev/null || true
    fi
  fi
}

trap cleanup EXIT INT TERM

echo ""
if [ -n "$DIRECT_IFACE" ]; then
  DNSMASQ_BIN="$(command -v dnsmasq)"

  echo "=== [2/2] Direct Mode on ${DIRECT_IFACE} (${DIRECT_IP}/${DIRECT_PREFIX}) ==="
  if command -v nmcli >/dev/null 2>&1; then
    if nmcli -t -f DEVICE,STATE device status 2>/dev/null | grep -q "^${DIRECT_IFACE}:[^u]"; then
      echo "Temporarily setting ${DIRECT_IFACE} unmanaged in NetworkManager..."
      sudo nmcli device set "$DIRECT_IFACE" managed no
      NM_UNMANAGED=1
      sleep 1
    fi
  fi
  sudo ip link set "$DIRECT_IFACE" up
  if ! ip -4 addr show dev "$DIRECT_IFACE" | grep -q "${DIRECT_IP}/${DIRECT_PREFIX}"; then
    sudo ip addr add "${DIRECT_IP}/${DIRECT_PREFIX}" dev "$DIRECT_IFACE"
  fi
  open_firewall

  sudo "$DNSMASQ_BIN" \
    --interface="$DIRECT_IFACE" \
    --bind-interfaces \
    --port=0 \
    --dhcp-range=192.168.55.10,192.168.55.50,12h \
    --dhcp-leasefile="$LEASE_FILE" \
    --log-dhcp \
    --keep-in-foreground &
  DNSMASQ_PID=$!

  echo "Next steps:"
  echo "  1. Connect the target PC directly to '${DIRECT_IFACE}' and PXE-boot it."
  echo "  2. It will receive an IP in 192.168.55.10-50 (check: cat $LEASE_FILE)."
  echo "  3. Once booted, SSH is enabled for user 'qajus' with your key."
  echo "  4. Provision it with: bootstrap-node <hostname> <ip>"
  echo "  5. Press Ctrl-C here to stop dnsmasq + pixiecore and clean up ${DIRECT_IFACE}."
  echo ""

  sudo "$PIXIE_BIN" boot "$KERNEL" "$INITRD" \
    --cmdline "$CMDLINE" \
    --dhcp-no-bind \
    --listen-addr "$DIRECT_IP" \
    --port 64172 \
    --status-port 64173 \
    --debug
else
  echo "=== [2/2] Starting pixiecore (requires sudo for DHCP/TFTP ports 67/69/4011) ==="
  open_firewall
  echo "Next steps:"
  echo "  1. Boot the target client via PXE / Network Boot on this LAN."
  echo "  2. Once booted, SSH is enabled for user 'qajus' with your key."
  echo "  3. Provision it with: bootstrap-node <hostname> <ip>"
  echo "  4. Press Ctrl-C here to stop the PXE server and remove temporary firewall rules."
  echo ""

  sudo "$PIXIE_BIN" boot "$KERNEL" "$INITRD" \
    --cmdline "$CMDLINE" \
    --port 64172 \
    --status-port 64173 \
    --debug
fi
