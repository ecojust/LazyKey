#!/usr/bin/env python3
"""Stage LazyKey settings over a directly connected USB serial cable."""
import argparse
import getpass
import ipaddress
import re
import time

import serial

def private_ipv4(value: str) -> bool:
    try:
        ip = ipaddress.IPv4Address(value)
    except ipaddress.AddressValueError:
        return False
    return any(ip in ipaddress.IPv4Network(n) for n in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"))

def safe_line(value: str) -> bool:
    return not any(ord(c) < 32 or ord(c) == 127 for c in value)

def send_command(port: serial.Serial, command: str, expected: str) -> None:
    # Deliberately do not print command contents or raw serial responses.
    port.write((command + "\n").encode("utf-8"))
    port.flush()
    until = time.monotonic() + 6
    while time.monotonic() < until:
        line = port.readline().decode("utf-8", "replace").strip()
        if line.startswith("ERR"):
            raise RuntimeError(f"ESP32 rejected {command.split(' ', 1)[0]}: {line}")
        if line.startswith(expected):
            return
    raise TimeoutError(f"No response to {command.split(' ', 1)[0]}; verify port, close monitor, try again")

def main() -> None:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("serial_port", help="e.g. /dev/cu.usbserial-0001 or COM3")
    p.add_argument("--host", help="Private IPv4 address of receiver (prompt if omitted)")
    p.add_argument("--port", type=int, default=8768, help="Receiver TCP port")
    args = p.parse_args()
    host = args.host or input("Receiver IPv4: ").strip()
    ssid = input("Wi-Fi SSID: ")
    password = getpass.getpass("Wi-Fi password (hidden): ")
    token = getpass.getpass("Receiver token (hidden): ")
    if not private_ipv4(host) or not 1 <= args.port <= 65535:
        p.error("host must be RFC1918 IPv4 and port must be 1..65535")
    if not (safe_line(ssid) and 1 <= len(ssid.encode()) <= 32):
        p.error("SSID must be 1..32 UTF-8 bytes without control characters")
    if not safe_line(password) or len(password.encode()) not in [0, *range(8, 65)]:
        p.error("Wi-Fi password must contain 8..63 bytes, 64 hex digits, or empty")
    if len(password.encode()) == 64 and not re.fullmatch(r"[0-9a-fA-F]{64}", password):
        p.error("64-byte Wi-Fi key must be hex")
    if not re.fullmatch(r"[A-Za-z0-9_-]{32,128}", token):
        p.error("token must be 32..128 URL-safe characters")
    if not password and input("Open Wi-Fi is unsafe for cleartext commands. Continue? [y/N] ").lower() != "y":
        p.error("cancelled")
    confirm = input(f"Save settings for {ssid} → {host}:{args.port} and restart ESP32? [y/N] ")
    if confirm.lower() != "y":
        p.error("cancelled")
    commands = [f"ssid {ssid}", f"pass {password}", f"host {host}",
                f"port {args.port}", f"token {token}"]
    port = serial.Serial(port=None, baudrate=115200, timeout=0.3, write_timeout=2)
    port.dtr = False
    port.rts = False
    port.port = args.serial_port
    try:
        port.open()
        time.sleep(2.5)
        port.reset_input_buffer()
        port.write(b"\n")
        for cmd in commands:
            send_command(port, cmd, "OK staged")
        send_command(port, "save", "OK saved")
    finally:
        port.close()
    print("Saved. ESP32 restarting; check monitor or receiver for Wi-Fi status.")

if __name__ == "__main__":
    main()
