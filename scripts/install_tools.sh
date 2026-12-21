#!/usr/bin/env bash
# Open-source tools (simulation + host side). Vivado is installed separately.
set -euo pipefail
sudo apt install -y iverilog gtkwave gcc gcc-riscv64-unknown-elf python3-numpy python3-matplotlib python3-pytest
pip install --user --break-system-packages pyserial yowasp-yosys yowasp-nextpnr-ice40   # last two: iCE40 flow
sudo usermod -aG dialout "$USER"     # USB-UART access (log out/in once)
cat << 'MSG'

Vivado (synthesis, implementation, bitstream, hardware manager):
  * Download the AMD Unified Installer from the AMD website and select Vivado with
    Artix-7 device support (the free edition covers the XC7A35T on the Basys 3).
  * Licensing changed with the 2026.x releases. Check AMD's current terms for your OS.
    2025.2 is the last release under the old free Standard-edition licence.
  * After install, run the cable-driver installer once so the board's USB-JTAG is visible:
      cd <Vivado install>/data/xicom/cable_drivers/lin64/install_script/install_drivers
      sudo ./install_drivers
  * Then: source <Vivado install>/settings64.sh   (puts `vivado` on PATH)
Board files (optional, for the GUI board picker): Digilent "vivado-boards" repository.
MSG
