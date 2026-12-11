#!/usr/bin/env bash
# Hex dump of what the FPGA sends back (each filtered event = AA xx yy tt tt).
#   bash scripts/serial_monitor.sh /dev/ttyUSB1
PORT=${1:-/dev/ttyUSB1}
stty -F "$PORT" 921600 raw -echo
echo "listening on $PORT @ 921600 (Ctrl-C to stop)"
xxd -c 5 < "$PORT"
