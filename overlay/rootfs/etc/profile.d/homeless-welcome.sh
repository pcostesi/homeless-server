# Quick help for homeless-server (interactive shells only)
# shellcheck shell=sh
case $- in
  *i*) ;;
  *) return 0 ;;
esac
echo "homeless-server ready. IPs: $(hostname -I 2>/dev/null)"
echo "  wifi              select a WiFi network"
echo "  provision         install Tailscale & extras (needs internet)"
echo "  sudo tailscale up join your tailnet"
echo "  Cable peers: you are 10.55.0.1 on usb0 (SSH from iPhone/PC there)"
