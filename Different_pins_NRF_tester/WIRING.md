# Wiring the NRF radio with jumper wires

1. Switch the bot off and take the NRF radio out of its socket on the PCB.
2. Connect the radio with 7 jumper wires:

| Radio pin | Connect to |
|---|---|
| GND | **GND** header at the top left of the PCB (any pin) |
| VCC | **3V3** header at the top left of the PCB (any pin) |
| CE | DE0-Nano GPIO-0 pin 10 |
| CSN | DE0-Nano GPIO-0 pin 9 |
| SCK | DE0-Nano GPIO-0 pin 6 |
| MOSI | DE0-Nano GPIO-0 pin 7 |
| MISO | DE0-Nano GPIO-0 pin 8 |
| IRQ | not connected |

3. Plug in the DE0-Nano's USB cable and start this app. Its window says
   **CUSTOM BUILD**.
4. Open **Task 4B > Hardware Tester** in the theme book, press **Connect**,
   and test the radio on the **Radio** card.

Never connect VCC to a **5V** header: 5 V damages the radio.
