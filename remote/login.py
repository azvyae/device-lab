"""Prints this throwaway Mac's own auto-login password, which screen sharing asks for."""
import sys

KEY = bytes([0x7D, 0x89, 0x52, 0x23, 0xD2, 0xBC, 0xDD, 0xEA, 0xA3, 0xB9, 0x1F])
data = open("/etc/kcpassword", "rb").read()
plain = bytes(b ^ KEY[i % len(KEY)] for i, b in enumerate(data))
sys.stdout.write(plain.split(b"\0")[0].decode())
